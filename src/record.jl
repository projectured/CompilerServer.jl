# The record of what a form used: the things of the program on which the
# result of a candidate of the replay depends. The trial of an edit spares a
# candidate whose record holds nothing that the edit touched: it takes the
# result of the image, with no evaluation (`rc_trial!`).
#
# Two sources give the things that an evaluation depends on.
#   - Compiled code lists what it calls and reads with no decision of the
#     runtime (the edges of a code instance), and Julia marks compiled code
#     invalid after a change of one of them, also through callers. The code of
#     the image has its back edges in each process from the image, so the trial
#     reads that mark on the code of a method instance.
#   - The runtime decides the rest while code runs: the method instance of a
#     dynamic call, of a macro call and of `invoke`, the binding that the
#     interpreter reads or that code finds by its name, the names of a module
#     that code lists, and the methods of a function that reflection reads.
#     Julia records those while a process sets a holder (`jl_set_use_record`).
#
# The results process (`rc_results!`) sets the holder for the evaluation of
# each candidate. A copy of a process runs a method with no compiled code in
# the interpreter (`rc_in_fork`), so such a method records its calls one by
# one. The process writes each record with the result of the form.
#
# An entry of a record names an object of the image by its place
# (`rc_image_place`), which each process from the image shares:
#   I  a method instance
#   M  a method: the instance of the call is one that the results process made
#   B  a binding
#   N  a binding that the results process made, by the place of its module and
#      its name: code asked for a name that the module does not bind
#   E  a module whose names code listed
#   F  the type of a function whose methods a query read
#   C  a type `T`: a query read the methods of `Type{T}`, its constructors
#   K  the type of a function: a query read its methods with keywords. Julia
#      has one function for each call with keywords (`Core.kwcall`), and the
#      third type of its signature is the function of the call.
#   L  a type `T`: a query read the constructors of `T` with keywords
#   U  the evaluation used what type inference of this process found (one
#      entry for all forms)
#
# Code that the results process compiled lists what it calls and reads with no
# dispatch (the edges of its code instance), and no other process has that
# list. The record of a form that ran such code holds an entry for each edge,
# through each callee that the process inferred too (`rc_code_entries`): the
# callee, the binding, and the query of a call with no one method.
#
# Type inference at run time gives code a type that a result can hold: the
# element type of a comprehension. It also runs when the results process
# compiles a function, which it does for code that the interpreter can not
# run: such code lists what it calls with no dispatch, and no other process
# has that list. Inference reads the methods of each function that the
# inferred code can call, so its queries are `F` and `C` entries. It also
# takes what an earlier inference of the process found, and the record of the
# form of now does not hold the queries of that earlier one. So a form that
# used inference, or code that the process compiled, depends on each query of
# the whole results process: its `U` entry is touched when an `F` or a `C`
# entry of any record is, and when a change defines a function that had no
# method. The record is on from the start of the results process to its end
# for that reason, also between the forms.
#
# A form is *open* when its record does not bound its evaluation; the trial
# then evaluates it as with no record:
#   thunk      it ran a top-level expression that Julia compiled
#   compiled   it ran code that the process compiled before the record
#              started, and an edge of that code has no entry
#   docs       it read a docstring, which a definition writes into a table
#   noplace    it used a thing of the program that the image does not hold:
#              a method, a module, or a type whose methods reflection read
#
# The record does not see: a callback that C code calls through a pointer of
# `@cfunction`; a value that the evaluation of a changed definition writes into
# the program; the line of a method that a form reads by reflection.
#
# `RC_RECORD_CHECK` is the check of the rule: the trial evaluates each spared
# candidate too, and it reports each one that differs. The gates run with it.

# The record of the image of this process, or `nothing` for none: the trial
# then spares no candidate.
const RC_RECORD = Ref{Any}(nothing)

# Whether the trial evaluates each spared candidate and reports what the record
# missed.
const RC_RECORD_CHECK = Ref(false)

# Whether the Julia of this process has the record of uses.
function rc_has_use_record()
    handle = unsafe_load(cglobal(:jl_libjulia_internal_handle, Ptr{Cvoid}))
    return Base.Libc.Libdl.dlsym(handle, :jl_set_use_record; throw_error = false) !== nothing
end

# ── the record of the results process ───────────────────────────────────────

const RC_NO_NAME = Symbol("")

# An entry of a record: its letter, a place, and the name of an `N` entry.
const RcUseEntry = Tuple{Char, Int, Symbol}

# The records of the candidates of one results process.
#   holder       - the holder of the runtime: its first element is the table
#   interpreter  - the entry of the interpreter, which a code instance of an
#                  interpreted method has as its `invoke`
#   started      - the world in which the evaluation of now started
#   ids          - the number of each entry
#   entries      - the entries, by their number
#   uses         - the numbers of the entries of each candidate, by its index
#   open         - why each open candidate is open, and the first object that
#                  opened it, by its index
#   running      - the record is on between the evaluations too
#                  (`rc_record_start!`)
#   before       - the code instances with machine code that the process made
#                  before the record started
#   walked       - the entries of the edges of each code instance that the
#                  process made, or why they have no entries
mutable struct RcRecorder
    holder::Vector{Any}
    interpreter::Ptr{Cvoid}
    started::UInt
    ids::Dict{RcUseEntry, Int}
    entries::Vector{RcUseEntry}
    uses::Dict{Int, Vector{Int}}
    open::Dict{Int, Tuple{Symbol, String}}
    running::Bool
    before::Base.IdSet{Any}
    walked::IdDict{Any, Any}
end
RcRecorder() = RcRecorder(Any[Memory{Any}(undef, 32)], unsafe_load(cglobal(:jl_fptr_interpret_call_addr, Ptr{Cvoid})), UInt(0),
                          Dict{RcUseEntry, Int}(), RcUseEntry[], Dict{Int, Vector{Int}}(), Dict{Int, Tuple{Symbol, String}}(),
                          false, Base.IdSet{Any}(), IdDict{Any, Any}())

# The index of the record of what runs between the evaluations of the
# candidates: no form has it. Its queries are entries as those of a form.
const RC_BACKGROUND_RECORD = 0

# Start the record of the whole process: from here on, the runtime records
# what runs between the evaluations too, until `rc_record_stop!`. The code that
# the process compiled before this call has no record of its inference.
function rc_record_start!(recorder::RcRecorder)
    rc_each_instance() do mi
        code = rc_code_made_here(mi, recorder.interpreter)
        code === nothing || push!(recorder.before, code)
    end
    recorder.running = true
    recorder.holder[1] = Memory{Any}(undef, 32)
    ccall(:jl_set_use_record, Cvoid, (Any,), recorder.holder)
    return nothing
end
rc_record_start!(::Nothing) = nothing

function rc_record_stop!(recorder::RcRecorder)
    recorder.running || return nothing
    ccall(:jl_set_use_record, Cvoid, (Any,), nothing)
    recorder.running = false
    rc_take_uses!(recorder, RC_BACKGROUND_RECORD)
    return nothing
end
rc_record_stop!(::Nothing) = nothing

# A short text of an object that opened a form, in one line. A method instance
# has its signature and each code instance of the runtime that it holds:
# whether the image holds it, its worlds, and whether it has an entry.
function rc_use_text(@nospecialize(used), interpreter::Ptr{Cvoid})
    text = used isa Core.Binding ? string(used.globalref.mod, ".", used.globalref.name) : string(typeof(used), " ", used)
    if used isa Core.MethodInstance
        text = string(first(string(used.specTypes), 160), rc_image_place(used) == 0 ? " (made here)" : "")
        ci = isdefined(used, :cache) ? used.cache : nothing
        while ci isa Core.CodeInstance
            ci.owner === nothing &&
                (text = string(text, " [", rc_image_place(ci) == 0 ? "here" : "image", " ", Int(ci.min_world), ":",
                               ci.max_world == typemax(UInt) ? "end" : string(Int(ci.max_world)), " ",
                               ci.invoke == C_NULL ? "no entry" : ci.invoke == interpreter ? "interpreter" : "code", "]"))
            ci = isdefined(ci, :next) ? ci.next : nothing
        end
    end
    return first(replace(text, '\n' => ' '), 400)
end

# Run `evaluate`, the evaluation of the candidate `index`, with the record of
# uses, and add what it used to the record of the candidate. With no recorder,
# only run it.
rc_recorded_uses(evaluate, ::Nothing, index::Int) = evaluate()
function rc_recorded_uses(evaluate, recorder::RcRecorder, index::Int)
    if recorder.running
        ccall(:jl_set_use_record, Cvoid, (Any,), nothing)
        rc_take_uses!(recorder, RC_BACKGROUND_RECORD)
    end
    recorder.holder[1] = Memory{Any}(undef, 32)
    recorder.started = Base.get_world_counter()
    ccall(:jl_set_use_record, Cvoid, (Any,), recorder.holder)
    try
        return evaluate()
    finally
        ccall(:jl_set_use_record, Cvoid, (Any,), nothing)
        rc_take_uses!(recorder, index)
        if recorder.running
            recorder.holder[1] = Memory{Any}(undef, 32)
            ccall(:jl_set_use_record, Cvoid, (Any,), recorder.holder)
        end
    end
end

function rc_take_uses!(recorder::RcRecorder, index::Int)
    table = recorder.holder[1]::Memory{Any}
    world = Base.get_world_counter()
    uses = get!(() -> Int[], recorder.uses, index)
    entries = RcUseEntry[]
    for slot in 1:2:length(table)
        isassigned(table, slot) && isassigned(table, slot + 1) || continue
        empty!(entries)
        why = rc_use_entries!(entries, table[slot], world, recorder)
        why === nothing ||
            haskey(recorder.open, index) || (recorder.open[index] = (why, rc_use_text(table[slot], recorder.interpreter)))
        for entry in entries
            id = get!(recorder.ids, entry) do
                push!(recorder.entries, entry)
                length(recorder.entries)
            end
            push!(uses, id)
        end
    end
    return nothing
end

# The code that a call of the method instance runs in `world`, as the runtime
# selects it: the first code instance of the runtime that is valid there and
# has an entry. `nothing` for none.
function rc_running_code(mi::Core.MethodInstance, world::UInt)
    isdefined(mi, :cache) || return nothing
    ci = mi.cache
    while true
        ci.owner === nothing && ci.min_world <= world <= ci.max_world && ci.invoke != C_NULL && return ci
        isdefined(ci, :next) || return nothing
        ci = ci.next
    end
end

# The machine code of the method instance that this process made: a code
# instance of the runtime with an entry that is not the interpreter, and that
# the image does not hold; `nothing` for none. The worlds of the code do not
# count: a later definition can end them, and a call of before ran the code.
function rc_code_made_here(mi::Core.MethodInstance, interpreter::Ptr{Cvoid})
    isdefined(mi, :cache) || return nothing
    ci = mi.cache
    while true
        ci.owner === nothing && ci.invoke != C_NULL && ci.invoke != interpreter && rc_image_place(ci) == 0 && return ci
        isdefined(ci, :next) || return nothing
        ci = ci.next
    end
end

# Whether the image holds code of the method instance that is valid: a code
# instance of the runtime, with machine code or with what inference found
# only. Julia marks such code invalid in each process from the image after a
# change of what it calls or reads with no dispatch.
function rc_has_image_code(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return false
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world == typemax(UInt) && rc_image_place(ci) != 0 && return true
        isdefined(ci, :next) || return false
        ci = ci.next
    end
end

# Whether the module holds the code of type inference. The compiler has one
# module more, which the runtime calls when a binding gets another partition:
# its code marks compiled code invalid and infers nothing.
function rc_is_of_compiler(mod::Module)
    while true
        mod === Base.Compiler.ReinferUtils && return false
        mod === Base.Compiler && return true
        parent = parentmodule(mod)
        parent === mod && return false
        mod = parent
    end
end

# The functions of Julia that read a docstring. A definition with a docstring
# writes it into a table of its module, and no record holds that table.
const RC_DOC_READERS = (:meta, :_doc, :doc, :hasdoc, :undocumented_names, :apropos, :lookup_doc, :summarize)

function rc_reads_docs(method::Method)
    root = nameof(Base.moduleroot(method.module))
    if method.module === Base.Docs
        method.name in RC_DOC_READERS && return true
        parameters = Base.unwrap_unionall(method.sig).parameters
        return method.name === :docstr && length(parameters) >= 2 && parameters[2] === Base.Docs.Binding
    end
    return root === :REPL && method.name in RC_DOC_READERS
end

# Whether `x` is the type that dispatch gives a call of a type, `TypeEgal{T}`
# (a Julia with that type).
rc_is_type_egal(@nospecialize(x)) = isdefined(Core, :TypeEgal) && x isa getfield(Core, :TypeEgal)

# The type of the function of a signature, or `nothing` for a signature with
# none.
function rc_function_type(@nospecialize(signature))
    parameters = Base.unwrap_unionall(signature).parameters
    return isempty(parameters) ? nothing : parameters[1]
end

# Add to `entries` the entry of a binding. Answer why it has none, or `nothing`.
function rc_binding_entry!(entries::Vector{RcUseEntry}, binding::Core.Binding)
    place = rc_image_place(binding)
    if place != 0
        push!(entries, ('B', place, RC_NO_NAME))
        return nothing
    end
    mod = rc_image_place(binding.globalref.mod)
    mod == 0 && return :noplace
    push!(entries, ('N', mod, binding.globalref.name))
    return nothing
end

# Add to `entries` the entry of a query of the methods of a function: `query`
# is the tuple type of the query, or the type of the function. A query of
# `Core.kwcall` is a query of the function of the call with keywords, the third
# type of its signature. Answer why the query has no entry, or `nothing`; a
# query of a type that the evaluation itself made (the type of a `->` of its
# text, each method of which is newer than `started`) is a part of the form.
function rc_query_entry!(entries::Vector{RcUseEntry}, @nospecialize(query), world::UInt, started::UInt)
    self = query
    keywords = false
    tuple = query isa Type ? Base.unwrap_unionall(query) : nothing
    if tuple isa DataType && tuple.name === Tuple.name
        parameters = tuple.parameters
        isempty(parameters) && return nothing
        self = parameters[1]
        if self === typeof(Core.kwcall) && length(parameters) >= 3
            self = parameters[3]
            keywords = true
        end
    end
    # The type of a call of the type `T` itself is `Type{T}`, or `TypeEgal{T}`
    # from dispatch.
    of = rc_is_type_egal(self) ? getfield(self, :T) :
         self isa DataType && self.name === Type.body.name ? self.parameters[1] : nothing
    if of isa Type && !Base.has_free_typevars(of)
        place = rc_image_place(of)
        if place != 0
            push!(entries, (keywords ? 'L' : 'C', place, RC_NO_NAME))
            return nothing
        end
        return rc_is_made_since(Type{of}, world, started) ? nothing : :noplace
    end
    # A type with a variable of the signature stands for each function.
    (self isa Type && !rc_is_type_egal(self) && !Base.has_free_typevars(self)) || (self = Any)
    place = rc_image_place(self)
    if place != 0
        push!(entries, (keywords ? 'K' : 'F', place, RC_NO_NAME))
        return nothing
    end
    return rc_is_made_since(self, world, started) ? nothing : :noplace
end

# The code of the method instance that this process inferred and that is
# valid: a code instance of the runtime that the image does not hold, with
# machine code or with what inference found only. `nothing` for none.
function rc_code_inferred_here(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return nothing
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world == typemax(UInt) && isdefined(ci, :edges) && rc_image_place(ci) == 0 && return ci
        isdefined(ci, :next) || return nothing
        ci = ci.next
    end
end

# The entries of the edges of `root`, a code instance that this process made,
# through each callee whose code the process inferred too; or why an edge has
# no entry. An edge is what Julia keeps a back edge for
# (`ForwardToBackedgeIterator`): a callee, a binding, or the signature of a
# call with no one method. A callee with valid code in the image ends the
# walk: Julia marks that code invalid in each process from the image.
function rc_code_entries(recorder::RcRecorder, root::Core.CodeInstance, world::UInt)
    known = get(recorder.walked, root, nothing)
    known === nothing || return known
    entries = RcUseEntry[]
    seen = Base.IdSet{Any}()
    push!(seen, root)
    queue = Any[root]
    why = nothing
    while !isempty(queue) && why === nothing
        code = pop!(queue)::Core.CodeInstance
        if !isdefined(code, :edges)
            why = :compiled
            break
        end
        for (signature, item) in Base.Compiler.ForwardToBackedgeIterator(code.edges)
            if item isa Core.Binding
                why = rc_binding_entry!(entries, item)
            elseif item isa Core.MethodInstance
                # An `invoke` names the signature that selects the method.
                signature === nothing || (why = rc_query_entry!(entries, signature, world, typemax(UInt)))
                method = item.def
                if why === nothing && method isa Method
                    place = rc_image_place(method)
                    own = rc_image_place(item)
                    place == 0 || push!(entries, own != 0 ? ('I', own, RC_NO_NAME) : ('M', place, RC_NO_NAME))
                    if !rc_has_image_code(item)
                        inner = rc_code_inferred_here(item)
                        inner === nothing || inner in seen || (push!(seen, inner); push!(queue, inner))
                    end
                end
            else
                why = rc_query_entry!(entries, signature, world, typemax(UInt))
            end
            why === nothing || break
        end
    end
    return recorder.walked[root] = why === nothing ? unique!(entries) : why
end

# Add to `entries` the entries of an object that the runtime recorded in
# `world`, in the evaluation of `recorder` (which started in the world
# `recorder.started`). Answer why the object opens the form, or `nothing`.
function rc_use_entries!(entries::Vector{RcUseEntry}, @nospecialize(used), world::UInt, recorder::RcRecorder)
    started = recorder.started
    shared = ('U', 0, RC_NO_NAME)
    if used isa Core.MethodInstance
        method = used.def
        method isa Method || return :thunk
        self = rc_function_type(method.sig)
        # A builtin has no method that an edit can change.
        self isa Type && !Base.has_free_typevars(self) && self <: Core.Builtin && return nothing
        if rc_is_of_compiler(method.module)
            push!(entries, shared)
            return nothing
        end
        rc_reads_docs(method) && return :docs
        # Code that this process compiled lists what it calls with no
        # dispatch, and no other process has that list: the record holds an
        # entry for each edge of it. Code of the image for the same instance
        # has the same list, and Julia keeps it valid or not. When an edge has
        # no entry, the queries of the inference of the code stand for it,
        # which the record holds for code that is newer than its start.
        made = rc_has_image_code(used) ? nothing : rc_code_made_here(used, recorder.interpreter)
        if made !== nothing
            walked = rc_code_entries(recorder, made, world)
            if walked isa Symbol
                made in recorder.before && return :compiled
                push!(entries, shared)
            else
                append!(entries, walked)
            end
        end
        place = rc_image_place(method)
        # A method that the evaluation itself made is a part of the form: the
        # function of a `->`, of a `do` block or of a comprehension of its
        # text.
        place == 0 && return method.primary_world > started ? nothing : :noplace
        own = rc_image_place(used)
        push!(entries, own != 0 ? ('I', own, RC_NO_NAME) : ('M', place, RC_NO_NAME))
        return nothing
    elseif used isa Core.Binding
        return rc_binding_entry!(entries, used)
    elseif used isa Module
        place = rc_image_place(used)
        place == 0 && return :noplace
        push!(entries, ('E', place, RC_NO_NAME))
        return nothing
    end
    return rc_query_entry!(entries, used, world, started)
end

# Whether each method of the functions of the type `self` in `world` is newer
# than the world `started`, and the type has one.
function rc_is_made_since(@nospecialize(self), world::UInt, started::UInt)
    Base.has_free_typevars(self) && return false
    matches = Base._methods_by_ftype(Tuple{self, Vararg{Any}}, -1, world)
    matches isa Vector && !isempty(matches) || return false
    return all(match -> (match::Core.MethodMatch).method.primary_world > started, matches)
end

# Write the records to `report`: a line `use entry <number> <letter> <place>
# [<name>]` for each entry, a line `use form <key> <numbers>` or `use form
# <key> open <why> <text>` for each candidate with a key in `form_keys`
# (`rc_form_keys`), and a line `use done <forms> <open> <entries>` at the end.
# The numbers are decimal, and the keys and the places are hexadecimal.
function rc_record_report!(report::IO, recorder::RcRecorder, form_keys::Dict{Int, UInt})
    for (id, (letter, place, name)) in enumerate(recorder.entries)
        print(report, "use entry ", id, " ", letter, " ", string(place; base = 16))
        name === RC_NO_NAME || print(report, " ", name)
        println(report)
    end
    forms, opened = 0, 0
    for index in sort!(collect(keys(recorder.uses)))
        key = get(form_keys, index, nothing)
        key === nothing && continue
        uses = recorder.uses[index]
        forms += 1
        why = get(recorder.open, index, nothing)
        opened += why !== nothing
        if why === nothing
            println(report, "use form ", string(key; base = 16), " ", join(sort!(unique!(uses)), ' '))
        else
            println(report, "use form ", string(key; base = 16), " open ", why[1], " ", why[2])
        end
    end
    println(report, "use done ", forms, " ", opened, " ", length(recorder.entries))
    return nothing
end

# ── the record of an image, as the trial reads it ───────────────────────────

# The records of the forms of an image.
#   entries  - each entry, by its number
#   forms    - the numbers of the entries of each form that is not open, by
#              its key
#   open     - why each open form is open, by its key
struct RcRecord
    entries::Vector{RcUseEntry}
    forms::Dict{UInt, Vector{Int32}}
    open::Dict{UInt, Symbol}
end

# The record that the lines `lines` hold: the lines of `rc_record_report!`
# with no `use ` at the start.
function rc_read_record(lines)
    entries = RcUseEntry[]
    forms = Dict{UInt, Vector{Int32}}()
    open = Dict{UInt, Symbol}()
    for line in lines
        if startswith(line, "entry ")
            # The name of an `N` entry is the rest of the line.
            parts = split(line, ' '; limit = 5)
            parse(Int, parts[2]) == length(entries) + 1 || error("rc: record: the entries are not in order")
            push!(entries, (parts[3][1], parse(Int, parts[4]; base = 16), length(parts) >= 5 ? Symbol(parts[5]) : RC_NO_NAME))
        elseif startswith(line, "form ")
            parts = split(line, ' '; keepempty = false)
            key = parse(UInt, parts[2]; base = 16)
            if length(parts) >= 4 && parts[3] == "open"
                open[key] = Symbol(parts[4])
            else
                forms[key] = Int32[parse(Int32, parts[index]) for index in 3:length(parts)]
            end
        end
    end
    return RcRecord(entries, forms, open)
end

# The object of the image at a place (`rc_image_place`).
function rc_image_object(place::Int)
    core = Int(UInt(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), Core)))
    return unsafe_pointer_to_objref(Ptr{Cvoid}(UInt(core + (place >> 1))))
end

# ── the candidates that a trial spares ──────────────────────────────────────

# The record of a trial, and what the changes of the trial touched of it.
#   record     - the record of the image
#   objects    - the object of each entry: a method instance, a method, a
#                binding, a module, or a type
#   types      - for an entry with methods, the tuple type that a signature
#                meets when a method of that signature can take a call of the
#                entry
#   functions  - the type of the function of `types`, or `nothing`
#   names      - the count of the names of the module of an `E` entry before
#                the changes
#   touched    - the entries that a change touched
#   shared     - the number of the `U` entry, or 0 for none
#   forms      - the entries of each candidate with a record, by its index
#   world      - the world of before the changes
#   holds      - whether the rule holds: each evaluated change is of a kind
#                whose effect the record bounds (`RC_SPARING_KINDS`)
#   why        - why the rule ended
#   spared     - the candidates that the rule spared
#   seconds    - the time of the rule
mutable struct RcSparing
    record::RcRecord
    objects::Vector{Any}
    types::Vector{Any}
    functions::Vector{Any}
    names::Vector{UInt}
    touched::BitVector
    shared::Int
    forms::Dict{Int, Vector{Int32}}
    world::UInt
    holds::Bool
    why::String
    spared::Set{Int}
    seconds::Float64
end

# A print of what a list of the names of the module `mod` can show: the count
# of its names, each name that it exports or marks as public with how, and the
# count of the modules that it uses.
function rc_names_print(mod::Module)
    print = hash(length(Base.invokelatest(names, mod; all = true, imported = true)))
    for name in sort!(Base.invokelatest(Base.unsorted_names, mod)::Vector{Symbol})
        print = hash((name, Base.invokelatest(Base.isexported, mod, name)::Bool), print)
    end
    return hash(length(ccall(:jl_module_usings, Any, (Any,), mod)::Vector{Any}), print)
end

# Whether the meaning that the binding had in the world `world` has an end
# now: its partition of that world ended, and the partition of now has another
# kind or another value. A partition that only shows its name in another way,
# after an export that comes or leaves, keeps the meaning.
function rc_meaning_ended(binding::Core.Binding, world::UInt)
    old = Base.lookup_binding_partition(world, binding)
    old.max_world == typemax(UInt) && return false
    now = Base.lookup_binding_partition(Base.get_world_counter(), binding)
    Base.binding_kind(old) == Base.binding_kind(now) || return true
    isdefined(old, :restriction) == isdefined(now, :restriction) || return true
    return isdefined(old, :restriction) && old.restriction !== now.restriction
end

# The sparing of a trial with the record of the image, in the program of
# before the changes; `nothing` when the trial spares no candidate: no record,
# or a reach of each candidate, whose reason no record bounds.
function rc_trial_sparing(candidates::Vector{RcCandidate}, form_keys::Dict{Int, UInt}, whole::Bool)
    record = RC_RECORD[]
    record isa RcRecord && !whole || return nothing
    forms = Dict{Int, Vector{Int32}}()
    for candidate in candidates
        key = get(form_keys, candidate.index, nothing)
        key === nothing && continue
        uses = get(record.forms, key, nothing)
        uses === nothing || (forms[candidate.index] = uses)
    end
    return rc_sparing(record, forms)
end

# The sparing of the candidates of `forms`, the entries of each one by its
# index, with the entries of `record`, in the program of now.
function rc_sparing(record::RcRecord, forms::Dict{Int, Vector{Int32}})
    started = time()
    count = length(record.entries)
    objects = Vector{Any}(undef, count)
    types = Vector{Any}(nothing, count)
    functions = Vector{Any}(nothing, count)
    names = zeros(UInt, count)
    shared = 0
    for (id, (letter, place, name)) in enumerate(record.entries)
        if letter == 'U'
            objects[id] = nothing
            shared = id
            continue
        end
        object = rc_image_object(place)
        if letter == 'I'
            types[id] = (object::Core.MethodInstance).specTypes
        elseif letter == 'M'
            types[id] = (object::Method).sig
        elseif letter == 'N'
            object = GlobalRef(object::Module, name).binding
        elseif letter == 'E'
            names[id] = rc_names_print(object::Module)
        elseif letter == 'F'
            types[id] = Tuple{object::Type, Vararg{Any}}
        elseif letter == 'C'
            types[id] = Tuple{Type{object::Type}, Vararg{Any}}
        elseif letter == 'K'
            types[id] = Tuple{typeof(Core.kwcall), Any, object::Type, Vararg{Any}}
        elseif letter == 'L'
            types[id] = Tuple{typeof(Core.kwcall), Any, Type{object::Type}, Vararg{Any}}
        end
        objects[id] = object
        types[id] === nothing || (functions[id] = rc_function_type(types[id]))
    end
    return RcSparing(record, objects, types, functions, names, falses(count), shared, forms, Base.get_world_counter(), true, "",
                     Set{Int}(), time() - started)
end

# Whether no value can be of both types of a function: two concrete types that
# are not types of types.
rc_functions_apart(@nospecialize(a), @nospecialize(b)) =
    a isa DataType && b isa DataType && a !== b && isconcretetype(a) && isconcretetype(b)

# Touch the entry of the inference of the results process (`U`): a query of
# some form is touched, or a change defined a function that had no method.
function rc_touch_shared!(sparing::RcSparing)
    sparing.shared == 0 || (sparing.touched[sparing.shared] = true)
    return nothing
end

# Whether the entry holds a query of the methods of a function.
rc_is_query(sparing::RcSparing, id::Int) = sparing.record.entries[id][1] in ('F', 'C', 'K', 'L')

# Touch each entry whose calls a method of `methods` can take: a method that a
# change defined, replaced or removed.
function rc_touch_methods!(sparing::RcSparing, methods)
    started = time()
    for method in methods
        signature = (method::Method).sig
        self = rc_function_type(signature)
        # A function with no method in the world of before the changes is a
        # new one: inferred code that named it gave no type for its call.
        # The type of a constructor of a type with parameters has a variable:
        # it counts as new.
        before = self isa Type && !Base.has_free_typevars(self) ?
                 Base._methods_by_ftype(Tuple{self, Vararg{Any}}, 1, sparing.world) : Any[]
        before isa Vector && isempty(before) && rc_touch_shared!(sparing)
        for id in eachindex(sparing.types)
            sparing.touched[id] && continue
            types = sparing.types[id]
            types === nothing && continue
            rc_functions_apart(self, sparing.functions[id]) && continue
            typeintersect(types, signature) === Union{} && continue
            sparing.touched[id] = true
            rc_is_query(sparing, id) && rc_touch_shared!(sparing)
        end
    end
    sparing.seconds += time() - started
    return nothing
end

# Whether code of the method instance that was valid in `world` has an end
# now: Julia marked it invalid.
function rc_code_ended(mi::Core.MethodInstance, world::UInt)
    isdefined(mi, :cache) || return false
    ci = mi.cache
    while true
        ci.owner === nothing && ci.min_world <= world <= ci.max_world < typemax(UInt) && return true
        isdefined(ci, :next) || return false
        ci = ci.next
    end
end

# Whether code of a method of the functions of the tuple type `types` that was
# valid in `world` has an end now. Reflection reads what inference knows of
# such code: the type that a call gives.
function rc_function_code_ended(@nospecialize(types), world::UInt)
    matches = Base._methods_by_ftype(types, -1, world)
    matches isa Vector || return true
    for match in matches
        for mi in Base.specializations((match::Core.MethodMatch).method)
            mi isa Core.MethodInstance && rc_code_ended(mi, world) && return true
        end
    end
    return false
end

# Touch each entry that the program of now shows as changed since the world of
# the sparing: code that Julia marked invalid, a binding with another
# partition, a module with another count of names.
function rc_touch_changed!(sparing::RcSparing)
    started = time()
    world = sparing.world
    for (id, (letter, _, _)) in enumerate(sparing.record.entries)
        sparing.touched[id] && continue
        object = sparing.objects[id]
        if letter == 'I'
            rc_code_ended(object::Core.MethodInstance, world) && (sparing.touched[id] = true)
        elseif letter == 'B' || letter == 'N'
            rc_meaning_ended(object::Core.Binding, world) && (sparing.touched[id] = true)
        elseif letter == 'E'
            rc_names_print(object::Module) == sparing.names[id] || (sparing.touched[id] = true)
        elseif letter in ('F', 'C', 'K', 'L')
            rc_function_code_ended(sparing.types[id], world) || continue
            sparing.touched[id] = true
            rc_touch_shared!(sparing)
        end
    end
    sparing.seconds += time() - started
    return nothing
end

# End the rule: the trial spares no candidate from here on.
function rc_spare_end!(sparing::RcSparing, why::String)
    sparing.holds || return nothing
    sparing.holds = false
    sparing.why = why
    return nothing
end
rc_spare_end!(::Nothing, why::String) = nothing

# The kinds of the items whose evaluation changes only what a record holds: a
# definition of a method or of a macro defines methods, and an `export`, a
# `using` or an `import` line changes the meaning of names, how a module shows
# its names, and which modules it uses.
const RC_SPARING_KINDS = (:method, :macro, :export, :using)

# The kinds of them that change the meaning of names. Type inference of the
# results process reads the meaning of a name with no entry, so such a change
# touches the entry that all forms with inference share.
const RC_NAME_KINDS = (:export, :using)

# The ways in which a name leaves its module by a line of these kinds
# (`RcNameRemoval`): the record holds each binding that an evaluation asked
# for, so the end of the meaning of the name touches its entries.
const RC_SPARING_REMOVALS = (:exported, :imported, :replaced)

# The removals of the trial left the program: touch what their methods took,
# or end the rule for a removal of another thing.
rc_spare_removals!(::Nothing, evaluation::RcEvaluation) = nothing
function rc_spare_removals!(sparing::RcSparing, evaluation::RcEvaluation)
    for removal in evaluation.names
        removal.how in RC_SPARING_REMOVALS ||
            return rc_spare_end!(sparing, string("the edit removes the name ", removal.name, " of ", removal.where))
    end
    isempty(evaluation.names) || rc_touch_shared!(sparing)
    for removal in evaluation.removals
        all(item -> item.kind in RC_SPARING_KINDS, removal.old_items) ||
            return rc_spare_end!(sparing, string("the edit removes ", removal.where))
        rc_touch_methods!(sparing, removal.old_methods)
    end
    rc_touch_changed!(sparing)
    return nothing
end

# The trial evaluated `change`, which defined `defined` in place of
# `replaced`, the methods of the change of before its evaluation: touch what
# those methods can take and what has another meaning now, or end the rule for
# a change of a kind that the record does not bound.
rc_spare_change!(::Nothing, change::RcChange, defined::Vector{Method}, replaced::Vector{Method}) = nothing
function rc_spare_change!(sparing::RcSparing, change::RcChange, defined::Vector{Method}, replaced::Vector{Method})
    sparing.holds || return nothing
    item = change.item
    item !== nothing && item.kind in RC_SPARING_KINDS ||
        return rc_spare_end!(sparing, string("the trial evaluated ", change.where, ", of a kind that the record does not bound"))
    item.kind in RC_NAME_KINDS && rc_touch_shared!(sparing)
    rc_touch_methods!(sparing, defined)
    rc_touch_methods!(sparing, replaced)
    rc_touch_changed!(sparing)
    return nothing
end

# Whether the candidate can be one that listed the names of a module whose
# names differ now: its record holds a touched entry of the names of a module.
# With no record of the candidate, and after the end of the rule, the answer is
# `true`: nothing tells that it did not.
rc_lists_other_names(::Nothing, index::Int) = true
function rc_lists_other_names(sparing::RcSparing, index::Int)
    sparing.holds || return true
    uses = get(sparing.forms, index, nothing)
    uses === nothing && return true
    return any(id -> sparing.touched[id] && sparing.record.entries[id][1] == 'E', uses)
end

# Whether the trial spares the candidate: the rule holds, the candidate has a
# record, and no change touched an entry of it.
rc_is_spared!(::Nothing, candidate::RcCandidate) = false
rc_is_spared!(sparing::RcSparing, candidate::RcCandidate) = rc_is_spared!(sparing, candidate.index)
function rc_is_spared!(sparing::RcSparing, index::Int)
    # A candidate that a run of the trial compares again after a change has
    # the answer of now.
    delete!(sparing.spared, index)
    sparing.holds || return false
    uses = get(sparing.forms, index, nothing)
    uses === nothing && return false
    for id in uses
        sparing.touched[id] && return false
    end
    push!(sparing.spared, index)
    return true
end

# A text of the object of an entry, in one line.
function rc_entry_text(sparing::RcSparing, id::Int)
    letter = sparing.record.entries[id][1]
    object = sparing.objects[id]
    text = letter == 'U' ? "the inference of the results process" :
           object isa Core.MethodInstance ? string(object.specTypes) :
           object isa Core.Binding ? string(object.globalref.mod, ".", object.globalref.name) : string(object)
    return string(letter, " ", first(replace(text, '\n' => ' '), 200))
end

# Write to `report` the line `record <held> <forms> <open> <spared> <touched>
# <seconds> <why>` of the trial, and a line `touched <forms> <text>` for each
# of the touched entries that the most candidates hold (8 at most).
rc_sparing_report!(report::IO, ::Nothing) = nothing
function rc_sparing_report!(report::IO, sparing::RcSparing)
    println(report, "record ", sparing.holds ? 1 : 0, " ", length(sparing.forms), " ", length(sparing.record.open), " ",
            length(sparing.spared), " ", count(sparing.touched), " ", round(sparing.seconds; digits = 3), " ", sparing.why)
    held = Dict{Int, Int}()
    for uses in values(sparing.forms), id in uses
        sparing.touched[id] && (held[id] = get(held, id, 0) + 1)
    end
    for (id, forms) in first(sort!(collect(held); by = last, rev = true), 8)
        println(report, "touched ", forms, " ", rc_entry_text(sparing, id))
    end
    return nothing
end
