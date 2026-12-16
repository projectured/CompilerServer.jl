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
#   M  a method: the image does not hold the instance of the call
#   B  a binding
#   N  a binding that the results process made, by the place of its module and
#      its name: code asked for a name that the module does not bind
#   E  a module whose names code listed
#   F  the type of a function whose methods a query read. For a type with
#      parameters that the image does not hold, as the type of a closure, it is
#      the type with no parameter.
#   C  a type `T`: a query read the methods of `Type{T}`, its constructors
#   P  a type `T` with parameters: a query read the constructors of a type
#      `T{...}` that the image does not hold, or whose parameters the query
#      does not tell, as `Dict{K, V}` in code that does not know `K` and `V`
#   K  the type of a function: a query read its methods with keywords. Julia
#      has one function for each call with keywords (`Core.kwcall`), and the
#      third type of its signature is the function of the call.
#   L  a type `T`: a query read the constructors of `T` with keywords
#   U  the evaluation used what type inference of this process found, and no
#      other entry bounds it (one entry for all forms)
#
# Code that the results process compiled lists what it calls and reads with no
# dispatch (the edges of its code instance), and no other process has that
# list. The record of a form that ran such code holds an entry for each edge,
# through each callee that the process inferred too (`rc_code_entries`): the
# callee, the binding, and the query of a call with no one method. The same
# holds for code of a file of changes for an instance that the holder made: the
# instance has no place that the processes share, so no entry of its own tells
# that Julia marked the code invalid.
#
# Type inference at run time gives code a type that a result can hold: the
# element type of a comprehension. Julia asks such a question with
# `Compiler.return_type`, for the tuple type of a call, and the record tells
# that tuple type (`rc_inference_question`). Inference keeps the code that it
# inferred for the answer, so the entries of the question are those of that
# code (`rc_question_entries!`).
#
# Code can run inference in another way: reflection such as `code_typed`. What
# the record holds then does not bound the answer. Inference takes what an
# earlier inference of the process found, and its queries of now do not show
# that. So the form has the entry `U`, which each such form shares: it depends
# on each query of the whole results process. The entry is touched when an `F`
# or a `C` entry of any record is, and when a change defines a function that had
# no method. The record is on from the start of the results process to its end
# for that reason, also between the forms. A form has the entry too when a
# question or code that the process compiled has an edge with no entry. The
# record finds the other ways of inference in the edges of the code that ran
# (`rc_runs_inference`) and in the names that code read.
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
# A change touches entries by what its evaluation did, and not by its text: the
# methods that it defined or replaced, the names that have another meaning
# after it, and the values that it changed in place (`values.jl`).
#
# The record does not see: a callback that C code calls through a pointer of
# `@cfunction`; a write of the evaluation of a changed definition into a value
# of another package; the line of a method that a form reads by reflection.
#
# `RC_RECORD_CHECK` is the check of the rule: the trial evaluates each spared
# candidate too, and it reports each one that differs. The check of the load
# order (`order.jl`) then also takes its long way. The gates run with it.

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

# The entry of the inference of the process.
const RC_SHARED_ENTRY = ('U', 0, RC_NO_NAME)::RcUseEntry

# The letters of the entries of a query of the methods of a function.
const RC_QUERY_LETTERS = ('F', 'C', 'P', 'K', 'L')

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
#   inferring    - whether the code of each method instance runs inference
#                  with no question (`rc_runs_inference`)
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
    inferring::IdDict{Any, Bool}
end
RcRecorder() = RcRecorder(Any[Memory{Any}(undef, 32)], unsafe_load(cglobal(:jl_fptr_interpret_call_addr, Ptr{Cvoid})), UInt(0),
                          Dict{RcUseEntry, Int}(), RcUseEntry[], Dict{Int, Vector{Int}}(), Dict{Int, Tuple{Symbol, String}}(),
                          false, Base.IdSet{Any}(), IdDict{Any, Any}(), IdDict{Any, Bool}())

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
    # Whether inference ran, and whether a question or the compile of a function
    # says why.
    inferred, asked = false, false
    for slot in 1:2:length(table)
        isassigned(table, slot) && isassigned(table, slot + 1) || continue
        used = table[slot]
        empty!(entries)
        if used isa Core.MethodInstance && used.def isa Method && rc_is_of_compiler(used.def.module)
            inferred |= rc_is_inference(used)
            if used.def.name === :_return_type
                asked = true
                question = rc_inference_question(used)
                (question === nothing || !rc_question_entries!(entries, question, world, recorder)) && push!(entries, RC_SHARED_ENTRY)
            elseif used.def.name === :typeinf_ext_toplevel
                # The code that it compiled has its own entries, when it runs.
                asked = true
            end
        else
            why = rc_use_entries!(entries, used, world, recorder)
            why === nothing ||
                haskey(recorder.open, index) || (recorder.open[index] = (why, rc_use_text(used, recorder.interpreter)))
        end
        rc_add_uses!(recorder, uses, entries)
    end
    inferred && !asked && rc_add_uses!(recorder, uses, RcUseEntry[RC_SHARED_ENTRY])
    return nothing
end

# Add the numbers of `entries` to `uses`.
function rc_add_uses!(recorder::RcRecorder, uses::Vector{Int}, entries::Vector{RcUseEntry})
    for entry in entries
        id = get!(recorder.ids, entry) do
            push!(recorder.entries, entry)
            length(recorder.entries)
        end
        push!(uses, id)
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

# The valid code of the method instance that the image holds: a code instance
# of the runtime, with machine code or with what inference found only; or
# `nothing`. Julia marks such code invalid in each process from the image after
# a change of what it calls or reads with no dispatch.
function rc_image_code(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return nothing
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world == typemax(UInt) && rc_image_place(ci) != 0 && return ci
        isdefined(ci, :next) || return nothing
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

# Whether a method of the compiler that code outside it calls takes part in
# inference: the call gives it an interpreter, or it makes one, or it starts the
# inference of an instance. `Compiler.return_type` asks a question
# (`rc_inference_question`).
function rc_is_inference(mi::Core.MethodInstance)
    name = (mi.def::Method).name
    name === :return_type && return false
    startswith(String(name), "typeinf") && return true
    for parameter in Base.unwrap_unionall(mi.specTypes).parameters
        named = rc_named_type(parameter)
        type = named === nothing ? parameter : named
        type isa Type && type !== Union{} && type <: Base.Compiler.AbstractInterpreter && return true
    end
    return false
end

# Whether the code of the method instance, or code that it calls with no
# dispatch, calls the compiler in another way than with a question. A call with
# dispatch has an entry of its own. The answer of each instance of the walk stays in
# `recorder`.
function rc_runs_inference(recorder::RcRecorder, start::Core.MethodInstance)
    known = get(recorder.inferring, start, nothing)
    known === nothing || return known
    seen = Base.IdSet{Any}()
    push!(seen, start)
    queue = Any[start]
    answer = false
    while !isempty(queue) && !answer
        mi = pop!(queue)::Core.MethodInstance
        code = rc_image_code(mi)
        code === nothing && (code = rc_code_inferred_here(mi))
        code === nothing && continue
        for (_, item) in Base.Compiler.ForwardToBackedgeIterator(code.edges)
            item isa Core.MethodInstance && item.def isa Method || continue
            if rc_is_of_compiler(item.def.module)
                rc_is_inference(item) || continue
                answer = true
                break
            end
            item in seen && continue
            push!(seen, item)
            known = get(recorder.inferring, item, nothing)
            known === nothing ? push!(queue, item) : known && (answer = true; break)
        end
    end
    recorder.inferring[start] = answer
    answer || foreach(mi -> recorder.inferring[mi] = false, seen)
    return answer
end

# Whether code outside the compiler read a name that gives it the inference: the
# module of the compiler, an interpreter, or a function that starts the inference
# of an instance.
function rc_names_inference(binding::Core.Binding, world::UInt)
    rc_is_of_compiler(binding.globalref.mod) && return false
    partition = Base.lookup_binding_partition(world, binding)
    Base.is_defined_const_binding(Base.binding_kind(partition)) && isdefined(partition, :restriction) || return false
    value = Base.partition_restriction(partition)
    value isa Module && return value === Base.Compiler
    value isa Type && return value !== Union{} && value <: Base.Compiler.AbstractInterpreter
    return value isa Function && startswith(String(nameof(value)), "typeinf") && rc_is_of_compiler(parentmodule(value))
end

# The tuple type of the question that a method instance of
# `Compiler._return_type` answers: the function of a call and the types of its
# arguments. `nothing` when the instance does not tell it.
function rc_inference_question(used::Core.MethodInstance)
    parameters = Base.unwrap_unionall(used.specTypes).parameters
    length(parameters) == 3 || return nothing
    question = rc_named_type(parameters[3])
    return question isa DataType && question.name === Tuple.name ? question : nothing
end

# Add to `entries` those of a question: the query of the methods of the call, and
# for each method that can take it, the method and the code that inference kept.
# Answer whether these entries bound the answer.
function rc_question_entries!(entries::Vector{RcUseEntry}, @nospecialize(question), world::UInt, recorder::RcRecorder)
    matches = Base._methods_by_ftype(question, -1, world)
    matches isa Vector || return false
    rc_query_entry!(entries, question, world, recorder.started) === nothing || return false
    for match in matches
        rc_instance_entries!(entries, Base.specialize_method(match::Core.MethodMatch), world, recorder) || return false
    end
    return true
end

# Add to `entries` the entry of the method instance and, when that entry does
# not tell that its code ended, those of the edges of its code. Answer false
# when the instance has no code, or when an edge has no entry.
function rc_instance_entries!(entries::Vector{RcUseEntry}, mi::Core.MethodInstance, world::UInt, recorder::RcRecorder)
    place, own = rc_image_place(mi.def::Method), rc_image_place(mi)
    place == 0 || push!(entries, own != 0 ? ('I', own, RC_NO_NAME) : ('M', place, RC_NO_NAME))
    code = rc_image_code(mi)
    own != 0 && code !== nothing && return true
    code === nothing && (code = rc_code_inferred_here(mi))
    code === nothing && return false
    walked = rc_code_entries(recorder, code, world)
    walked isa Symbol && return false
    append!(entries, walked)
    return true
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

# The type `T` of the type `self` of a type: `Type{T}`, which has a kind of its
# own on a newer Julia (`APART_TYPE_EQ`), or `TypeEgal{T}` from dispatch.
# `nothing` for another type.
function rc_named_type(@nospecialize(self))
    called = Base.unwrap_unionall(self)
    return rc_is_type_egal(called) || called isa APART_TYPE_EQ ? getfield(called, :T) :
           called isa DataType && called.name === Type.body.name && !isempty(called.parameters) ? called.parameters[1] : nothing
end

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

# The place of the type of the data type `type` with no parameter, or 0.
function rc_wrapper_place(@nospecialize(type))
    body = Base.unwrap_unionall(type)
    return body isa DataType ? rc_image_place(body.name.wrapper) : 0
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
    of = rc_named_type(self)
    if of isa Type && !Base.has_free_typevars(of)
        place = rc_image_place(of)
        if place != 0
            push!(entries, (keywords ? 'L' : 'C', place, RC_NO_NAME))
            return nothing
        end
        rc_is_made_since(Type{of}, world, started) && return nothing
        keywords && return :noplace
    end
    # A type with parameters that the query does not tell, or that the image
    # does not hold: the entry is that of the type with no parameter.
    if of isa Type && !keywords
        place = rc_wrapper_place(of)
        place == 0 && return :noplace
        push!(entries, ('P', place, RC_NO_NAME))
        return nothing
    end
    # A type with a variable of the signature in its parameters stands for the
    # type with no parameter, and a variable alone stands for each function.
    self isa Type && Base.has_free_typevars(self) && Base.unwrap_unionall(self) isa DataType &&
        (self = Base.unwrap_unionall(self).name.wrapper)
    (self isa Type && !rc_is_type_egal(self) && !Base.has_free_typevars(self)) || (self = Any)
    place = rc_image_place(self)
    if place != 0
        push!(entries, (keywords ? 'K' : 'F', place, RC_NO_NAME))
        return nothing
    end
    rc_is_made_since(self, world, started) && return nothing
    place = rc_wrapper_place(self)
    place == 0 && return :noplace
    push!(entries, (keywords ? 'K' : 'F', place, RC_NO_NAME))
    return nothing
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
# call with no one method. A callee that the image holds with valid code ends the
# walk: its own entry is touched when Julia marks that code invalid. The image
# can hold the code and not the method instance: the code of a file of changes
# for an instance that the holder made. Such an instance has no entry of its
# own, so the walk goes through its code too.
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
                    inner = rc_image_code(item)
                    if own == 0 || inner === nothing
                        inner === nothing && (inner = rc_code_inferred_here(item))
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
# `recorder.started`). Answer why the object opens the form, or `nothing`. The
# caller handles a method of the compiler (`rc_take_uses!`).
function rc_use_entries!(entries::Vector{RcUseEntry}, @nospecialize(used), world::UInt, recorder::RcRecorder)
    started = recorder.started
    if used isa Core.MethodInstance
        method = used.def
        method isa Method || return :thunk
        self = rc_function_type(method.sig)
        # A builtin has no method that an edit can change.
        self isa Type && !Base.has_free_typevars(self) && self <: Core.Builtin && return nothing
        rc_reads_docs(method) && return :docs
        rc_runs_inference(recorder, used) && push!(entries, RC_SHARED_ENTRY)
        # Code that this process compiled lists what it calls with no
        # dispatch, and no other process has that list: the record holds an
        # entry for each edge of it. Code of the image for an instance of the
        # image has the same list, and Julia keeps it valid or not. When an
        # edge has no entry, the queries of the inference of the code stand for
        # it, which the record holds for code that is newer than its start.
        own = rc_image_place(used)
        code = rc_image_code(used)
        made = own != 0 && code !== nothing ? nothing : code !== nothing ? code : rc_code_made_here(used, recorder.interpreter)
        if made !== nothing
            walked = rc_code_entries(recorder, made, world)
            if walked isa Symbol
                (made === code || made in recorder.before) && return :compiled
                push!(entries, RC_SHARED_ENTRY)
            else
                append!(entries, walked)
            end
        end
        place = rc_image_place(method)
        # A method that the evaluation itself made is a part of the form: the
        # function of a `->`, of a `do` block or of a comprehension of its
        # text.
        place == 0 && return method.primary_world > started ? nothing : :noplace
        push!(entries, own != 0 ? ('I', own, RC_NO_NAME) : ('M', place, RC_NO_NAME))
        return nothing
    elseif used isa Core.Binding
        rc_names_inference(used, world) && push!(entries, RC_SHARED_ENTRY)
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

# A shown name: the path of a module, a name, and how the module shows the
# name, `:export` or `:public`.
const RcShown = Tuple{Vector{Symbol}, Symbol, Symbol}

# The text of a shown name in a report, and the shown name of such a text: `e`
# or `p`, the path with a `.` between its names (`-` for the module `Main`),
# and the name, which is the rest of the line.
rc_shown_text(shown::RcShown) =
    string(shown[3] === :public ? "p " : "e ", isempty(shown[1]) ? "-" : join(shown[1], '.'), " ", shown[2])
function rc_read_shown(text::AbstractString)
    parts = split(text, ' '; limit = 3)
    return (parts[2] == "-" ? Symbol[] : Symbol[Symbol(name) for name in split(parts[2], '.')], Symbol(parts[3]),
            parts[1] == "p" ? :public : :export)::RcShown
end

# The records of the forms of an image.
#   entries  - each entry, by its number
#   forms    - the numbers of the entries of each form that is not open, by
#              its key
#   open     - why each open form is open, by its key
#   shown    - the names that the statements of the image show
#              (`rc_shown_record!`), or `nothing` when the replay of the shown
#              names did not settle them
struct RcRecord
    entries::Vector{RcUseEntry}
    forms::Dict{UInt, Vector{Int32}}
    open::Dict{UInt, Symbol}
    shown::Union{Nothing, Vector{RcShown}}
end

# The record that the lines `lines` hold: the lines of `rc_record_report!` and
# of `rc_shown_record!` with no `use ` at the start.
function rc_read_record(lines)
    entries = RcUseEntry[]
    forms = Dict{UInt, Vector{Int32}}()
    open = Dict{UInt, Symbol}()
    shown = RcShown[]
    settled = false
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
        elseif startswith(line, "shown ")
            push!(shown, rc_read_shown(SubString(line, 7)))
        elseif startswith(line, "replay done ")
            settled = true
        end
    end
    return RcRecord(entries, forms, open, settled ? shown : nothing)
end

# The records of `record` and those of `more`, which a process with the same
# program made: the entries of `record` keep their numbers, and the arrays of
# `record` grow. The shown names are those of `more`.
function rc_join_records(record::RcRecord, more::RcRecord)
    ids = Dict{RcUseEntry, Int32}(entry => Int32(id) for (id, entry) in enumerate(record.entries))
    numbers = Int32[]
    for entry in more.entries
        push!(numbers, get!(ids, entry) do
            push!(record.entries, entry)
            Int32(length(record.entries))
        end)
    end
    for (key, uses) in more.forms
        record.forms[key] = sort!(Int32[numbers[id] for id in uses])
        delete!(record.open, key)
    end
    merge!(record.open, more.open)
    return RcRecord(record.entries, record.forms, record.open, more.shown)
end
rc_join_records(::Nothing, more::RcRecord) = more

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
#   names      - the print of the names of the module of an `E` entry before
#                the changes (`rc_names_print`)
#   touched    - the entries that a change touched
#   shared     - the number of the `U` entry, or 0 for none
#   forms      - the entries of each candidate with a record, by its index
#   world      - the world of before the changes
#   holds      - whether the rule holds: each evaluated change only declares
#                (`rc_declares`)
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

# The entries of each candidate that has a record, by its index. `form_keys`
# holds the key of each form (`rc_form_keys`).
function rc_recorded_forms(candidates::Vector{RcCandidate}, form_keys::Dict{Int, UInt})
    forms = Dict{Int, Vector{Int32}}()
    record = RC_RECORD[]
    record isa RcRecord || return forms
    for candidate in candidates
        key = get(form_keys, candidate.index, nothing)
        key === nothing && continue
        uses = get(record.forms, key, nothing)
        uses === nothing || (forms[candidate.index] = uses)
    end
    return forms
end

# The sparing of a trial with the record of the image, in the program of
# before the changes; `nothing` when no candidate has a record.
function rc_trial_sparing(forms::Dict{Int, Vector{Int32}})
    record = RC_RECORD[]
    return record isa RcRecord && !isempty(forms) ? rc_sparing(record, forms) : nothing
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
        elseif letter == 'P'
            types[id] = Tuple{Type{<:(object::Type)}, Vararg{Any}}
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
rc_is_query(sparing::RcSparing, id::Int) = sparing.record.entries[id][1] in RC_QUERY_LETTERS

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
# partition, a module with another count of names. A query reads methods and no
# code, so the end of code touches the shared entry of the inference and not the
# entry of the query.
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
        elseif letter in RC_QUERY_LETTERS && sparing.shared != 0 && !sparing.touched[sparing.shared]
            rc_function_code_ended(sparing.types[id], world) && rc_touch_shared!(sparing)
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

# ── what the evaluation of a change touches ─────────────────────────────────
#
# An expression at the top level declares, or it runs code. It declares when it
# is a method, a macro, a type, a constant, a global, a module, a docstring, an
# `export`, a `using` or an `import` line, or the `include` of a file, and when
# it is a macro call that expands to such expressions only. A declaration
# touches what it declares, and what its evaluation changed in place. After
# the evaluation of an expression that runs code (a loop, a call) the rule
# ends: the trial evaluates each candidate, as with no record.

# The kinds of the items that declare by their text. An item of the kind
# `:method` or `:macro` in a macro call (`@inline f(x) = x`) is one of them too.
const RC_DECLARING_KINDS = (:method, :macro, :type, :const, :global, :module, :using, :export, :include)

# The kinds that change the meaning of names other than the one of the item.
const RC_NAME_KINDS = (:export, :using)

# Whether the form of an expansion declares.
function rc_is_declaration(@nospecialize(form))
    form isa Expr || return true
    form.head in (:block, :toplevel, :escape) && return all(rc_is_declaration, form.args)
    form.head === Symbol("hygienic-scope") && return rc_is_declaration(form.args[1])
    # The mark of a docstring for a macro, and the call that stores one.
    form.head === :meta && return true
    form.head === :call && return form.args[1] === Base.Docs.doc!
    # A condition that the macro decided.
    form.head === :if && form.args[1] isa Bool &&
        return form.args[1] ? rc_is_declaration(form.args[2]) : length(form.args) < 3 || rc_is_declaration(form.args[3])
    return SourceDiff.entry_kind(form) in RC_DECLARING_KINDS
end

# Whether the evaluation of the item in the module `mod` only declares. For a
# macro call, the answer comes from its expansion.
function rc_declares(item::RcItem, mod::Union{Module, Nothing})
    item.kind in RC_DECLARING_KINDS || item.kind === :other || return false
    item.kind in (:method, :macro) && return true
    e = SourceDiff.without_docstrings(item.entry.expr)
    # A docstring for a name that another expression defines leaves the name.
    e isa Expr || return true
    e.head === :macrocall || return item.kind !== :other
    mod === nothing && return false
    expansion = try
        rc_with_fresh_log_ids(() -> Base.invokelatest(macroexpand, mod, e))
    catch
        return false
    end
    return rc_is_declaration(expansion)
end

# Whether a name of the module has another meaning, or a first one, since the
# world `world`. The names that Julia generates do not count: the type of a
# closure is new at each evaluation, and only the code of that evaluation names
# it.
function rc_has_new_meaning(mod::Module, world::UInt)
    for name in Base.unsorted_names(mod; all = true)
        startswith(String(name), '#') && continue
        binding = ccall(:jl_get_module_binding_or_nothing, Any, (Any, Any), mod, name)
        binding isa Core.Binding && isdefined(binding, :partitions) && binding.partitions.min_world > world && return true
    end
    return false
end

# The removals of the trial left the program: touch what their methods took
# and each name that left. What an expression that runs code did stays in the
# program, so its removal touches nothing, and the rule ends.
rc_spare_removals!(::Nothing, evaluation::RcEvaluation) = nothing
function rc_spare_removals!(sparing::RcSparing, evaluation::RcEvaluation)
    isempty(evaluation.names) || rc_touch_shared!(sparing)
    for removal in evaluation.removals
        for item in removal.old_items
            e = SourceDiff.without_docstrings(item.entry.expr)
            item.kind in RC_DECLARING_KINDS || item.kind === :other && (!(e isa Expr) || e.head === :macrocall) ||
                return rc_spare_end!(sparing, string("the edit removes ", removal.where, ", which runs code"))
        end
        rc_touch_methods!(sparing, removal.old_methods)
    end
    rc_touch_methods!(sparing, evaluation.unwritten)
    rc_touch_changed!(sparing)
    return nothing
end

# Touch each entry that read the value of a binding of `changed`, a value that
# the evaluation of a change wrote: the binding of its name, and code that reads
# the binding. `modules` are the modules of the program.
function rc_touch_values!(sparing::RcSparing, changed::Vector{Core.Binding}, modules::Vector{Module})
    for binding in changed
        bindings = rc_bindings_of(binding, modules)
        read = Base.IdSet{Core.Binding}()
        foreach(of -> push!(read, of), bindings)
        for (id, object) in enumerate(sparing.objects)
            object isa Core.Binding || continue
            (object in read || object.globalref.name === binding.globalref.name && rc_means(object, binding)) &&
                (sparing.touched[id] = true)
        end
        rc_end_readers!(bindings) ||
            return rc_spare_end!(sparing, string("the value of ", binding.globalref.name,
                                                 " changed in place, and this Julia does not tell who reads it"))
    end
    return nothing
end

# The trial evaluated `change` from the world `world` on. It defined `defined`
# in place of `replaced`, the methods of the change of before its evaluation,
# and it changed the values of the bindings `changed` of the modules `modules`:
# touch what those methods can take, what has another meaning now, and what read
# one of the values; or end the rule for a change that runs code.
rc_spare_change!(::Nothing, evaluation::RcEvaluation, change::RcChange, defined::Vector{Method}, replaced::Vector{Method},
                 changed::Vector{Core.Binding}, modules::Vector{Module}, world::UInt) = nothing
function rc_spare_change!(sparing::RcSparing, evaluation::RcEvaluation, change::RcChange, defined::Vector{Method},
                          replaced::Vector{Method}, changed::Vector{Core.Binding}, modules::Vector{Module}, world::UInt)
    sparing.holds || return nothing
    item = change.item
    mod = item === nothing ? nothing : Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, item))
    item !== nothing && rc_declares(item, mod) ||
        return rc_spare_end!(sparing, string("the trial evaluated ", change.where, ", which runs code"))
    # Type inference of the results process reads the meaning of a name with no
    # entry, so such a change touches the entry that all forms with inference
    # share.
    (item.kind in RC_NAME_KINDS || mod !== nothing && rc_has_new_meaning(mod, world)) && rc_touch_shared!(sparing)
    rc_touch_methods!(sparing, defined)
    rc_touch_methods!(sparing, replaced)
    rc_touch_values!(sparing, changed, modules)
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

# Write to `report` which results of the image the edit ended, for a process that
# applies a later edit on top of this one: a line `bounded`, and a line `ended
# <key>` for each form of `changed`, the forms that the trial evaluated as a
# change, and for each one whose record holds a touched entry. Each form of the
# record counts, also one that the program does not hold now: a later edit can
# bring its text back. With no line `bounded`, the edit ended each result: the
# trial had no record, or its rule ended.
rc_ended_report!(report::IO, ::Nothing, changed::Vector{UInt}) = nothing
function rc_ended_report!(report::IO, sparing::RcSparing, changed::Vector{UInt})
    sparing.holds || return nothing
    rc_touch_changed!(sparing)
    println(report, "bounded")
    for key in changed
        println(report, "ended ", string(key; base = 16))
    end
    for (key, uses) in sparing.record.forms
        any(id -> sparing.touched[id], uses) && println(report, "ended ", string(key; base = 16))
    end
    return nothing
end

# Forget the results and the records of the image that an edit ended, of which
# `ended` holds the keys, or `nothing` for each one. A form with no record that
# bounds its evaluation has no result after an edit.
function rc_forget_results!(ended::Union{Nothing, Set{UInt}})
    record = RC_RECORD[]
    if ended === nothing || !(record isa RcRecord) || RC_STORED[] === nothing
        RC_STORED[] = RC_RECORD[] = nothing
        return nothing
    end
    filter!(pair -> !(pair.first in ended), record.forms)
    filter!(pair -> haskey(record.forms, pair.first), RC_STORED[]::Dict{UInt, Tuple{UInt, UInt}})
    return nothing
end

# The keys of the forms with a record.
rc_recorded_keys() = (record = RC_RECORD[]; record isa RcRecord ? Set{UInt}(keys(record.forms)) : Set{UInt}())

# Take the results and the records of forms that had none, from a process with
# the program of this one.
function rc_add_results!(results::Dict{UInt, Tuple{UInt, UInt}}, record::Union{Nothing, RcRecord})
    stored = RC_STORED[]
    RC_STORED[] = stored === nothing ? results : merge!(stored, results)
    record === nothing || (RC_RECORD[] = rc_join_records(RC_RECORD[]::Union{Nothing, RcRecord}, record))
    return nothing
end

# ── the replay of the shown names ───────────────────────────────────────────
#
# A module shows a name when it exports the name or makes it public. An
# `export` or a `public` line shows a name, and so does the evaluation of a
# statement: a loop that exports each name of the modules of its package.
# Julia keeps no record of who showed a name, and the evaluation of a
# statement again hides no name. So when a name leaves an export line, each
# module that lists the names of another one still shows it.
#
# The replay of the shown names finds what the statements show. It hides shown
# names, and then it evaluates each statement in the load order: a statement
# sees the names that the statements before it showed, as in a load of the
# sources. Two modules can show each other a name (each one exports the names
# of the other), so the replay hides the names in each module before the first
# statement runs. The replay changes each module of the program: it runs in a
# copy.
#
# The record of an image holds the *statement names* (`rc_shown_record!`): the
# shown names that come back when each shown name that no export line gives is
# hidden. A shown name that does not come back there is a *kept name*: the
# expansion of a macro showed it, or code that the replay does not know. No
# replay hides a kept name, and none hides the own name of a module, which
# Julia shows for each module.
#
# The trial of an edit that takes a name out of an export line runs the replay
# two times (`RcShownTrial`):
#
#   - Before its first change (`rc_shown_start!`), with the names of the
#     export lines that leave and the statement names of the same name hidden.
#     A shown name that does not come back leaves by the edit: it is a removal
#     of the edit, in the trial and in the apply, so a file of changes carries
#     it as it carries the name of the export line. A name of an export line
#     that comes back stays: a statement shows it too.
#   - At its end (`rc_shown_end!`), with each statement name hidden. The
#     program must show the same names after it. A name that does not come
#     back is one that no statement shows now, and a new name is one that a
#     statement shows and that the program does not: the edit is refused.
#
# Between the two, a statement of the trial can show again a name that left,
# because a change of the edit made it do so. Its prints are those of before
# the edit, so the apply would not evaluate it again: the trial names it a
# statement that differs (`rc_shown_given_back!`).
#
# The replay does not know who gives a kept name. So a trial has no replay
# when a module shows a name that leaves as a kept name (`rc_kept_shower`).

# Turn the collector on for the rest of this copy of the process: a copy starts
# with the collector off (`rc_in_fork`). Each hide of a shown name allocates
# memory that is garbage at once, and a replay hides thousands of names, so a
# replay with no collection needs many times the memory of the program. A
# collection wakes each thread of the collector, and a copy has only the thread
# that made it: in a process with such threads the collector stays off (a
# build process has none, `--gcthreads=1,0`). In a process whose collector is
# on, the call changes nothing.
#
# A finalizer of the program must not run in the copy: it would do its work a
# second time there. So the task of the caller runs no finalizer from now on.
# Julia keeps that state for each task: when a statement of the replay
# switches to another task and a collection ends there, a finalizer can run.
# The finalizers go off first: the first allocation after the collector is on
# can collect.
function rc_collect_in_copy!()
    Threads.ngcthreads() == 1 || return nothing
    GC.enable_finalizers(false)
    GC.enable(true) && GC.enable_finalizers(true)
    return nothing
end

# How the module at `path` shows the name now: `:export`, `:public` or `:none`.
function rc_shows(path::Vector{Symbol}, name::Symbol)
    mod = rc_module_or_nothing(path)
    return mod === nothing ? :none : changes_shows(mod, name)
end

# The names of `names` that the program shows now, each one in its way.
function rc_still_shown(names::Vector{RcShown})
    modules = Dict{Vector{Symbol}, Union{Module, Nothing}}()
    still = RcShown[]
    for shown in names
        mod = get!(() -> rc_module_or_nothing(shown[1]), modules, shown[1])
        mod !== nothing && changes_shows(mod, shown[2]) === shown[3] && push!(still, shown)
    end
    return still
end

# Whether the shown name is the own name of its module.
rc_is_own_name(shown::RcShown) = shown[2] === (isempty(shown[1]) ? :Main : last(shown[1]))

# The path of each module that holds an item of the program.
function rc_program_paths(evaluation::RcEvaluation)
    paths = Vector{Symbol}[]
    seen = Set{Vector{Symbol}}()
    for item in evaluation.items
        path = rc_module_path(evaluation.roots, item)
        path in seen && continue
        push!(seen, path)
        push!(paths, path)
    end
    return paths
end

# Each name that a module of `paths` shows now.
function rc_shown_names(paths::Vector{Vector{Symbol}})
    names = Set{RcShown}()
    for path in paths
        mod = rc_module_or_nothing(path)
        mod === nothing && continue
        for name in Base.unsorted_names(mod)
            how = changes_shows(mod, name)
            how === :none || push!(names, (path, name, how))
        end
    end
    return names
end

# Hide each name of `hidden`, and then evaluate each statement of
# `candidates`, which are in the load order. With `changed` false, a statement
# that the edit changes is left out: the program of before the changes can not
# evaluate its text. Answer `nothing`, or a text of the first statement whose
# evaluation throws.
function rc_shown_replay!(evaluation::RcEvaluation, candidates::Vector{RcCandidate}, hidden::Vector{RcShown}, changed::Bool)
    modules = Dict{Vector{Symbol}, Union{Module, Nothing}}()
    for (path, name, _) in hidden
        mod = get!(() -> rc_module_or_nothing(path), modules, path)
        mod === nothing || Base.set_binding_visibility!(mod, name, :none)
    end
    queued = evaluation.queue.queued
    for candidate in candidates
        candidate.statement || continue
        item = candidate.item
        changed || !(objectid(item) in queued) || continue
        mod = Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, item))
        mod === nothing && continue
        value = rc_recorded_evaluation(mod, item, item.entry.expr, rc_record_and_keep_method, nothing)
        rc_take_kept!()
        value isa Some ||
            return string(rc_where(item), " ", rc_what(item), " throws: ", first(split(sprint(showerror, value), '\n')))
    end
    return nothing
end

# A text of the names that the program shows `after` a replay and did not show
# `before` it, or `nothing` when there is none.
function rc_new_shown_text(before::Set{RcShown}, after::Set{RcShown})
    new = setdiff(after, before)
    isempty(new) && return nothing
    return string(length(new), " shown names are new after the replay, the first one is ", minimum(rc_shown_text, new))
end

# A text of the shown names `left`, which did not come back after a replay.
rc_left_shown_text(left::Vector{RcShown}) =
    string(length(left), " shown names do not come back after the replay, the first one is ", minimum(rc_shown_text, left))

# A text of how the names that the program shows after each statement ran one
# more time (`again`) are not those that its image shows (`image`).
function rc_other_shown_text(image::Set{RcShown}, again::Set{RcShown})
    new, left = setdiff(again, image), setdiff(image, again)
    return string("a statement shows other names when it runs again in the loaded program: ", length(new), " new names and ",
                  length(left), " names that left, the first one is ", minimum(rc_shown_text, isempty(new) ? left : new))
end

# The statement names of the program of this process, for the record of its
# image: write to `report` a line `use shown <text>` for each one
# (`rc_shown_text`) and then a line `use replay done <statements> <given>
# <shown> <seconds>`; or a line `use replay open <why>` when the replay does
# not settle them, and the trial of an edit then has no replay. The results
# process runs it at its end, in its copy. `image` holds the names that the
# program showed before the process evaluated a statement (`rc_shown_names`).
#
# Each statement ran one more time before the call, in the loaded program. A
# statement that lists the names of a module can then see names that come
# after it in the load order, and show them. So the program must show the
# names of `image` now: else the record would hold names that the image does
# not show.
#
# The first replay hides each shown name that no export line gives: a name
# that comes back is a statement name. The second replay hides the statement
# names alone, with the kept names there, as the replay at the end of a trial
# does: the program must show the same names after it. The two replays hide
# each such name of the program, so the collector runs (`rc_collect_in_copy!`).
function rc_shown_record!(report::IO, evaluation::RcEvaluation, candidates::Vector{RcCandidate}, image::Set{RcShown})
    started = time()
    rc_collect_in_copy!()
    answer_open(why) = (println(report, "use replay open ", why); nothing)
    paths = rc_program_paths(evaluation)
    lines = rc_given_names(evaluation.items, item -> rc_module_path(evaluation.roots, item)).exported
    before = Base.invokelatest(rc_shown_names, paths)::Set{RcShown}
    before == image || return answer_open(rc_other_shown_text(image, before))
    given = RcShown[shown for shown in before if !rc_is_own_name(shown) && !((shown[1], shown[2]) in lines)]
    sort!(given; by = rc_shown_text)
    any(shown -> '\n' in String(shown[2]), given) && return answer_open("a shown name holds a line break")
    why = rc_shown_replay!(evaluation, candidates, given, true)
    why === nothing || return answer_open(why)
    names = Base.invokelatest(rc_still_shown, given)::Vector{RcShown}
    # The kept names come back by hand: no statement shows them.
    for (path, name, how) in setdiff(given, names)
        mod = rc_module_or_nothing(path)
        mod === nothing || Base.set_binding_visibility!(mod, name, how)
    end
    why = rc_shown_replay!(evaluation, candidates, names, true)
    why === nothing || return answer_open(why)
    after = Base.invokelatest(rc_shown_names, paths)::Set{RcShown}
    left = RcShown[shown for shown in names if !(shown in after)]
    isempty(left) || return answer_open(rc_left_shown_text(left))
    new = rc_new_shown_text(before, after)
    new === nothing || return answer_open(new)
    for shown in names
        println(report, "use shown ", rc_shown_text(shown))
    end
    println(report, "use replay done ", count(candidate -> candidate.statement, candidates), " ", length(given), " ",
            length(names), " ", round(time() - started; digits = 2))
    return nothing
end

# The statement names of the image of this process for the replay of a trial,
# or a text: why the trial has no replay.
function rc_trial_shown()
    record = RC_RECORD[]
    record isa RcRecord || return "the image has no record"
    return record.shown === nothing ? "the record of the image holds no statement names" : record.shown
end

# In the copy of a replay: hide the names `hidden`, evaluate each statement
# (`rc_shown_replay!`), and write to `io` a line `left <text>` for each name
# that did not come back (`rc_shown_text`), and then a line `done <seconds>`;
# or a line `fail <why>` in place of it: a statement throws, or a name comes
# back in another way. With `paths`, the module paths of the program, a name
# that the program did not show before the replay is a failure too. The
# collector runs in this copy (`rc_collect_in_copy!`).
function rc_shown_answer!(io::IO, evaluation::RcEvaluation, candidates::Vector{RcCandidate}, hidden::Vector{RcShown},
                          changed::Bool, paths::Union{Nothing, Vector{Vector{Symbol}}})
    started = time()
    rc_collect_in_copy!()
    before = paths === nothing ? nothing : Base.invokelatest(rc_shown_names, paths)::Set{RcShown}
    why = rc_shown_replay!(evaluation, candidates, hidden, changed)
    if why === nothing
        still = Set{RcShown}(Base.invokelatest(rc_still_shown, hidden)::Vector{RcShown})
        for shown in hidden
            shown in still && continue
            if Base.invokelatest(rc_shows, shown[1], shown[2]) === :none
                println(io, "left ", rc_shown_text(shown))
            else
                why = string("the statements show ", rc_shown_text(shown), " in another way")
                break
            end
        end
    end
    why === nothing && before !== nothing &&
        (why = rc_new_shown_text(before, Base.invokelatest(rc_shown_names, paths)::Set{RcShown}))
    why === nothing ? println(io, "done ", round(time() - started; digits = 2)) : println(io, "fail ", why)
    return nothing
end

"""
    rc_shown_left(evaluation, candidates, hidden, changed, paths, output) -> NamedTuple or String

One replay of the shown names of a trial, in one more copy of the copy of the
trial (`rc_shown_answer!`): the names of `hidden` that the statements do not
show again. Answer the names that `left` and the `seconds` of the replay; or a
text: why the replay has no answer. What the statements print goes to the file
`output`.
"""
function rc_shown_left(evaluation::RcEvaluation, candidates::Vector{RcCandidate}, hidden::Vector{RcShown}, changed::Bool,
                       paths::Union{Nothing, Vector{Vector{Symbol}}}, output::String)
    # With no name to hide, or with no statement, the answer needs no copy.
    isempty(hidden) && return (left = RcShown[], seconds = 0.0)
    any(candidate -> candidate.statement, candidates) || return (left = hidden, seconds = 0.0)
    handle = rc_fork_handle()
    handle < 0 && return "this process can not make a copy of itself"
    answer = rc_in_fork(io -> rc_shown_answer!(io, evaluation, candidates, hidden, changed, paths), output, handle)
    answer === nothing && return string("the copy of the replay of the shown names ended with no answer, see ", output)
    left = RcShown[]
    for line in split(answer, '\n'; keepempty = false)
        if startswith(line, "left ")
            push!(left, rc_read_shown(SubString(line, 6)))
        elseif startswith(line, "fail ")
            return String(SubString(line, 6))
        elseif startswith(line, "done ")
            return (left = left, seconds = parse(Float64, SubString(line, 6)))
        end
    end
    return string("the copy of the replay of the shown names gave no whole answer, see ", output)
end

# The file of what the copies of the replays of the next trial print
# (`rc_replay!` sets it); empty: a temporary file.
const RC_SHOWN_OUTPUT = Ref("")

# The replay of the shown names in one trial.
#   why    - why the trial has no replay, or `nothing`
#   shown  - the statement names of the image
#   out    - the shown names that the edit takes out of the program and that
#            the trial did not see again, each one by the path of its module
#            and its name
#   output - the file of what the copies of the replays print
mutable struct RcShownTrial
    why::Union{Nothing, String}
    shown::Vector{RcShown}
    out::Vector{Tuple{Vector{Symbol}, Symbol}}
    output::String
end

# The removal of a shown name that leaves by the replay of the shown names.
rc_shown_removal(shown::RcShown) =
    RcNameRemoval("C3", :exported, shown[1], shown[2], nothing, "the replay of the shown names")

"""
    rc_shown_start!(report, evaluation, candidates) -> RcShownTrial or nothing

The first replay of the shown names of a trial, before the removals of the edit
leave the program. Answer `nothing` for an edit that takes no name out of an
export line.

The replay hides the names of the export lines that leave and the statement
names of the same name. It settles the removals of the edit
(`evaluation.names`): a name of an export line that comes back is no removal,
and a statement name that does not come back is one. The report gets a line
`keeps <text>` and `takes <text>` for each (`rc_shown_text`), from which the
apply settles its removals in the same way, and a line `replayed <lines>
<statement names> <kept> <taken> <seconds>`. A trial with no replay keeps its
removals as they are, and `why` of the answer says why.
"""
# The first module of the program that shows a name of `leaving` now, with no
# export line of the sources and no entry of `known` (a module path and a name)
# for it: a text of the module and the name, or `nothing`. Such a name is a
# kept name.
function rc_kept_shower(evaluation::RcEvaluation, leaving::Vector{Symbol}, known::Set{Tuple{Vector{Symbol}, Symbol}})
    lines = rc_given_names(evaluation.items, item -> rc_module_path(evaluation.roots, item)).exported
    for path in rc_program_paths(evaluation)
        mod = rc_module_or_nothing(path)
        mod === nothing && continue
        for name in leaving
            (path, name) in known || (path, name) in lines || changes_shows(mod, name) === :none ||
                return string("the module ", isempty(path) ? "Main" : join(path, '.'), " shows the name ", name,
                              ", and no export line and no statement of the image gives it")
        end
    end
    return nothing
end

function rc_shown_start!(report::IO, evaluation::RcEvaluation, candidates::Vector{RcCandidate})
    any(removal -> removal.how === :exported, evaluation.names) || return nothing
    trial = RcShownTrial(nothing, RcShown[], Tuple{Vector{Symbol}, Symbol}[],
                         isempty(RC_SHOWN_OUTPUT[]) ? tempname() : RC_SHOWN_OUTPUT[])
    names = rc_trial_shown()
    if names isa String
        trial.why = names
        return trial
    end
    trial.shown = names
    lines = RcShown[]
    for removal in evaluation.names
        removal.how === :exported || continue
        how = Base.invokelatest(rc_shows, removal.path, removal.name)
        how === :none || push!(lines, (removal.path, removal.name, how))
    end
    leaving = Set{Symbol}(shown[2] for shown in lines)
    same_name = RcShown[shown for shown in names if shown[2] in leaving]
    hidden = Base.invokelatest(rc_still_shown, same_name)::Vector{RcShown}
    # A kept name with the name of a name that leaves: the replay does not
    # know who gives it, so it can not tell whether the name leaves there too.
    known = Set{Tuple{Vector{Symbol}, Symbol}}((shown[1], shown[2]) for shown in vcat(lines, hidden))
    kept_shower = Base.invokelatest(rc_kept_shower, evaluation, sort!(collect(leaving)), known)
    if kept_shower !== nothing
        trial.why = kept_shower
        return trial
    end
    answer = rc_shown_left(evaluation, candidates, vcat(lines, hidden), false, nothing, trial.output)
    if answer isa String
        trial.why = answer
        return trial
    end
    left = Set{RcShown}(answer.left)
    kept = RcShown[shown for shown in lines if !(shown in left)]
    taken = RcShown[shown for shown in hidden if shown in left]
    rc_settle_removals!(evaluation.names, kept, taken)
    foreach(shown -> println(report, "keeps ", rc_shown_text(shown)), kept)
    foreach(shown -> println(report, "takes ", rc_shown_text(shown)), taken)
    println(report, "replayed ", length(lines), " ", length(hidden), " ", length(kept), " ", length(taken), " ", answer.seconds)
    trial.out = Tuple{Vector{Symbol}, Symbol}[(removal.path, removal.name) for removal in evaluation.names
                                              if removal.how === :exported]
    return trial
end

# Settle the removals `names` of an edit by the first replay of the shown
# names of its trial: the names `kept` of export lines are no removals, and
# the shown names `taken` are.
function rc_settle_removals!(names::Vector{RcNameRemoval}, kept::Vector{RcShown}, taken::Vector{RcShown})
    is_kept(removal::RcNameRemoval) = removal.how === :exported &&
                                      any(shown -> shown[1] == removal.path && shown[2] === removal.name, kept)
    filter!(!is_kept, names)
    for shown in taken
        any(removal -> removal.how === :exported && removal.path == shown[1] && removal.name === shown[2], names) ||
            push!(names, rc_shown_removal(shown))
    end
    return names
end

# Why the trial has no replay of the shown names for an edit that needs it, or
# `nothing`.
rc_shown_missing(::Nothing) = nothing
rc_shown_missing(trial::RcShownTrial) = trial.why

# Whether the last evaluation of the trial showed again a name that the edit
# took out of the program. Such a name counts one time: the trial does not
# look for it again.
rc_shown_given_back!(::Nothing) = false
function rc_shown_given_back!(trial::RcShownTrial)
    isempty(trial.out) && return false
    count = length(trial.out)
    filter!(shown -> Base.invokelatest(rc_shows, shown[1], shown[2]) === :none, trial.out)
    return length(trial.out) < count
end

# The second replay of the shown names of a trial, at its end: each statement
# name of the image that the program shows now is hidden, and the program must
# show the same names after the replay. Answer `nothing` and write a line
# `settled <hidden> <seconds>` to the report; or answer a text: why the shown
# names are not settled.
rc_shown_end!(report::IO, ::Nothing, evaluation::RcEvaluation, candidates::Vector{RcCandidate}) = nothing
function rc_shown_end!(report::IO, trial::RcShownTrial, evaluation::RcEvaluation, candidates::Vector{RcCandidate})
    trial.why === nothing || return nothing
    hidden = Base.invokelatest(rc_still_shown, trial.shown)::Vector{RcShown}
    answer = rc_shown_left(evaluation, candidates, hidden, true, rc_program_paths(evaluation), string(trial.output, ".end"))
    answer isa String && return answer
    isempty(answer.left) || return rc_left_shown_text(answer.left)
    println(report, "settled ", length(hidden), " ", answer.seconds)
    return nothing
end
