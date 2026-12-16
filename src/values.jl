# The values of the program that can change in place: a global that is no
# constant, and a constant whose value has a part that can change, such as a
# table.
#
# An evaluation that writes into such a value defines no method and gives no
# name another meaning, so nothing of the program tells that it did. The trial
# of an edit compares the prints of all these values (`rc_print`) before and
# after the evaluation of each change that can write into one (`RcWatch`). A
# value that differs has two uses:
#   - It touches each entry of the record that read it (`rc_touch_values!`).
#   - A file of changes carries definitions and no such write. So a process that
#     loads the file would keep the value of before, and the edit needs a whole
#     build (`RC_WRITTEN_VALUES`, read by `changes_apply!`).
#
# The comparison reads the modules of the program only. It does not see a
# write into a value of another package.

# The names of the values that the evaluations of the last trial of this
# process changed in place.
const RC_WRITTEN_VALUES = String[]

# The values of one trial.
#   modules      - the modules of the program
#   writers      - the items whose evaluation can write into a value
#   prints       - the print of each value at the last comparison, by its
#                  binding
#   meanings     - the partition of each of these bindings at that time
#   is_current   - no evaluation ran since the last comparison
#   comparisons  - how many times the trial took the prints
#   written      - the names whose values a change wrote in place, with those
#                  that no print bounds
#   seconds      - the time of the comparisons
mutable struct RcWatch
    modules::Vector{Module}
    writers::Base.IdSet{RcItem}
    prints::IdDict{Core.Binding, UInt}
    meanings::IdDict{Core.Binding, Any}
    is_current::Bool
    comparisons::Int
    written::Vector{String}
    seconds::Float64
end

# The watch of a trial. Code writes into a value of the program only when it
# names something of the program, and an item that is no candidate runs no such
# code. The evaluation of a global writes its value.
function rc_watch(evaluation::RcEvaluation, candidates::Vector{RcCandidate})
    modules = Module[]
    seen = Set{Vector{Symbol}}()
    for item in evaluation.items
        path = rc_module_path(evaluation.roots, item)
        path in seen && continue
        push!(seen, path)
        mod = rc_module_or_nothing(path)
        mod === nothing || push!(modules, mod)
    end
    writers = Base.IdSet{RcItem}()
    for candidate in candidates
        (candidate.expands || candidate.initializer !== nothing || candidate.statement) && push!(writers, candidate.item)
    end
    for item in evaluation.items
        item.kind === :global && push!(writers, item)
    end
    return RcWatch(modules, writers, IdDict{Core.Binding, UInt}(), IdDict{Core.Binding, Any}(), false, 0, String[], 0.0)
end

# Before the evaluation of `change`: take the prints of now, when the evaluation
# can write into a value.
function rc_watch_start!(watch::RcWatch, change::RcChange)
    change.item in watch.writers && !watch.is_current && rc_changed_values!(watch)
    return nothing
end

# After the evaluation of `change`: the bindings whose value differs. A value
# that has another meaning of its name is the value of a definition, which a
# file of changes carries; each other one was written in place.
function rc_watch_end!(watch::RcWatch, change::RcChange)
    if !(change.item in watch.writers)
        watch.is_current = false
        return Core.Binding[]
    end
    meanings = watch.meanings
    changed = rc_changed_values!(watch)
    for binding in changed
        watch.meanings[binding] === meanings[binding] &&
            push!(watch.written, string(binding.globalref.mod, ".", binding.globalref.name))
    end
    return changed
end

# The value of the binding in a `Some` when the value can change with no new
# meaning of the name, else `nothing`. The bindings are read at the latest
# world and not at the world of the caller. The table of the docstrings of a
# module is left out: each documented definition writes into it, and a form
# that reads it has no record that bounds it (`RC_DOC_READERS`).
function rc_writable_value(binding::Core.Binding)
    isdefined(binding, :partitions) || return nothing
    binding.globalref.name === Base.Docs.META && return nothing
    partition = Base.lookup_binding_partition(Base.get_world_counter(), binding)
    kind = Base.binding_kind(partition)
    if kind == Base.PARTITION_KIND_CONST
        isdefined(partition, :restriction) || return nothing
        value = Base.partition_restriction(partition)
        (value isa Type || value isa Module || Base.ismutationfree(typeof(value))) && return nothing
        return Some{Any}(value)
    elseif kind == Base.PARTITION_KIND_GLOBAL
        return isdefined(binding, :value) ? Some{Any}(getfield(binding, :value, :acquire)) : nothing
    end
    return nothing
end

# Take the prints of the values of now, and answer the bindings whose value
# differs from that of the last comparison. A value that a print can not bound
# (`RC_PRINT_LIMIT`) counts as one that differs each time.
function rc_changed_values!(watch::RcWatch)
    started = time()
    changed = Core.Binding[]
    prints = IdDict{Core.Binding, UInt}()
    meanings = IdDict{Core.Binding, Any}()
    for mod in watch.modules, name in Base.unsorted_names(mod; all = true)
        binding = ccall(:jl_get_module_binding_or_nothing, Any, (Any, Any), mod, name)
        binding isa Core.Binding && binding.globalref.mod === mod || continue
        value = rc_writable_value(binding)
        value === nothing && continue
        print = rc_value_print(something(value))
        prints[binding] = print
        meanings[binding] = binding.partitions
        before = get(watch.prints, binding, nothing)
        before === nothing || before == print && print != RC_SEED_LIMIT || push!(changed, binding)
    end
    watch.prints = prints
    watch.meanings = meanings
    watch.is_current = true
    watch.comparisons += 1
    watch.seconds += time() - started
    return changed
end

# The print of a value, or `RC_SEED_LIMIT` for one that the walk does not read
# to its end.
function rc_value_print(@nospecialize(value))
    try
        return rc_print(RcPrinter(), value)
    catch
        return RC_SEED_LIMIT
    end
end

# Write to `report` the line `values <comparisons> <values> <seconds>` when the
# trial compared the values, and a line `written <name>` for each one that the
# evaluation of a change wrote in place.
function rc_watch_report!(report::IO, watch::RcWatch)
    watch.comparisons == 0 ||
        println(report, "values ", watch.comparisons, " ", length(watch.prints), " ", round(watch.seconds; digits = 2))
    for name in unique(watch.written)
        println(report, "written ", name)
    end
    return nothing
end

# ── the readers of a value ──────────────────────────────────────────────────

# Whether the name of the binding `other` means the global of `binding` now: it
# is this binding, or an import leads to it.
function rc_means(other::Core.Binding, binding::Core.Binding)
    world = Base.get_world_counter()
    for _ in 1:32
        other === binding && return true
        isdefined(other, :partitions) || return false
        partition = Base.lookup_binding_partition(world, other)
        kind = Base.binding_kind(partition)
        Base.is_some_imported(kind) && isdefined(partition, :restriction) || return false
        target = partition.restriction
        if kind == Base.PARTITION_KIND_IMPLICIT_CONST
            # The partition holds the value and not the binding that gave it.
            of = Base.lookup_binding_partition(world, binding)
            return other.globalref.name === binding.globalref.name && isdefined(of, :restriction) && of.restriction === target
        end
        target isa Core.Binding || return false
        other = target
    end
    return false
end

# The bindings of the modules `modules` that mean the global of `binding`: the
# binding itself, those of the modules that use its module, and those of an
# import with another name, which the binding names among its back edges.
function rc_bindings_of(binding::Core.Binding, modules::Vector{Module})
    found = Core.Binding[binding]
    seen = Base.IdSet{Core.Binding}()
    push!(seen, binding)
    for mod in modules
        other = ccall(:jl_get_module_binding_or_nothing, Any, (Any, Any), mod, binding.globalref.name)
        other isa Core.Binding && !(other in seen) && rc_means(other, binding) || continue
        push!(seen, other)
        push!(found, other)
    end
    for of in found, index in 1:Int(ccall(:jl_binding_backedges_length, Csize_t, (Any,), of))
        edge = ccall(:jl_binding_backedges_getindex, Any, (Any, Csize_t), of, index)
        edge isa Core.Binding && !(edge in seen) && rc_means(edge, binding) || continue
        push!(seen, edge)
        push!(found, edge)
    end
    return found
end

# Mark the compiled code that reads one of `bindings` invalid, with its
# callers, as Julia does when the name gets another meaning: the record finds
# a reader by its ended code (`rc_touch_changed!`). Only a copy of the process
# can do this. Answer false when the Julia of this process can not.
function rc_end_readers!(bindings::Vector{Core.Binding})
    isdefined(Base.Compiler, :ReinferUtils) && isdefined(Base.Compiler.ReinferUtils, :invalidate_code_for_globalref!) || return false
    # A name with no meaning: the compiled code of a reader is not that of it.
    unbound = Base.lookup_binding_partition(Base.get_world_counter(), GlobalRef(Module(:RcUnbound, false, false), :unbound).binding)
    world = Base.get_world_counter()
    for binding in bindings
        partition = Base.lookup_binding_partition(world, binding)
        Base.Compiler.ReinferUtils.invalidate_code_for_globalref!(binding, partition, unbound, world)
    end
    # The code ends with the world of now, so the program needs a later one.
    Core.eval(Module(:RcNextWorld, false, false), :(const next = true))
    return true
end
