# The file of changes: the binary keeps the image of its first build, and it
# loads a small package file with the changed code when it starts. An edit then
# writes some hundred kilobytes, and not one image for all.
#
# The image of the first build is the image of a loaded process (`image.jl`): it
# holds the program, this package, and the sources that the program was loaded
# from are in a folder beside it (`changes_base!`). For an edit, a new process
# starts from that image (`changes_build`). It applies the sources of now as a
# server does, compiles again the code that the apply made invalid, and writes
# the changes of its session as a package file of one module, `Changes`, in the
# format of stock Julia:
#
#   - the new methods of the modules of the program (`jl_set_session_methods`);
#   - the new code instances of the program, with their machine code (the list
#     of new code of a package build);
#   - as data of the module: the methods of the image that the apply deleted,
#     the modules that a module of the program uses and that the image does
#     not list for it, the names of the modules of the program with a new
#     meaning and their values, the names that the apply removed, the names
#     that the code of the file reads through a used module, and the new
#     places of the methods that an edit moved.
#
# The program loads the file of its image when it starts (`__init__` of this
# package): the stock loader restores it and makes its methods active,
# `changes_install!` does again what the data lists, and the stock check
# accepts its code.
#
# The folder `<image>.changes` holds the files of changes of the images at the
# path `<image>`, each under the identity of its image:
#
#   <identity>.<n>/   the file of changes of the build `n` for that image
#   <identity>        a link to the folder of the file of now
#
# A program looks for the link of the identity that its image holds. So it
# takes no file of another image, and a program whose image got a newer image
# at its path still finds its own file. A build makes the folder of a new file
# first, and then puts the link in place with one rename: a program that
# starts finds the file of before or the new one, and no state between the
# two. The folder of the file before the new one stays, for a program that
# reads it at that time.

const CHANGES_SUFFIX = ".changes"
const CHANGES_HEADER = "Changes.ji"
const CHANGES_OBJECTS = "Changes.o.a"
const CHANGES_LIBRARY = "Changes.so"
const CHANGES_ID = "Changes.id"
# The file of the results of the image, in its base folder (`changes_results`).
const CHANGES_RESULTS = "results.txt"
# The file of the record of the image, in its base folder: what the evaluation
# of each form used (`rc_record_report!`).
const CHANGES_RECORD = "record.txt"
# The file of the forms of kind other of the program of the image, in its base
# folder (`rc_other_forms`): an edit of each one is evaluated as a statement.
const CHANGES_OTHER_FORMS = "other-forms.txt"

# The identity of the first image that this process holds: a token that
# `changes_base!` makes, and that the image saves. A file of changes names the
# image that it belongs to, and the program loads only a file of its image: the
# module ids of two images can be equal, and a file of another image names
# objects by their place in an image that is not there.
const CHANGES_IMAGE = Ref{String}("")

# The ids of the change catalog of an apply that a file of changes carries:
# methods (A), types (B), constants (C1), `export`, `using` and `import` (C3),
# an include (C4: the apply evaluates no include, the items of the file are
# changes of their own), macros (D1), moved lines (H1), the docstring of a
# module (H2) and a file with a new name (H3). Each other change needs the write
# of the whole image.
changes_carries(id::AbstractString) = startswith(id, "A") || startswith(id, "B") || id in ("C1", "C3", "C4", "D1", "H1", "H2", "H3")

# What a look at the modules of the program gives, for a compare with a later
# look: the modules that each module uses (the modules of its `using` lines
# with no names, and those that Julia gives each module), each name that a
# module shows with how it shows it, `:export` or `:public`, and the methods of
# the modules that dispatch does not find. An image holds such a method when
# the process that wrote it deleted or replaced the method. The look also holds
# the counter of the generated names of each module (`pages_module_counter`),
# the flags of its used modules (`pages_using_flags`), the methods of each
# other module that dispatch does not find (`outside`), and the methods whose
# entry in the method table is closed (`closed`).
struct ChangesLook
    used::IdDict{Module, Vector{Any}}
    shown::IdDict{Module, Dict{Symbol, Symbol}}
    gone::Base.IdSet{Method}
    counters::IdDict{Module, UInt32}
    flags::IdDict{Module, Vector{UInt}}
    outside::Base.IdSet{Method}
    closed::Base.IdSet{Method}
end

# The session of a process that writes a file of changes: its module, the moves
# of methods of an image, the removals of names, the docstrings that left and
# those with a new place, and the names of the `using` and `import` lines that
# its apply did, which a look at the program does not find, and the look at the modules of the program at the start of the session
# (`changes_look`), or `nothing` for a session that did not look. `set` holds
# the globals that the apply set (`list_set_globals`), for the load in a
# holder (`install_with_keep!`). `redefined` holds the methods that the apply
# defined again with the same code and kept (`rc_method_filter`): their callers
# ended. A meaning of a name is of the session when its
# first world is `first_world` or later: a holder loaded other files of changes
# before, and the meanings that they gave are in no image.
mutable struct ChangesSession
    mod::Module
    moves::Vector{Any}
    removals::Vector{Any}
    doc_removals::Vector{Any}
    doc_moves::Vector{Any}
    imports::Vector{Any}
    look::Union{ChangesLook, Nothing}
    set::Vector{Any}
    recursions::Vector{Any}
    redefined::Vector{Method}
    first_world::UInt
end
const CHANGES_SESSION = Ref{Union{ChangesSession, Nothing}}(nothing)

# The list of new code that the writer of the package file reads. The runtime
# does not keep it alive.
const CHANGES_NEW_CODE = Any[]

# The strings of the options that this process set: `jl_options` holds only
# their pointers.
const CHANGES_OPTION_STRINGS = String[]

changes_in_image(@nospecialize(x)) = ccall(:jl_object_in_image, UInt8, (Any,), x) != 0

"The folder of the files of changes of the images at the path `image`: the image of this process when none is given."
changes_folder(image::String = unsafe_string(Base.JLOptions().image_file)) = image * CHANGES_SUFFIX

# The name of the link of the image with the identity `identity`. An image of
# no build has no identity.
changes_link_name(identity::String) = isempty(identity) ? "no-identity" : identity

"""
    changes_current(image::String, identity::String) -> String, or nothing

The folder of the file of changes of now for the image at the path `image`
with the identity `identity`, or `nothing` when that image has none.
"""
function changes_current(image::String, identity::String)
    link = joinpath(changes_folder(image), changes_link_name(identity))
    target = changes_read_link(link)
    while target !== nothing
        folder = joinpath(dirname(link), target)
        isdir(folder) && return folder
        # The folder is not there. Builds removed it after the read of the
        # link when the link names another folder now.
        newer = changes_read_link(link)
        newer == target && return nothing
        target = newer
    end
    return nothing
end

# The name that the link `link` holds, or `nothing` when no such link exists.
function changes_read_link(link::String)
    return try
        readlink(link)
    catch
        nothing
    end
end

"""
    changes_drop!(image::String, identity::String)

The image at the path `image` with the identity `identity` has no file of
changes from now: a program that starts takes the image alone. The folder of
the file stays for a program that reads it at that time; the next
`changes_put` removes it.
"""
function changes_drop!(image::String, identity::String)
    rm(joinpath(changes_folder(image), changes_link_name(identity)); force = true)
    return nothing
end

# Set one option of the running Julia: a number, a path, or no path.
function changes_set_option!(name::Symbol, value)
    index = findfirst(==(name), fieldnames(Base.JLOptions))::Int
    T = fieldtype(Base.JLOptions, index)
    place = Ptr{T}(cglobal(:jl_options, Base.JLOptions)) + fieldoffset(Base.JLOptions, index)
    if value isa String
        push!(CHANGES_OPTION_STRINGS, value)
        unsafe_store!(place, T(pointer(value)))
    else
        unsafe_store!(place, T(value))
    end
    return nothing
end

"""
    changes_begin!(out::String) -> ChangesSession

Start the session of a file of changes in this process, before its first edit.
The module of the changes is made while the options of a package build are set,
so it is the module of the build: each new root of a method gets its key, and
the package file saves it.
"""
function changes_begin!(out::String)
    CHANGES_SESSION[] === nothing || return CHANGES_SESSION[]::ChangesSession
    changes_set_option!(:incremental, 1)
    changes_set_option!(:outputji, joinpath(out, CHANGES_HEADER))
    mod = try
        Core.eval(Base.__toplevel__, :(module Changes
            const METHODS = Any[]
            const DELETED = Any[]
            const USINGS = Any[]
            const NAMES = Any[]
            const REMOVALS = Any[]
            const SHOWN = Any[]
            const SETTLED = Any[]
            const MOVES = Any[]
            const DOCS = Any[]
            const DOC_REMOVALS = Any[]
            const DOC_MOVES = Any[]
            const COUNTERS = Any[]
            const SET = Any[]
            const RECURSIONS = Any[]
        end))
    finally
        changes_set_option!(:outputji, C_NULL)
        changes_set_option!(:incremental, 0)
    end
    session = ChangesSession(mod, Any[], Any[], Any[], Any[], Any[], nothing, Any[], Any[], Method[], UInt(0))
    CHANGES_SESSION[] = session
    return session
end

# The apply moved a method (`rc_move_place!`), gave a kept method its places (`rc_take_places!`), kept a
# method that it defined again or removed a name (`rc_remove_name!`): the session keeps it.
function changes_record_move!(method::Method, field::Symbol, place)
    session = CHANGES_SESSION[]
    session === nothing || !changes_in_image(method) || push!(session.moves, (method, field, place))
    return nothing
end
function changes_record_redefined!(method::Method)
    session = CHANGES_SESSION[]
    session === nothing || push!(session.redefined, method)
    return nothing
end
function changes_record_removal!(mod::Module, name::Symbol, how::Symbol)
    session = CHANGES_SESSION[]
    session === nothing || push!(session.removals, (mod, name, how))
    return nothing
end
# The apply evaluated the `using` or `import` expression `e` in the module
# `mod`: the session keeps each name that the expression binds there. No list
# of the names of a module holds a name of a `using` line with names, unless
# it also holds each name that each used module exports.
function changes_record_imports!(mod::Module, e)
    session = CHANGES_SESSION[]
    session === nothing && return nothing
    e isa Expr && e.head in (:using, :import) || return nothing
    for name in rc_using_parts(e).imported
        push!(session.imports, (mod, name))
    end
    return nothing
end
# The apply took a docstring out of the store of a module (`rc_remove_doc!`).
function changes_record_doc_removal!(mod::Module, binding, @nospecialize(sig))
    session = CHANGES_SESSION[]
    session === nothing || push!(session.doc_removals, (mod, binding, sig))
    return nothing
end

# The apply gave a docstring another place: its line and its file (`rc_move_doc!`).
function changes_record_doc_move!(mod::Module, binding, @nospecialize(sig), line::Int, path::String)
    session = CHANGES_SESSION[]
    session === nothing || push!(session.doc_moves, (mod, binding, sig, line, path))
    return nothing
end

# The modules of the program: the root modules `roots` and the modules inside them.
function changes_modules(roots)
    mods = Base.IdSet{Module}()
    function walk(mod::Module)
        mod in mods && return
        push!(mods, mod)
        for name in names(mod; all = true)
            isdefinedglobal(mod, name) || continue
            value = getglobal(mod, name)
            value isa Module && parentmodule(value) === mod && value !== mod && walk(value)
        end
    end
    foreach(walk, roots)
    return mods
end

# How the module `mod` shows the name `name`: `:export`, `:public` or `:none`.
changes_shows(mod::Module, name::Symbol) = Base.isexported(mod, name) ? :export : Base.ispublic(mod, name) ? :public : :none

# The names that the module `mod` shows now, each with how.
changes_shown(mod::Module) = Dict{Symbol, Symbol}(name => changes_shows(mod, name) for name in Base.unsorted_names(mod))

"The look at the modules `mods` of the program now: the answer is a `ChangesLook`."
function changes_look(mods)
    look = ChangesLook(IdDict{Module, Vector{Any}}(), IdDict{Module, Dict{Symbol, Symbol}}(), Base.IdSet{Method}(),
                       IdDict{Module, UInt32}(), IdDict{Module, Vector{UInt}}(), Base.IdSet{Method}(), changes_closed())
    for mod in mods
        look.used[mod] = ccall(:jl_module_usings, Any, (Any,), mod)::Vector{Any}
        look.shown[mod] = changes_shown(mod)
        counter = pages_module_counter(mod)
        counter === nothing || (look.counters[mod] = counter)
        flags = pages_using_flags(mod)
        flags === nothing || (look.flags[mod] = flags)
    end
    Base.visit(Core.methodtable) do m
        changes_method_state(m) === :current || push!(m.module in mods ? look.gone : look.outside, m)
    end
    return look
end

# The used modules of the modules `mods` whose flags are not those of the look
# `look`, as `(module, used module)`: a used module that gives its names on
# now (`Base.Experimental.@reexport`), or a new used module that does so. A
# file of changes carries a used module with no flag.
function changes_new_flags(mods, look::ChangesLook)
    changed = Any[]
    for mod in mods
        known = get(look.flags, mod, nothing)
        known === nothing && continue
        flags = pages_using_flags(mod)
        flags === nothing && continue
        # `jl_module_usings` gives the last used module first.
        targets = reverse!(ccall(:jl_module_usings, Any, (Any,), mod)::Vector{Any})
        for (index, flag) in enumerate(flags)
            flag == (index <= length(known) ? known[index] : UInt(0)) && continue
            push!(changed, (mod, index <= length(targets) ? targets[index] : nothing))
        end
    end
    return changed
end

# The used modules of the modules `mods` that the look `look` of the start of
# the session does not list, as `(module, used module)` in the order in which
# each module got them. A module that the look does not know is a module of
# the session, which a file does not carry. A `using` that gives its names on
# (`Base.Experimental.@reexport`) is a statement of another kind, which a file
# does not carry either.
function changes_new_usings(mods, look::ChangesLook)
    usings = Any[]
    for mod in mods
        known = get(look.used, mod, nothing)
        known === nothing && continue
        # `jl_module_usings` gives the last used module first.
        for target in Iterators.reverse(ccall(:jl_module_usings, Any, (Any,), mod)::Vector{Any})
            any(x -> x === target, known) || push!(usings, (mod, target))
        end
    end
    return usings
end

# The names of the modules `mods` that a module shows in another way than at
# the look `look` of the start of the session, as `(module, name, how)`; a
# name that its module shows no more has `:none`.
function changes_new_shown(mods, look::ChangesLook)
    shown = Any[]
    for mod in mods
        known = get(look.shown, mod, nothing)
        known === nothing && continue
        now = changes_shown(mod)
        for (name, how) in now
            get(known, name, :none) === how || push!(shown, (mod, name, how))
        end
        for name in keys(known)
            haskey(now, name) || push!(shown, (mod, name, :none))
        end
    end
    return shown
end

# The modules of `mods` whose counter of the generated names moved since the
# look `look` of the start of the session, as `(module, counter)`. The methods
# of a file of changes hold generated names up to that number, so the program
# moves its counter forward to it (`changes_install!`).
function changes_new_counters(mods, look::ChangesLook)
    counters = Any[]
    for mod in mods
        known = get(look.counters, mod, nothing)
        known === nothing && continue
        now = pages_module_counter(mod)
        now === nothing || now == known || push!(counters, (mod, now))
    end
    return counters
end

# The partition kinds of a name that a module takes through a used module, or
# that it does not find.
const CHANGES_IMPLICIT_KINDS = (Base.PARTITION_KIND_IMPLICIT_CONST, Base.PARTITION_KIND_IMPLICIT_GLOBAL,
                                Base.PARTITION_KIND_GUARD, Base.PARTITION_KIND_FAILED)

"""
    changes_settled(methods, code, mods) -> Vector{Any}

The names of the modules `mods` that the code of a file of changes reads
through a used module, as `(module, name)`: each name in the source of a method
of `methods` or of the method of a code instance of `code`, and each binding
that a code instance lists as an edge, whose meaning of now is one that Julia
computes from the used modules and that no image holds. A name of a source
that no code asked for yet gets its meaning here: the program compiles a new
method at its first call, and the stock check of a new method asks for each
name of its source.

Julia computes such a meaning when code first asks for the name, and gives it
the world of the newest `using` of its module as its first world. In the
program that loads the file, that `using` can be one that the install adds, and
the stock check then refuses the code. So the install asks for each of these
names and gives its meaning the world of the images (`changes_install!`).
"""
function changes_settled(methods::Vector{Any}, code::Vector{Any}, mods)
    found = Base.IdSet{Core.Binding}()
    world = Base.get_world_counter()
    function take!(binding::Core.Binding)
        binding.globalref.mod in mods || return nothing
        Base.lookup_binding_partition(world, binding)
        isdefined(binding, :partitions) || return nothing
        partition = binding.partitions
        partition.max_world == typemax(UInt) && !changes_in_image(partition) &&
            Base.binding_kind(partition) in CHANGES_IMPLICIT_KINDS && push!(found, binding)
        return nothing
    end
    sources = Base.IdSet{Method}()
    for m in methods
        push!(sources, m::Method)
    end
    for ci in code
        def = (ci::Core.CodeInstance).def
        def isa Core.MethodInstance && def.def isa Method && push!(sources, def.def::Method)
        edges = ci.edges
        for i in 1:length(edges)
            isassigned(edges, i) || continue
            edge = edges[i]
            edge isa Core.Binding && take!(edge)
        end
    end
    for m in sources
        source = isdefined(m, :source) ? m.source : nothing
        source = source isa String ? ccall(:jl_uncompress_ir, Ref{Core.CodeInfo}, (Any, Ptr{Cvoid}, Any), m, C_NULL, source) : source
        source isa Core.CodeInfo || continue
        for statement in source.code
            changes_global_names(gr -> take!(convert(Core.Binding, gr)), statement)
        end
    end
    return Any[(binding.globalref.mod, binding.globalref.name) for binding in found]
end

# Call `visit` with each reference to a global that the statement `x` of the
# source of a method holds as code. A quoted reference is data.
function changes_global_names(visit, @nospecialize(x))
    if x isa GlobalRef
        visit(x)
    elseif x isa Expr
        for a in x.args
            changes_global_names(visit, a)
        end
    elseif x isa Core.ReturnNode
        isdefined(x, :val) && changes_global_names(visit, x.val)
    elseif x isa Core.GotoIfNot
        changes_global_names(visit, x.cond)
    end
    return nothing
end

# The modules of the program of this process: the root modules of the tracked
# packages of the files `files` with the module paths `roots`, and the modules
# inside them.
changes_program_modules(files::Vector{String}, roots::Vector{String}) =
    changes_modules(Module[Base.root_module(pkg) for pkg in rc_tracked_packages(files, rc_root_paths(roots))])

# Whether dispatch finds the method `m` for its own signature now; and when it
# does not, whether a method with the same signature is in its place.
function changes_method_state(m::Method)
    iszero(m.dispatch_status & 0x1) || return :current
    found = Base._which(m.sig; world = Base.get_world_counter(), raise = false)
    found === nothing && return :deleted
    found.method === m && return :current
    return found.method.sig == m.sig ? :replaced : :deleted
end

# The methods whose entry in the method table a deletion closed. Julia keeps the entry of a replaced
# method open, and dispatch finds that method again when the method in its place is deleted. The apply
# closes the entry of each method that an edit replaces.
function changes_closed()
    closed = Base.IdSet{Method}()
    rc_visit_entries(Core.methodtable.defs) do entry
        entry.max_world == typemax(UInt) || push!(closed, entry.func)
    end
    return closed
end

"""
    changes_stale() -> Vector{Any}

The specializations that have machine code in an image and whose code is
invalid now, or whose method an edit replaced, as method instances.
"""
function changes_stale()
    todo = Any[]
    Base.visit(Core.methodtable) do m
        state = nothing
        for mi in Base.specializations(m)
            isdefined(mi, :cache) || continue
            ci = mi.cache
            valid = had = false
            while true
                if ci.owner === nothing
                    ci.max_world == typemax(UInt) && (valid = true)
                    changes_in_image(ci) && getfield(ci, :invoke) != C_NULL && (had = true)
                end
                isdefined(ci, :next) || break
                ci = ci.next
            end
            had || continue
            if valid
                changes_in_image(m) || continue
                state === nothing && (state = changes_method_state(m))
                state === :replaced || continue
            end
            push!(todo, mi)
        end
    end
    return todo
end

"""
    changes_compile_again!(before = Any[]) -> (found, compiled)

Compile again each specialization of `changes_stale` that is not in `before`,
the answer of `changes_stale` at the start of the session, by its signature:
the method that dispatch finds now gets the code. No run of a workload is in
it. The image of a loaded process can hold code that was invalid before the
image was written; the program does not need it, and no build makes it again.
"""
function changes_compile_again!(before = Any[])
    known = Base.IdSet{Any}(before)
    todo = Any[mi.specTypes for mi in changes_stale() if !(mi in known)]
    compiled = 0
    for sig in todo
        precompile(sig) && (compiled += 1)
    end
    return (found = length(todo), compiled = compiled)
end

"""
    changes_hidden_name(name::Symbol) -> Bool

Is `name` a name that Julia gives to a variable of a macro expansion
(`#<number>#<name>`)? An expansion that assigns to a variable of its own at the
top level makes a global variable with such a name, and each expansion gets a
new number. So no source text names that variable but the expansion that made
it. The doc macro of Julia makes one for each documented definition (`#1#val`,
which holds the value of the definition).
"""
function changes_hidden_name(name::Symbol)
    s = String(name)
    n = ncodeunits(s)
    (n > 3 && codeunit(s, 1) == UInt8('#')) || return false
    i = 2
    while i < n && UInt8('0') <= codeunit(s, i) <= UInt8('9')
        i += 1
    end
    return i > 2 && i < n && codeunit(s, i) == UInt8('#')
end

# Add to `found` each name of `wanted` that the code `x` holds: in a reference
# to a global, as a quoted symbol (the write of a global names it so), or in a
# quoted expression.
function changes_names_in!(found::Set{Symbol}, wanted::Set{Symbol}, @nospecialize(x))
    if x isa GlobalRef
        x.name in wanted && push!(found, x.name)
    elseif x isa Symbol
        x in wanted && push!(found, x)
    elseif x isa QuoteNode
        changes_names_in!(found, wanted, x.value)
    elseif x isa Expr
        for a in x.args
            changes_names_in!(found, wanted, a)
        end
    end
    return nothing
end

"""
    changes_named_by(methods, wanted::Set{Symbol}) -> Set{Symbol}

The names of `wanted` that the source of a method of `methods` holds. A method
with no source that this process can read counts as a method that holds each
name.
"""
function changes_named_by(methods::Vector{Any}, wanted::Set{Symbol})
    found = Set{Symbol}()
    for m in methods
        source = isdefined(m::Method, :source) ? m.source : nothing
        code = source isa String ? ccall(:jl_uncompress_ir, Ref{Core.CodeInfo}, (Any, Ptr{Cvoid}, Any), m, C_NULL, source) : source
        code isa Core.CodeInfo || return copy(wanted)
        for statement in code.code
            changes_names_in!(found, wanted, statement)
        end
        length(found) == length(wanted) && break
    end
    return found
end

# The docstrings of the module `mod` that no image holds: the session made
# them. A docstring is in the store of the module that documents the binding.
function changes_docs!(docs::Vector{Any}, mod::Module)
    store = Base.Docs.meta(mod; autoinit = false)
    store === nothing && return docs
    for (binding, multidoc) in store
        multidoc isa Base.Docs.MultiDoc || continue
        for sig in multidoc.order
            docstring = get(multidoc.docs, sig, nothing)
            docstring === nothing || changes_in_image(docstring) || push!(docs, (mod, binding, sig, docstring))
        end
    end
    return docs
end

"""
    changes_select(mods, before = Any[], look = nothing) -> NamedTuple

What the session of this process changed in the program of its images, for the
modules `mods` of the program:

- `methods`: the current methods of the modules that no image holds;
- `deleted`: the methods of the modules in an image that the session took out of
  the program: those that dispatch does not find, that have no method with the
  same signature in their place, and that dispatch found at `look` (`look.gone`
  does not hold them), because the program of the image does not have a method
  that its writer deleted; and those that have another method in their place and
  whose entry was open at `look` and is closed now. A replaced method with an
  open entry comes back when the method in its place goes (`changes_closed`);
- `usings`: the used modules of the modules that `look` does not list, the
  answer of `changes_look` at the start of the session, as
  `(module, used module)`; none when `look` is `nothing`;
- `names`: each name of the modules whose meaning is new, as
  `(module, name, kind, value, visibility)`: the names that a list of the names
  of a module holds, and the names of the `using` and `import` lines that the
  apply of the session evaluated (`changes_record_imports!`);
- `shown`: each name that its module shows in another way than at `look`, as
  `(module, name, how)` with `:export`, `:public` or `:none`; none when `look`
  is `nothing`;
- `settled`: the names that the code of the file reads through a used module
  (`changes_settled`), as `(module, name)`;
- `code`: the valid code instances that no image holds, of a method of the
  modules, of a method for a type of the modules, or in the place of code of
  an image that is invalid now (and was valid at the start of the session:
  not in `before`, the answer of `changes_stale` then);
- `docs`: the docstrings of the modules that no image holds, as
  `(module, binding, signature, docstring)`; the docstrings of one binding are
  in the order of its store;
- `left`: the names with a new meaning of a kind that a file does not carry:
  the global variables;
- `hidden`: the global variables that the file leaves out: each has a hidden
  name (`changes_hidden_name`), and no method of `methods` names it;
- `counters`: the modules whose counter of the generated names moved since the
  look, as `(module, counter)`;
- `foreign`: the methods that a file does not carry, of a module of an image
  that is not one of the modules: a new method, and a method of an image that
  is not current since the look; none when `look` is `nothing`;
- `flags`: the used modules of the modules whose flags are not those of the
  look (`changes_new_flags`), which a file does not carry.
"""
function changes_select(mods, before = Any[], look::Union{ChangesLook, Nothing} = nothing)
    known = Base.IdSet{Any}(before)
    session = CHANGES_SESSION[]
    first_world = session === nothing ? UInt(0) : session.first_world
    methods = Any[]
    deleted = Any[]
    code = Any[]
    foreign = Any[]
    closed = look === nothing ? Base.IdSet{Method}() : setdiff!(changes_closed(), look.closed)
    Base.visit(Core.methodtable) do m
        program = m.module in mods
        if program
            state = changes_method_state(m)
            if changes_in_image(m)
                (state === :deleted ? !(look !== nothing && m in look.gone) : m in closed) && push!(deleted, m)
            elseif state === :current
                push!(methods, m)
            else
                return
            end
        elseif look !== nothing && changes_in_image(m.module)
            # A method of a module of an image that is not of the program: new,
            # or of an image and not current since the look.
            current = changes_method_state(m) === :current
            (changes_in_image(m) ? !current && !(m in look.outside) : current) && push!(foreign, m)
        end
        for mi in Base.specializations(m)
            isdefined(mi, :cache) || continue
            ci = mi.cache
            new = nothing
            invalid_of_image = false
            while true
                if ci.owner === nothing
                    if !changes_in_image(ci)
                        new === nothing && ci.max_world == typemax(UInt) && (new = ci)
                    elseif ci.max_world != typemax(UInt)
                        invalid_of_image = true
                    end
                end
                isdefined(ci, :next) || break
                ci = ci.next
            end
            new === nothing && continue
            (program || (invalid_of_image && !(mi in known)) || any(tn -> tn.module in mods, apart_typenames_of(mi.specTypes))) &&
                push!(code, new)
        end
    end
    names = Any[]
    left = Any[]
    hidden = Any[]
    for mod in mods, name in Base.unsorted_names(mod; all = true, imported = true)
        binding = convert(Core.Binding, GlobalRef(mod, name))
        isdefined(binding, :partitions) || continue
        partition = binding.partitions
        (changes_in_image(partition) || partition.max_world != typemax(UInt) || partition.min_world < first_world) && continue
        kind = Base.binding_kind(partition)
        if kind == Base.PARTITION_KIND_CONST || kind == Base.PARTITION_KIND_CONST_IMPORT ||
           kind == Base.PARTITION_KIND_EXPLICIT || kind == Base.PARTITION_KIND_IMPORTED
            visibility = Base.isexported(mod, name) ? :export : Base.ispublic(mod, name) ? :public : :none
            push!(names, (mod, name, Int(kind), partition.restriction, visibility))
        elseif kind == Base.PARTITION_KIND_GLOBAL || kind == Base.PARTITION_KIND_DECLARED
            push!(changes_hidden_name(name) ? hidden : left, (mod, name))
        end
    end
    if session !== nothing && !isempty(session.imports)
        listed = Set{Tuple{Module, Symbol}}((entry[1]::Module, entry[2]::Symbol) for entry in names)
        for (mod, name) in session.imports
            mod in mods && !((mod, name) in listed) || continue
            binding = ccall(:jl_get_module_binding_or_nothing, Any, (Any, Any), mod, name)
            binding isa Core.Binding && isdefined(binding, :partitions) || continue
            partition = binding.partitions
            (changes_in_image(partition) || partition.max_world != typemax(UInt) || partition.min_world < first_world) && continue
            kind = Base.binding_kind(partition)
            (kind == Base.PARTITION_KIND_EXPLICIT || kind == Base.PARTITION_KIND_IMPORTED ||
             kind == Base.PARTITION_KIND_CONST_IMPORT) || continue
            push!(names, (mod, name, Int(kind), partition.restriction, changes_shows(mod, name)))
            push!(listed, (mod, name))
        end
    end
    if !isempty(hidden)
        # A method of the session can still name a hidden global: a function
        # that the same expansion defines. Then the program needs the variable.
        named = changes_named_by(methods, Set{Symbol}(Symbol[name for (_, name) in hidden]))
        if !isempty(named)
            append!(left, Any[entry for entry in hidden if entry[2] in named])
            filter!(entry -> !(entry[2] in named), hidden)
        end
    end
    docs = Any[]
    for mod in mods
        changes_docs!(docs, mod)
    end
    usings = look === nothing ? Any[] : changes_new_usings(mods, look)
    shown = look === nothing ? Any[] : changes_new_shown(mods, look)
    counters = look === nothing ? Any[] : changes_new_counters(mods, look)
    flags = look === nothing ? Any[] : changes_new_flags(mods, look)
    settled = changes_settled(methods, code, mods)
    return (methods = methods, deleted = deleted, usings = usings, names = names, shown = shown, settled = settled, code = code,
            docs = docs, left = left, hidden = hidden, counters = counters, foreign = foreign, flags = flags)
end

"""
    changes_write!(out::String, selection) -> Bool

Give Julia the changes of the session and set the options of a package build:
the exit of this process with the code 0 then writes the package file of the
module of the changes into `out` (`$CHANGES_HEADER` and `$CHANGES_OBJECTS`).
Answer `false`, and set nothing, when the session changed nothing. With
`always`, a session that changed nothing writes a file too: the caller marks
calls, and the file holds their code.
"""
function changes_write!(out::String, selection; always::Bool = false)
    session = CHANGES_SESSION[]::ChangesSession
    !always && isempty(selection.methods) && isempty(selection.deleted) && isempty(selection.usings) && isempty(selection.names) &&
        isempty(selection.shown) && isempty(selection.code) && isempty(selection.docs) && isempty(session.moves) &&
        isempty(session.removals) && isempty(session.doc_removals) && isempty(session.doc_moves) && return false
    mod = session.mod
    append!(empty!(Base.invokelatest(getglobal, mod, :METHODS)::Vector{Any}), selection.methods)
    append!(empty!(Base.invokelatest(getglobal, mod, :DELETED)::Vector{Any}), selection.deleted)
    append!(empty!(Base.invokelatest(getglobal, mod, :USINGS)::Vector{Any}), selection.usings)
    append!(empty!(Base.invokelatest(getglobal, mod, :NAMES)::Vector{Any}), selection.names)
    append!(empty!(Base.invokelatest(getglobal, mod, :REMOVALS)::Vector{Any}), session.removals)
    append!(empty!(Base.invokelatest(getglobal, mod, :SHOWN)::Vector{Any}), selection.shown)
    append!(empty!(Base.invokelatest(getglobal, mod, :SETTLED)::Vector{Any}), selection.settled)
    append!(empty!(Base.invokelatest(getglobal, mod, :MOVES)::Vector{Any}), session.moves)
    append!(empty!(Base.invokelatest(getglobal, mod, :DOCS)::Vector{Any}), selection.docs)
    append!(empty!(Base.invokelatest(getglobal, mod, :DOC_REMOVALS)::Vector{Any}), session.doc_removals)
    append!(empty!(Base.invokelatest(getglobal, mod, :DOC_MOVES)::Vector{Any}), session.doc_moves)
    append!(empty!(Base.invokelatest(getglobal, mod, :COUNTERS)::Vector{Any}), selection.counters)
    append!(empty!(Base.invokelatest(getglobal, mod, :SET)::Vector{Any}), session.set)
    append!(empty!(Base.invokelatest(getglobal, mod, :RECURSIONS)::Vector{Any}), session.recursions)
    empty!(CHANGES_NEW_CODE)
    ccall(:jl_set_newly_inferred, Cvoid, (Any,), CHANGES_NEW_CODE)
    ccall(:jl_tag_newly_inferred_enable, Cvoid, ())
    for ci in selection.code
        ccall(:jl_push_newly_inferred, Cvoid, (Any,), ci)
    end
    ccall(:jl_tag_newly_inferred_disable, Cvoid, ())
    ccall(:jl_set_session_methods, Cvoid, (Any,), Base.invokelatest(getglobal, mod, :METHODS))
    write(joinpath(out, CHANGES_ID), CHANGES_IMAGE[])
    changes_set_option!(:incremental, 1)
    changes_set_option!(:outputo, joinpath(out, CHANGES_OBJECTS))
    changes_set_option!(:outputji, joinpath(out, CHANGES_HEADER))
    return true
end

"""
    changes_base!(app::String, base::String) -> (state, seconds)

Load the tracked packages of the application `app` into this process from a
copy of their sources in `base`, and write there what a later process needs to
apply the sources of its time (`base.toml`): the files, their module paths,
their copies and the prints of the project files. The image that this process
writes then (`image_save`) is the first image of a file of changes.
"""
function changes_base!(app::String, base::String)
    mkpath(base)
    tracked = chain_tracked(app)
    snapshot = joinpath(base, "snapshot")
    files, roots, copies = chain_snapshot(tracked, snapshot)
    seconds = @elapsed rc_load_tracked(files, rc_root_paths(roots), copies; stage = "load")
    projects = chain_projects(tracked)
    CHANGES_IMAGE[] = string(hash((time_ns(), ccall(:getpid, Cint, ()), base)); base = 16)
    open(joinpath(base, "base.toml"), "w") do io
        TOML.print(io, Dict{String, Any}("files" => files, "roots" => roots, "copies" => copies, "image" => CHANGES_IMAGE[],
                                         "reads" => joinpath(snapshot, "reads.txt"), "projects" => projects))
    end
    rc_warm()
    changes_warm()
    return (files = files, roots = roots, copies = copies, snapshot = snapshot, projects = projects), seconds
end

# The start of the reason of an edit that the apply refuses: no process that
# starts from the image can take such an edit.
const CHANGES_REFUSED = "the apply refused the edit"

"""
    changes_next_base!(app::String, base::String, next::String, out::String) -> NamedTuple

The work of a process that started from the image of the base folder `base`
and that writes the next image of the application `app`: apply the sources of
now against the sources of the image, compile again the code that the edit made
invalid, and write into the folder `next` what the base folder of the next
image holds, as `changes_base!` writes it. The paths in `base.toml` are those
that the files have when `next` has the place of `base`. The work folder `out`
gets the logs. The program of this process is then the program of the copy of
the sources in `next`, and the image that this process writes (`image_save`) is
the image of that base folder.

The copy of the sources is made before the apply, and each tracked file is
compared with its copy after it: a source that changed in that time would give
a base folder that is not the program.

Answer `status`, `:applied` or `:failed` with a `reason`, and the times. The
process keeps no ledger of the apply, no result and no record of the image:
they are no part of the next image.
"""
function changes_next_base!(app::String, base::String, next::String, out::String)
    mkpath(out)
    failed(reason, apply = 0.0) = (status = :failed, reason = reason, apply = apply, again = 0.0, compiled = 0, files = 0)
    state = TOML.parsefile(joinpath(base, "base.toml"))
    state["image"] == CHANGES_IMAGE[] || return failed("the base folder is not that of the image of this process")
    stopped, now = chain_inputs(app, chain_tracked, Dict{String, String}(state["projects"]))
    (now === nothing || !isempty(stopped)) && return failed(string("an input of the build changed: ", join(stopped, ", ")))
    before = changes_stale()
    rm(next; recursive = true, force = true)
    snapshot = joinpath(next, "snapshot")
    files, roots, copies = chain_snapshot(now, snapshot)
    spec, refusal, trace = joinpath(out, "spec.toml"), joinpath(out, "refusal.txt"), joinpath(out, "trace.jl")
    touch(trace)
    _reactive_write_spec(spec, String.(state["files"]), String.(state["roots"]), String.(state["copies"]), files, roots,
                         String(state["reads"]), joinpath(snapshot, "reads.txt"), refusal, trace)
    refused = false
    RC_STORED[] = changes_read_results(base)
    RC_RECORD[] = RC_STORED[] === nothing ? nothing : changes_read_record(base)
    apply = @elapsed try
        open(joinpath(out, "apply.log"), "w") do io
            redirect_stdout(() -> rc_apply_request(spec; keep_ledger = false), io)
        end
    catch e
        e isa RcRefusal || rethrow()
        refused = true
    finally
        RC_STORED[] = nothing
        RC_RECORD[] = nothing
    end
    refused && return failed(string(CHANGES_REFUSED, ": ", isfile(refusal) ? first(split(read(refusal, String), '\n')) : ""), apply)
    changed = String[file for (file, copy) in zip(files, copies) if !isfile(file) || read(file) != read(copy)]
    isempty(changed) || return failed(string("a source changed while the process applied the edit: ", join(changed, ", ")), apply)
    progress_report("compile_again")
    again = @elapsed compiled = Base.invokelatest(changes_compile_again!, before)
    CHANGES_IMAGE[] = string(hash((time_ns(), ccall(:getpid, Cint, ()), base)); base = 16)
    placed = joinpath(base, "snapshot")
    open(joinpath(next, "base.toml"), "w") do io
        TOML.print(io, Dict{String, Any}("files" => files, "roots" => roots, "image" => CHANGES_IMAGE[],
                                         "copies" => String[_reactive_source_copy(placed, index, file)
                                                            for (index, file) in enumerate(files)],
                                         "reads" => joinpath(placed, "reads.txt"), "projects" => chain_projects(now)))
    end
    return (status = :applied, reason = "", apply = apply, again = again, compiled = compiled.compiled, files = length(files))
end

# Write what `rc_image_results` answered, the results of the image of this process
# and the record of each form when its Julia records uses, into the folder `base`
# (`$CHANGES_RESULTS`, `$CHANGES_RECORD`). Answer the count of the forms with a
# record and of the open ones.
function changes_write_results!(base::String, found)
    file = joinpath(base, CHANGES_RESULTS)
    draft = file * ".draft"
    open(draft, "w") do io
        println(io, "results ", CHANGES_IMAGE[])
        for key in sort!(collect(keys(found.results)))
            expansion, value = found.results[key]
            println(io, string(key; base = 16), " ", string(expansion; base = 16), " ", string(value; base = 16))
        end
    end
    mv(draft, file; force = true)
    forms, open_forms = 0, 0
    isempty(found.record) && return forms, open_forms
    file = joinpath(base, CHANGES_RECORD)
    draft = file * ".draft"
    open(draft, "w") do io
        println(io, "record ", CHANGES_IMAGE[])
        for line in found.record
            println(io, line)
            parts = split(line, ' ')
            parts[1] == "done" && ((forms, open_forms) = (parse(Int, parts[2]), parse(Int, parts[3])))
            parts[1] == "replay" && println("rc: results: the replay of the shown names: ", SubString(line, 8))
        end
    end
    mv(draft, file; force = true)
    return forms, open_forms
end

"""
    changes_results(base::String, out::String) -> NamedTuple

The work of the results process, which started from the first image: evaluate
each top-level expression of the sources of the image (`base`, of
`changes_base!`) whose result code of the tracked packages can change, and
write the results into the base folder (`$CHANGES_RESULTS`). The trial of each
later process of the changes takes them in place of an evaluation in the
program of before the edit, so one image pays for them one time. The work
folder `out` gets the log.

Before that work, it writes the owner map of the image into `base`
(`pages_write_owner_map`), which the check of the written pages of each process
of the changes reads. After it, it writes the list of the forms of kind other
(`$CHANGES_OTHER_FORMS`, `rc_other_forms`).

Answer `status`, `:written` or `:failed` with a `reason`, the count of the
`candidates`, of the `results`, the `seconds` of the evaluations, and the count
of the `other` forms. No result
is a state that each process of the changes accepts: its trial computes each
result itself then. With no owner map, an edit that needs the check gives the
whole image.
"""
function changes_results(base::String, out::String)
    mkpath(out)
    failed(reason) = (status = :failed, reason = reason, candidates = 0, results = 0, seconds = 0.0, forms = 0, open = 0, other = 0)
    file = joinpath(base, CHANGES_RESULTS)
    record_file = joinpath(base, CHANGES_RECORD)
    other_file = joinpath(base, CHANGES_OTHER_FORMS)
    rm(file; force = true)
    rm(record_file; force = true)
    rm(other_file; force = true)
    state = TOML.parsefile(joinpath(base, "base.toml"))
    state["image"] == CHANGES_IMAGE[] || return failed("the base folder is not that of the image of this process")
    # The owner map of the image, before the other work of this process: the
    # walk then reads the tables as the image has them.
    progress_report("results_process", 0, 0, "map the image")
    owners = pages_write_owner_map(base, changes_program_modules(String.(state["files"]), String.(state["roots"])), CHANGES_IMAGE[])
    println("rc: pages: the owner map: ", owners.written ? "written" : "not written", ", ", owners.words, " words with a class, ",
            round(owners.seconds; digits = 2), " s")
    foreach(problem -> println("rc: pages: the owner map: ", problem), owners.problems)
    flush(stdout)
    progress_report("results_process", 0, 0, "evaluate the expressions")
    found = rc_image_results(String.(state["files"]), rc_root_paths(String.(state["roots"])), String.(state["copies"]),
                             joinpath(out, "results.log"))
    found === nothing && return failed(string("the copy of the process gave no results, see ", joinpath(out, "results.log")))
    progress_report("results_process", 0, 0, "write the results")
    forms, open_forms = changes_write_results!(base, found)
    # The forms that an edit evaluates as a statement. The expansions of the
    # macro calls run in this process, so this is its last work.
    progress_report("results_process", 0, 0, "list the forms of the kind other")
    other = try
        rc_other_forms(String.(state["files"]), rc_root_paths(String.(state["roots"])), String.(state["copies"]))
    catch e
        println("rc: other forms: not written: ", first(sprint(showerror, e), 400))
        nothing
    end
    if other !== nothing
        draft = other_file * ".draft"
        write(draft, join(string.(other, '\n')))
        mv(draft, other_file; force = true)
    end
    return (status = :written, reason = "", candidates = found.candidates, results = length(found.results), seconds = found.seconds,
            forms = forms, open = open_forms, other = other === nothing ? 0 : length(other))
end

"""
    changes_results_main(args::Vector{String}) -> Int

The entry of the results process, with the arguments of `changes_results`
(`base`, `out`). It prints one line with the status, the counts and the times.
Answer the exit code of the process: 0 for a written file, 12 else.
"""
function changes_results_main(args::Vector{String})
    started = time()
    r = changes_results(args[1], args[2])
    print("CR ", r.status, " seconds ", round(time() - started; digits = 2), " evaluations ", round(r.seconds; digits = 2),
          " candidates ", r.candidates, " results ", r.results, " records ", r.forms, " open ", r.open, " other forms ", r.other)
    isempty(r.reason) || print(" reason: ", r.reason)
    println()
    flush(stdout)
    return r.status === :written ? 0 : 12
end

# The results of the image of this process from its base folder, by the key of
# each form, or `nothing`: no file, or the file of another image.
function changes_read_results(base::String)
    file = joinpath(base, CHANGES_RESULTS)
    isfile(file) || return nothing
    results = Dict{UInt, Tuple{UInt, UInt}}()
    for (number, line) in enumerate(eachline(file))
        if number == 1
            line == string("results ", CHANGES_IMAGE[]) || return nothing
            continue
        end
        parts = split(line, ' ')
        length(parts) == 3 || return nothing
        results[parse(UInt, parts[1]; base = 16)] = (parse(UInt, parts[2]; base = 16), parse(UInt, parts[3]; base = 16))
    end
    return results
end

# The record of the image of this process from its base folder
# (`rc_read_record`), or `nothing`: no file, or the file of another image.
function changes_read_record(base::String)
    file = joinpath(base, CHANGES_RECORD)
    isfile(file) || return nothing
    lines = readlines(file)
    !isempty(lines) && lines[1] == string("record ", CHANGES_IMAGE[]) || return nothing
    return rc_read_record(view(lines, 2:length(lines)))
end

# Take the reference of the event loop from the handle `handle` (`uv_walk`).
function changes_release_handle(handle::Ptr{Cvoid}, ::Ptr{Cvoid})
    ccall(:uv_unref, Cvoid, (Ptr{Cvoid},), handle)
    return nothing
end

"""
    changes_release_start_handles!() -> nothing

Make this process wait for nothing that the start of the packages of its image
left open. The `__init__` function of a package can start a task that waits for
all the time of the process: a watch of a file, a timer. Revise watches the
manifest of the active project so. Julia waits for each open handle of the
event loop before it writes a file (`jl_write_compiler_output`), and the check
of the written pages waits in the same way (`pages_finish!`), so such a task
stops the write of a file of changes for all time.

The tasks that are ready run to their first wait, and then each handle of the
event loop loses its reference: its task keeps its wait, and no wait of the
process counts the handle. A handle that an evaluation of the apply opens after
this call has its reference, so the process waits for it as before.
"""
function changes_release_start_handles!()
    yield()
    Base.iolock_begin()
    try
        ccall(:uv_walk, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}), Base.eventloop(),
              @cfunction(changes_release_handle, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid})), C_NULL)
    finally
        Base.iolock_end()
    end
    return nothing
end

"""
    changes_apply!(out, old_files, old_roots, old_copies, old_reads, files, roots, reads_out) -> NamedTuple

Apply the sources of now, `files` with the module paths `roots`, against the
sources of the program of this process: `old_files` with `old_roots`, their
copies `old_copies` and the listing `old_reads` of the files that their
evaluation read. The folder `out` gets the request, the log (`apply.log`) and
the listing of the changes, `reads_out` the listing of the files that were
read. Answer `changes`, the count of the listed changes, and `status`:

- `:applied`: the program is that of the sources of now;
- `:nothing`: the edit changes nothing of the program;
- `:whole`: the apply refused the edit, or a file of changes does not carry
  one of its changes; `reason` says why.
"""
function changes_apply!(out::String, old_files::Vector{String}, old_roots::Vector{String}, old_copies::Vector{String},
                        old_reads::String, files::Vector{String}, roots::Vector{String}, reads_out::String)
    spec, refusal, trace = joinpath(out, "spec.toml"), joinpath(out, "refusal.txt"), joinpath(out, "trace.jl")
    touch(trace)
    _reactive_write_spec(spec, old_files, old_roots, old_copies, files, roots, old_reads, reads_out, refusal, trace)
    try
        open(joinpath(out, "apply.log"), "w") do io
            redirect_stdout(() -> rc_apply_request(spec), io)
        end
    catch e
        e isa RcRefusal || rethrow()
        return (status = :whole, changes = 0,
                reason = string(CHANGES_REFUSED, ": ", isfile(refusal) ? first(split(read(refusal, String), '\n')) : ""))
    end
    isempty(RC_WRITTEN_VALUES) ||
        return (status = :whole, changes = 0,
                reason = string("the evaluation of a change writes into the value of ", join(unique(RC_WRITTEN_VALUES), ", "),
                                " in place, and a file of changes does not carry that"))
    listing = joinpath(dirname(reads_out), "changes.txt")
    ids = isfile(listing) ? String[String(first(split(line, '\t'))) for line in eachline(listing) if !isempty(line)] : String[]
    session = CHANGES_SESSION[]::ChangesSession
    # An apply that only moves lines lists no change.
    isempty(ids) && isempty(session.moves) && isempty(session.removals) && isempty(session.doc_removals) && isempty(session.doc_moves) &&
        return (status = :nothing, changes = 0, reason = "")
    # A change that a file does not carry by its kind, with its id of the
    # catalog and its place. The file carries such a change of a checked kind
    # when the check of the written pages accepted each word that the
    # evaluations of the apply wrote.
    other = unique!(String[join(first(split(line, '\t'), 2), ' ') for line in eachline(listing)
                           if !isempty(line) && !changes_carries(first(split(line, '\t')))])
    if !isempty(other)
        verdict = PAGES_VERDICT[]
        checked = all(id -> changes_carries(id) || id in PAGES_CHECKED_IDS, ids)
        if !(checked && verdict !== nothing && verdict.accepted)
            why = !checked ? "" : verdict === nothing ? "; the check of the written pages did not run" :
                  string("; ", verdict.reason)
            return (status = :whole, changes = length(ids),
                    reason = string("a change that a file of changes does not carry: ", join(other, ", "), why))
        end
    end
    return (status = :applied, changes = length(ids), reason = "")
end

# Why a file of changes can not carry what the session changed (`changes_select`), or "".
function changes_not_carried(selection)
    isempty(selection.left) ||
        return string("a global variable with a new declaration: ", join((string(m, ".", n) for (m, n) in selection.left), ", "))
    isempty(selection.foreign) ||
        return string("a method of a module that is not of the program: ",
                      join((string(m.module, ".", m.name) for m in first(selection.foreign, 5)), ", "))
    isempty(selection.flags) ||
        return string("a used module that gives its names on: ",
                      join((string(m, " uses ", target) for (m, target) in first(selection.flags, 5)), ", "))
    return ""
end

"""
    changes_build(app::String, base::String, out::String) -> NamedTuple

The work of the process of a file of changes, which started from the first
image: apply the sources of now of the application `app` against the sources
of the image (`base`, of `changes_base!`), compile again, and prepare the write
into `out`. Answer `status` and the times:

- `:written`: the options of the write are set. The caller exits with the code
  0, and Julia writes the file.
- `:nothing`: the sources of now are the sources of the image.
- `:whole`: the edit needs the write of the whole image; `reason` says why.
"""
function changes_build(app::String, base::String, out::String)
    mkpath(out)
    changes_release_start_handles!()
    changes_begin!(out)
    before = changes_stale()
    state = TOML.parsefile(joinpath(base, "base.toml"))
    state["image"] == CHANGES_IMAGE[] ||
        return (status = :whole, reason = "the base folder is not that of the image of this process", apply = 0.0, again = 0.0, select = 0.0)
    projects = Dict{String, String}(state["projects"])
    stopped, now = chain_inputs(app, chain_tracked, projects)
    (now === nothing || !isempty(stopped)) &&
        return (status = :whole, reason = string("an input of the build changed: ", join(stopped, ", ")), apply = 0.0, again = 0.0, select = 0.0)
    files = String[abspath(file) for (file, _) in now]
    roots = String[root for (_, root) in now]
    (CHANGES_SESSION[]::ChangesSession).look = changes_look(changes_program_modules(files, roots))
    RC_STORED[] = changes_read_results(base)
    # The record of the image spares a candidate only with a stored result.
    RC_RECORD[] = RC_STORED[] === nothing ? nothing : changes_read_record(base)
    PAGES_ARMED[] = joinpath(base, PAGES_MAP)
    progress_report("changes_process", 0, 0, "apply the edit")
    applied = nothing
    apply = @elapsed try
        applied = changes_apply!(out, String.(state["files"]), String.(state["roots"]), String.(state["copies"]),
                                 String(state["reads"]), files, roots, joinpath(out, "reads.txt"))
    finally
        PAGES_ARMED[] = nothing
    end
    applied.status === :applied ||
        return (status = applied.status, reason = applied.reason, apply = apply, again = 0.0, select = 0.0)
    session = CHANGES_SESSION[]::ChangesSession
    progress_report("changes_process", 0, 0, "compile the code again")
    again = @elapsed compiled = Base.invokelatest(changes_compile_again!, before)
    mods = Base.invokelatest(changes_program_modules, files, roots)
    progress_report("changes_process", 0, 0, "select the code")
    select = @elapsed selection = Base.invokelatest(changes_select, mods, before, session.look)
    reason = changes_not_carried(selection)
    isempty(reason) || return (status = :whole, reason = reason, apply = apply, again = again, select = select)
    progress_report("changes_process", 0, 0, "write the file")
    written = changes_write!(out, selection)
    return (status = written ? :written : :nothing, reason = "", apply = apply, again = again, select = select,
            changes = applied.changes, compiled = compiled.compiled, methods = length(selection.methods),
            deleted = length(selection.deleted), usings = length(selection.usings), names = length(selection.names),
            shown = length(selection.shown), settled = length(selection.settled), code = length(selection.code),
            moves = length(session.moves), removals = length(session.removals), docs = length(selection.docs),
            doc_removals = length(session.doc_removals), doc_moves = length(session.doc_moves), hidden = length(selection.hidden))
end

"""
    changes_main(args::Vector{String}) -> Int

The entry of the process of the changes, with the arguments of `changes_build`
(`app`, `base`, `out`). With the option `--check-reach` after them, the trial of
the apply checks the rule of the reach (`RC_REACH_CHECK`). With the option
`--check-stored`, the trial computes each result that it takes from the results
of the image, and it reports each one that differs (`RC_STORED_CHECK`). With the option
`--check-record`, the trial evaluates each candidate that the record of the image spares, and
it reports each one that differs (`RC_RECORD_CHECK`). It prints one line
with the status, the times and the counts. Answer the exit code of the process: 0 for a file to write (the caller
exits with it, and Julia writes the file), 10 when nothing changed, 11 when the
edit needs the whole image.
"""
function changes_main(args::Vector{String})
    started = time()
    RC_REACH_CHECK[] = "--check-reach" in args
    RC_STORED_CHECK[] = "--check-stored" in args
    RC_RECORD_CHECK[] = "--check-record" in args
    r = changes_build(args[1], args[2], args[3])
    io = stdout
    print(io, "CH ", r.status, " seconds ", round(time() - started; digits = 2), " apply ", round(r.apply; digits = 2),
          " again ", round(r.again; digits = 2), " select ", round(r.select; digits = 2))
    if r.status === :written
        print(io, " changes ", r.changes, " compiled ", r.compiled, " methods ", r.methods, " deleted ", r.deleted, " usings ",
              r.usings, " names ", r.names, " shown ", r.shown, " settled ", r.settled, " code ", r.code, " moves ", r.moves,
              " removals ", r.removals, " docs ", r.docs, " doc_removals ", r.doc_removals, " doc_moves ", r.doc_moves, " hidden ", r.hidden)
    end
    isempty(r.reason) || print(io, " reason: ", r.reason)
    println(io)
    flush(io)
    return r.status === :written ? 0 : r.status === :nothing ? 10 : 11
end

"""
    changes_link(out::String) -> String

Link the package file of a file of changes in `out` into `$CHANGES_LIBRARY`,
and answer the file that a program restores. Julia writes no objects for a
package file with no machine code: such a file of changes has no library, and
a program restores its package file alone.
"""
function changes_link(out::String)
    objects = joinpath(out, CHANGES_OBJECTS)
    isfile(objects) || return joinpath(out, CHANGES_HEADER)
    Base.Linking.link_image(objects, joinpath(out, CHANGES_LIBRARY))
    return joinpath(out, CHANGES_LIBRARY)
end

# Whether the package file `header_file` has no machine code: Julia then wrote
# no objects for it, and restores it alone.
function changes_has_no_code(header_file::String)
    flags = Ref{UInt32}(0)
    open(io -> Base.isvalid_cache_header(io, flags), header_file)
    return flags[] & Base.JI_FLAG_NO_NATIVE != 0
end

# The identity of the image of the base folder `base`, as `changes_base!`
# wrote it, or no identity.
function changes_base_identity(base::String)
    file = joinpath(base, "base.toml")
    isfile(file) || return ""
    return String(get(TOML.parsefile(file), "image", ""))
end

"""
    changes_put(out::String, image::String) -> String

Put the linked file of changes of `out` in the folder of the image at the path
`image`, as the file of now of the image that it names: a program with that
image loads it at its next start. A program that starts while this runs takes
the file of before or this one. Answer the folder of the file.
"""
function changes_put(out::String, image::String)
    name = changes_link_name(read(joinpath(out, CHANGES_ID), String))
    root = mkpath(changes_folder(image))
    # The files of this image so far, by the numbers of their builds.
    numbers = Int[]
    for entry in readdir(root)
        found = match(r"^(.*)\.(\d+)$", entry)
        found !== nothing && found[1] == name && push!(numbers, parse(Int, found[2]))
    end
    number = isempty(numbers) ? 1 : maximum(numbers) + 1
    folder = joinpath(root, string(name, ".", number))
    draft = folder * ".draft"
    rm(draft; recursive = true, force = true)
    mkpath(draft)
    for file in (CHANGES_ID, CHANGES_HEADER, CHANGES_LIBRARY)
        # A file of changes with no machine code has no library.
        file == CHANGES_LIBRARY && !isfile(joinpath(out, file)) && continue
        cp(joinpath(out, file), joinpath(draft, file))
    end
    Base.rename(draft, folder)
    # One rename puts the link in place, also over the link of the file before.
    link = joinpath(root, name)
    draft = link * ".draft"
    rm(draft; force = true)
    symlink(basename(folder), draft)
    Base.rename(draft, link)
    # Each other entry goes: the files of another image, and the files of this
    # image before the last one.
    keep = (name, basename(folder), string(name, ".", number - 1))
    for entry in readdir(root)
        entry in keep || rm(joinpath(root, entry); recursive = true, force = true)
    end
    return folder
end

# Add the methods in the list of the module `mod` of its own methods that read
# one of its names. Julia ends the code of these methods when the name changes.
function changes_listed!(found::Base.IdSet{Method}, mod::Module)
    for i in 1:ccall(:jl_module_scanned_methods_length, Csize_t, (Any,), mod)
        push!(found, ccall(:jl_module_scanned_methods_getindex, Any, (Any, Csize_t), mod, i)::Method)
    end
    return found
end

# The mark of a method that is in the list of its module (`changes_listed!`).
const CHANGES_LISTED = 0x02

# Let the stock check of loaded code put each method of a file of changes into
# the list of its module. `internal` holds the objects of the file. The process
# that wrote the file listed the method in its own module and marked it. The
# mark is in the file, and the module is not. So the mark goes from each
# method that its module does not list, and the scan of the stock check then
# lists the method.
function changes_unmark_methods!(internal::Vector{Any})
    listed = Base.IdDict{Module, Base.IdSet{Method}}()
    for x in internal
        (x isa Method && !iszero(x.did_scan_source & CHANGES_LISTED)) || continue
        found = get(listed, x.module, nothing)
        found === nothing && (found = listed[x.module] = changes_listed!(Base.IdSet{Method}(), x.module))
        x in found || (@atomic x.did_scan_source &= ~CHANGES_LISTED)
    end
    return nothing
end

# The methods that a replace of the binding `binding` of the module `mod` can
# mark: the methods of the module that Julia scanned, and the methods that
# read the name from another module.
function changes_readers!(found::Base.IdSet{Method}, mod::Module, binding::Core.Binding)
    changes_listed!(found, mod)
    for i in 1:ccall(:jl_binding_backedges_length, Csize_t, (Any,), binding)
        edge = ccall(:jl_binding_backedges_getindex, Any, (Any, Csize_t), binding, i)
        edge isa Method && push!(found, edge)
    end
    return found
end

# The garbage that an install leaves before it collects it.
const CHANGES_GARBAGE_LIMIT = 16 * 1024 * 1024

# When a name of a module gets another meaning, Julia unpacks the source of each method of the module to
# find its readers. That is about 14 MB for a module with 320 methods, for each name, and a process
# keeps the pages of its garbage. A holder pays for them with memory of its own.
changes_collect_garbage!() = (Base.gc_num().allocd > CHANGES_GARBAGE_LIMIT && GC.gc(false); nothing)

# Take the number of the generated name `name` in the module `mod`. Julia gives
# the type of a closure in the function `f` the name `#f##N` or `#g#f##N`, where
# `N` is the smallest number with no binding `f##N` in the module, and it makes
# that binding, which gets no value. A file of changes carries the type and not
# that binding. With no such binding, the next definition of `f` gives its
# closures the names of those of the file. Each name then gets a new meaning, and
# a method of the file that makes such a closure makes the new one.
function changes_reserve_name!(mod::Module, name::Symbol)
    text = String(name)
    startswith(text, '#') || return nothing
    for taken in eachmatch(r"[^#]+##[0-9]+", text)
        convert(Core.Binding, GlobalRef(mod, Symbol(taken.match)))
    end
    return nothing
end

"""
    changes_install!(mod::Module)

Do again, in the program that restored the module `mod` of a file of changes,
what the data of the module lists: move the counter of the generated names of
each module forward, delete the methods, give each module its new used
modules, give each name its new meaning, take the numbers of the names of the
closures (`changes_reserve_name!`), remove the names, show each name as its
module shows it now, move the methods, take the docstrings that left out of the
stores of their modules, and put the new docstrings in.

A name gets its meaning with the stock replace of a binding, which makes the
code that read the old meaning invalid. The code of the file was compiled with
the new meaning. So the new partition gets the world of the images as its first
world, and the mark that the replace put on the methods that read the name goes
again: else the stock check refuses the code of the file. The same holds for a
name that the code of the file reads through a used module (`changes_settled`):
a new used module, a new export and a new meaning of an exported name give it
a meaning with a first world of now, at once or when code first asks for it.
The install asks for each such name after its other work.
"""
function changes_install!(mod::Module)
    deleted = Base.invokelatest(getglobal, mod, :DELETED)::Vector{Any}
    names = Base.invokelatest(getglobal, mod, :NAMES)::Vector{Any}
    removals = Base.invokelatest(getglobal, mod, :REMOVALS)::Vector{Any}
    moves = Base.invokelatest(getglobal, mod, :MOVES)::Vector{Any}
    usings = Base.invokelatest(getglobal, mod, :USINGS)::Vector{Any}
    shown = Base.invokelatest(getglobal, mod, :SHOWN)::Vector{Any}
    settled = Base.invokelatest(getglobal, mod, :SETTLED)::Vector{Any}
    for entry in Base.invokelatest(getglobal, mod, :COUNTERS)::Vector{Any}
        pages_advance_counter!(entry[1]::Module, entry[2]::UInt32)
    end
    for method in deleted
        Base.delete_method(method::Method)
    end
    if !isempty(usings) || !isempty(names) || !isempty(removals) || !isempty(shown)
        bindings = Tuple{Module, Core.Binding}[]
        for entry in names
            push!(bindings, (entry[1]::Module, convert(Core.Binding, GlobalRef(entry[1]::Module, entry[2]::Symbol))))
        end
        for entry in removals
            push!(bindings, (entry[1]::Module, convert(Core.Binding, GlobalRef(entry[1]::Module, entry[2]::Symbol))))
        end
        for entry in shown
            push!(bindings, (entry[1]::Module, convert(Core.Binding, GlobalRef(entry[1]::Module, entry[2]::Symbol))))
        end
        asked = length(bindings)
        for entry in settled
            push!(bindings, (entry[1]::Module, convert(Core.Binding, GlobalRef(entry[1]::Module, entry[2]::Symbol))))
        end
        readers = Base.IdSet{Method}()
        for (m, binding) in bindings
            changes_readers!(readers, m, binding)
        end
        marked = Base.IdSet{Method}()
        for method in readers
            iszero(method.did_scan_source & 0x4) || push!(marked, method)
        end
        for entry in usings
            ccall(:jl_module_using, Cvoid, (Any, Any, Csize_t), entry[1]::Module, entry[2]::Module, 0)
        end
        for (i, entry) in enumerate(names)
            m, name, kind, value, visibility = entry[1]::Module, entry[2]::Symbol, entry[3]::Int, entry[4], entry[5]::Symbol
            binding = bindings[i][2]
            old = Base.lookup_binding_partition(Base.get_world_counter(), binding)
            if !(Base.binding_kind(old) == kind && isdefined(old, :restriction) && old.restriction === value)
                ccall(:jl_replace_binding, Ptr{Cvoid}, (Any, Any, Any, Cint), binding, old, value, kind) == C_NULL &&
                    error("CompilerServer: the file of changes can not give ", m, ".", name, " its meaning")
            end
            now = Base.isexported(m, name) ? :export : Base.ispublic(m, name) ? :public : :none
            now === visibility || Base.set_binding_visibility!(m, name, visibility)
            changes_reserve_name!(m, name)
            changes_collect_garbage!()
        end
        for entry in removals
            m, name, how = entry[1]::Module, entry[2]::Symbol, entry[3]::Symbol
            how === :exported ? Base.set_binding_visibility!(m, name, :none) : Base.delete_binding(m, name)
            changes_collect_garbage!()
        end
        for entry in shown
            m, name, how = entry[1]::Module, entry[2]::Symbol, entry[3]::Symbol
            changes_shows(m, name) === how || Base.set_binding_visibility!(m, name, how)
            changes_collect_garbage!()
        end
        # Julia computes the meaning of a settled name now, from the used
        # modules and the exports of now.
        world = Base.get_world_counter()
        for i in asked+1:length(bindings)
            Base.lookup_binding_partition(world, bindings[i][2])
        end
        first_world = Base.get_require_world()
        offset = fieldoffset(Core.BindingPartition, findfirst(==(:min_world), fieldnames(Core.BindingPartition))::Int)
        for (m, binding) in bindings
            changes_readers!(readers, m, binding)
            isdefined(binding, :partitions) || continue
            partition = binding.partitions
            partition.min_world > first_world &&
                unsafe_store!(Ptr{UInt}(pointer_from_objref(partition)) + offset, first_world)
        end
        for method in readers
            method in marked || iszero(method.did_scan_source & 0x4) || (@atomic method.did_scan_source &= ~0x04)
        end
    end
    for entry in moves
        if entry[2] === :places
            rc_take_places!(entry[1]::Method, entry[3]::Tuple)
        else
            rc_move_place!(entry[1]::Method, entry[2]::Symbol, entry[3])
        end
    end
    # The docstrings that left go before the new ones come: an expression that
    # the edit replaces loses its docstring and its new text gives one again.
    for entry in Base.invokelatest(getglobal, mod, :DOC_REMOVALS)::Vector{Any}
        rc_remove_doc!(entry[1]::Module, entry[2], entry[3])
    end
    for entry in Base.invokelatest(getglobal, mod, :DOC_MOVES)::Vector{Any}
        rc_move_doc!(entry[1]::Module, entry[2], entry[3], entry[4]::Int, entry[5]::String)
    end
    for entry in Base.invokelatest(getglobal, mod, :DOCS)::Vector{Any}
        changes_install_doc!(entry[1]::Module, entry[2], entry[3], entry[4])
    end
    return nothing
end

# Put the docstring `docstring` of a file of changes into the store of the
# module `mod`, for the binding and the signature that it documents. A
# docstring that the store has for them goes: this is what `Base.Docs.doc!`
# does, with no warning about the docstring that it replaces.
function changes_install_doc!(mod::Module, binding, @nospecialize(sig), docstring)
    Base.Docs.initmeta(mod)
    mod in Base.Docs.modules || push!(Base.Docs.modules, mod)
    multidoc = get!(Base.Docs.MultiDoc, Base.Docs.meta(mod), binding)::Base.Docs.MultiDoc
    haskey(multidoc.docs, sig) || push!(multidoc.order, sig)
    multidoc.docs[sig] = docstring
    return nothing
end

"""
    changes_load(folder::String) -> NamedTuple, or nothing

Load the file of changes of `folder` into this program: restore the package
file with the stock loader, which makes its methods active
(`changes_restore`); install what its data lists; and run the stock check of
loaded code (`changes_install_restored!`). Answer the counts, or `nothing`
when the folder has no file.
"""
function changes_load(folder::String)
    restored = changes_restore(folder)
    return restored === nothing ? nothing : changes_install_restored!(restored)
end

# Restore the package file of the file of changes of `folder` with the stock
# loader, which makes its methods active. Answer what the loader gives, or
# `nothing` when the folder has no file. This part reads the files of the
# folder, and the part after it reads none.
function changes_restore(folder::String)
    header_file = joinpath(folder, CHANGES_HEADER)
    isfile(header_file) || return nothing
    # The loader restores a package file with no machine code alone, and each other one from its library.
    file = changes_has_no_code(header_file) ? header_file : joinpath(folder, CHANGES_LIBRARY)
    isfile(file) || return nothing
    id_file = joinpath(folder, CHANGES_ID)
    isfile(id_file) && read(id_file, String) == CHANGES_IMAGE[] ||
        error("CompilerServer: the file of changes ", folder, " belongs to another image than the image of this program")
    header = open(io -> (Base.isvalid_cache_header(io); Base.parse_cache_header(io, header_file)), header_file)
    depmods = Any[]
    for (key, build_id) in header[3]
        mod = Base.maybe_loaded_precompile(key, build_id)
        mod === nothing && (mod = Base.maybe_root_module(key))
        mod === nothing && error("CompilerServer: the file of changes ", folder, " needs the module ", key, ", which this program does not have")
        push!(depmods, mod)
    end
    restored = ccall(:jl_restore_package_image_from_file, Any, (Cstring, Any, Cint, Cstring, Cint),
                     file, depmods, false, "Changes", false)
    restored isa Exception && error("CompilerServer: the file of changes ", folder, " is not a file of this image: ",
                                    sprint(showerror, restored))
    return restored::Core.SimpleVector
end

# Install what the data of the restored file of changes lists
# (`changes_install!`), and run the stock check of loaded code. Answer the
# counts.
function changes_install_restored!(restored::Core.SimpleVector)
    mod = (restored[1]::Vector{Any})[end]::Module
    internal = restored[3]::Vector{Any}
    changes_install!(mod)
    # The restore gave the code of the file the world in which its methods got
    # active. The install is later: the code is valid from the world of now.
    world = Base.get_world_counter()
    for x in internal
        x isa Core.CodeInstance && x.min_world < world && (@atomic x.min_world = world)
    end
    changes_unmark_methods!(internal)
    Base.ReinferUtils.insert_backedges_typeinf(internal)
    code = count(x -> x isa Core.CodeInstance, internal)
    valid = count(x -> x isa Core.CodeInstance && x.max_world == typemax(UInt), internal)
    return (code = code, valid = valid, methods = length(Base.invokelatest(getglobal, mod, :METHODS)::Vector{Any}))
end

# Load the file of changes of now of the image of this program, when the image
# has one. Answer the counts of `changes_load`, or `nothing`.
function changes_load_current()
    image = unsafe_string(Base.JLOptions().image_file)
    folder = changes_current(image, CHANGES_IMAGE[])
    while folder !== nothing
        newer = folder
        restored = try
            changes_restore(folder)
        catch
            # Builds can remove the folder while this program reads its
            # files, and the link names another folder then. An error with
            # the link as it was is an error of the file.
            newer = changes_current(image, CHANGES_IMAGE[])
            newer == folder && rethrow()
            nothing
        end
        restored === nothing || return changes_install_restored!(restored)
        newer == folder && (newer = changes_current(image, CHANGES_IMAGE[]))
        newer == folder && return nothing
        folder = newer
    end
    return nothing
end

# A package that a program loads at run time is not in its image. Julia loads
# it from its sources (`__init__`), and the program names each such package
# once. Julia loads some standard libraries from their package files by
# itself, with no request of a program: such a load gets no line.
function changes_report_outside(pkg::Base.PkgId)
    Base.generating_output() && return nothing
    origin = Base.@lock Base.require_lock get(Base.pkgorigins, pkg, nothing)
    origin !== nothing && origin.cachepath !== nothing && return nothing
    println(stderr, "CompilerServer: the package ", pkg.name, " is not in the image of this process. Julia loaded it from ",
            "its sources, with no package file. A package that the project file names is in the image.")
    return nothing
end

# A program whose image holds this package loads the file of changes of its
# image.
#
# A program with the image of a build loads each package that is not in the
# image from its sources, as with the option `--compiled-modules=no` of Julia,
# and it reports each one. A package file can not serve such a package. Julia
# accepts a package file by the identities of the modules that it needs, and a
# module of the image keeps its identity when a file of changes gives it other
# code: a package file from before an edit would give the values of before.
# And a stock build process starts with the image and its file of changes, and
# it stops when that file replaces a method.
#
# An image that a process from an image wrote holds the callbacks of that
# process, so the report can be there already.
function __init__()
    Base.JLOptions().image_file == C_NULL && return nothing
    changes_load_current()
    isempty(CHANGES_IMAGE[]) && return nothing
    changes_set_option!(:use_compiled_modules, 0)
    changes_report_outside in Base.package_callbacks || push!(Base.package_callbacks, changes_report_outside)
    return nothing
end

# The functions of the load and of the build of a file of changes, compiled in
# the loaded process that writes the first image: the image then holds their
# machine code, and the program and the process of the changes start with no
# compile of them. The package file of this package does not hold that code:
# each process that loads the package would pay for it.
function changes_warm()
    precompile(changes_load, (String,))
    precompile(changes_load_current, ())
    precompile(changes_current, (String, String))
    precompile(changes_restore, (String,))
    precompile(changes_has_no_code, (String,))
    precompile(changes_install_restored!, (Core.SimpleVector,))
    precompile(changes_install!, (Module,))
    precompile(changes_readers!, (Base.IdSet{Method}, Module, Core.Binding))
    precompile(changes_collect_garbage!, ())
    precompile(changes_build, (String, String, String))
    precompile(changes_main, (Vector{String},))
    precompile(rc_in_copy, (Any, String))
    precompile(rc_in_fork, (Any, String, Cint))
    precompile(changes_begin!, (String,))
    precompile(changes_stale, ())
    precompile(changes_compile_again!, (Vector{Any},))
    precompile(changes_modules, (Vector{Module},))
    precompile(changes_select, (Base.IdSet{Module}, Vector{Any}, ChangesLook))
    precompile(changes_look, (Base.IdSet{Module},))
    precompile(changes_new_usings, (Base.IdSet{Module}, ChangesLook))
    precompile(changes_new_shown, (Base.IdSet{Module}, ChangesLook))
    precompile(changes_settled, (Vector{Any}, Vector{Any}, Base.IdSet{Module}))
    precompile(changes_record_imports!, (Module, Expr))
    precompile(changes_program_modules, (Vector{String}, Vector{String}))
    precompile(changes_hidden_name, (Symbol,))
    precompile(changes_names_in!, (Set{Symbol}, Set{Symbol}, Any))
    precompile(changes_named_by, (Vector{Any}, Set{Symbol}))
    precompile(changes_docs!, (Vector{Any}, Module))
    precompile(changes_install_doc!, (Module, Any, Any, Any))
    precompile(rc_docs_at, (Module, String, UnitRange{Int}))
    precompile(rc_remove_doc!, (Module, Any, Any))
    precompile(rc_move_doc!, (Module, Any, Any, Int, String))
    precompile(rc_remove_docs_at!, (Module, String, UnitRange{Int}))
    precompile(changes_method_state, (Method,))
    precompile(rc_reach, (RcEvaluation, Vector{RcCandidate}))
    precompile(rc_reach_missing, (RcReach, RcEvaluation, RcChange, Vector{Core.Binding}, Vector{Method}, UInt))
    # The functions of the trial: its copy compiles nothing, so a function
    # with no machine code runs there in the interpreter.
    precompile(changes_results, (String, String))
    precompile(changes_results_main, (Vector{String},))
    precompile(changes_read_results, (String,))
    precompile(rc_image_results, (Vector{String}, Vector{Vector{Symbol}}, Vector{String}, String))
    for recorder in (Nothing, RcRecorder)
        precompile(rc_results!, (IOBuffer, RcEvaluation, Vector{RcCandidate}, recorder, Set{UInt}))
    end
    precompile(rc_record_start!, (RcRecorder,))
    precompile(rc_record_stop!, (RcRecorder,))
    for stored in (Nothing, Dict{UInt, Tuple{UInt, UInt}}), recorder in (Nothing, RcRecorder)
        precompile(rc_first_half!, (Dict{Int, Tuple{UInt, UInt}}, Vector{RcCandidate}, Set{Int}, RcEvaluation, Vector{String},
                                    stored, Dict{Int, UInt}, recorder))
    end
    precompile(rc_first_half!, (Dict{Int, Tuple{UInt, UInt}}, Vector{RcCandidate}, Set{Int}, RcEvaluation, Vector{String},
                                Dict{UInt, Tuple{UInt, UInt}}, Dict{Int, UInt}))
    precompile(rc_first_half!, (Dict{Int, Tuple{UInt, UInt}}, Vector{RcCandidate}, Set{Int}, RcEvaluation, Vector{String},
                                Nothing, Dict{Int, UInt}))
    # The record of the uses, in the results process and in the trial.
    precompile(rc_has_use_record, ())
    precompile(RcRecorder, ())
    precompile(rc_take_uses!, (RcRecorder, Int))
    precompile(rc_use_entries!, (Vector{RcUseEntry}, Any, UInt, RcRecorder))
    precompile(rc_binding_entry!, (Vector{RcUseEntry}, Core.Binding))
    precompile(rc_query_entry!, (Vector{RcUseEntry}, Any, UInt, UInt))
    precompile(rc_code_inferred_here, (Core.MethodInstance,))
    precompile(rc_code_entries, (RcRecorder, Core.CodeInstance, UInt))
    precompile(rc_entry_text, (RcSparing, Int))
    precompile(rc_running_code, (Core.MethodInstance, UInt))
    precompile(rc_reads_docs, (Method,))
    precompile(rc_is_of_compiler, (Module,))
    precompile(rc_function_type, (Any,))
    precompile(rc_record_report!, (IOBuffer, RcRecorder, Dict{Int, UInt}))
    precompile(changes_read_record, (String,))
    precompile(rc_read_record, (SubArray{String, 1, Vector{String}, Tuple{UnitRange{Int}}, true},))
    precompile(rc_image_object, (Int,))
    precompile(rc_recorded_forms, (Vector{RcCandidate}, Dict{Int, UInt}))
    precompile(rc_trial_sparing, (Dict{Int, Vector{Int32}},))
    precompile(rc_sparing, (RcRecord, Dict{Int, Vector{Int32}}))
    precompile(rc_names_print, (Module,))
    precompile(rc_meaning_ended, (Core.Binding, UInt))
    precompile(rc_reach_line_names, (RcItem, Module))
    precompile(rc_lists_other_names, (RcSparing, Int))
    precompile(rc_touch_methods!, (RcSparing, Vector{Method}))
    precompile(rc_touch_changed!, (RcSparing,))
    precompile(rc_code_ended, (Core.MethodInstance, UInt))
    precompile(rc_function_code_ended, (Any, UInt))
    precompile(rc_functions_apart, (Any, Any))
    precompile(rc_spare_end!, (RcSparing, String))
    precompile(rc_touch_shared!, (RcSparing,))
    precompile(rc_is_query, (RcSparing, Int))
    precompile(rc_use_text, (Any, Ptr{Cvoid}))
    precompile(rc_code_made_here, (Core.MethodInstance, Ptr{Cvoid}))
    precompile(rc_image_code, (Core.MethodInstance,))
    precompile(rc_add_uses!, (RcRecorder, Vector{Int}, Vector{RcUseEntry}))
    precompile(rc_runs_inference, (RcRecorder, Core.MethodInstance))
    precompile(rc_is_inference, (Core.MethodInstance,))
    precompile(rc_names_inference, (Core.Binding, UInt))
    precompile(rc_inference_question, (Core.MethodInstance,))
    precompile(rc_question_entries!, (Vector{RcUseEntry}, Any, UInt, RcRecorder))
    precompile(rc_instance_entries!, (Vector{RcUseEntry}, Core.MethodInstance, UInt, RcRecorder))
    precompile(rc_is_type_egal, (Any,))
    precompile(rc_is_made_since, (Any, UInt, UInt))
    precompile(rc_spare_removals!, (RcSparing, RcEvaluation))
    precompile(rc_spare_change!, (RcSparing, RcEvaluation, RcChange, Vector{Method}, Vector{Method}, Vector{Core.Binding}, Vector{Module}, UInt))
    precompile(rc_declares, (RcItem, Module))
    precompile(rc_is_declaration, (Any,))
    precompile(rc_has_new_meaning, (Module, UInt))
    precompile(rc_touch_values!, (RcSparing, Vector{Core.Binding}, Vector{Module}))
    precompile(rc_watch, (RcEvaluation, Vector{RcCandidate}))
    precompile(rc_watch_start!, (RcWatch, RcChange))
    precompile(rc_watch_end!, (RcWatch, RcChange))
    precompile(rc_watch_report!, (IOBuffer, RcWatch))
    precompile(rc_changed_values!, (RcWatch,))
    precompile(rc_value_print, (Any,))
    precompile(rc_writable_value, (Core.Binding,))
    precompile(rc_plain_print, (Any, UInt))
    precompile(rc_means, (Core.Binding, Core.Binding))
    precompile(rc_bindings_of, (Core.Binding, Vector{Module}))
    precompile(rc_end_readers!, (Vector{Core.Binding},))
    precompile(rc_module_names, (Module,))
    precompile(rc_definitions_print, (RcPrinter, Module, Vector{Method}, RcModuleNames, Set{Symbol}))
    precompile(rc_is_spared!, (RcSparing, RcCandidate))
    precompile(rc_is_spared!, (RcSparing, Int))
    precompile(rc_sparing_report!, (IOBuffer, RcSparing))
    precompile(rc_form_keys, (Vector{RcCandidate}, Vector{Vector{Symbol}}))
    precompile(rc_form_print, (Any, UInt))
    precompile(rc_identity, (Any,))
    precompile(rc_image_place, (Any,))
    precompile(rc_trial!, (IOBuffer, RcEvaluation, Vector{RcCandidate}, Bool))
    precompile(rc_trial_parts!, (IOBuffer, RcEvaluation, Vector{RcCandidate}, Bool))
    for sparing in (Nothing, RcSparing)
        precompile(rc_trial_evaluate!, (IOBuffer, RcEvaluation, RcReach, IdDict{RcItem, Int}, sparing, RcWatch))
        precompile(rc_run_differences, (Vector{RcCandidate}, Int, Any, Set{Int}, Dict{Int, Tuple{UInt, UInt}}, RcEvaluation,
                                        Vector{String}, sparing, RcWatch))
    end
    for filter in (Nothing, typeof(rc_method_filter))
        precompile(rc_candidate_start, (RcCandidate, Module, filter, Vector{String}))
        precompile(rc_candidate_prints, (RcCandidate, Module, filter, Vector{String}))
        precompile(rc_recorded_evaluation, (Module, RcItem, Expr, typeof(rc_record_and_keep_method), filter))
    end
    precompile(rc_candidate_finish, (RcCandidate, RcStarted, Vector{Vector{Method}}, Vector{String}))
    precompile(rc_candidate_difference, (RcCandidate, Dict{Int, Tuple{UInt, UInt}}, RcEvaluation, Vector{String}))
    precompile(rc_settle_waiting, (Vector{RcWaiting},))
    precompile(rc_code_print, (RcPrinter, Any))
    precompile(rc_expansion_calls!, (Vector{Any}, Any))
    precompile(rc_runs_call, (Any,))
    precompile(rc_waiting_evaluation, (Module, RcItem, Expr))
    precompile(rc_print, (RcPrinter, Any))
    precompile(rc_evaluate_at, (Module, RcItem, Expr))
    precompile(rc_order_check!, (IOBuffer, RcEvaluation, Vector{RcCandidate}, Vector{String}))
    precompile(rc_order, (RcLoadOrder, RcItem))
    precompile(rc_first_places, (Vector{RcItem}, Vector{Vector{Symbol}}, RcLoadOrder))
    precompile(rc_places, (RcEvaluation,))
    precompile(rc_is_after, (RcPlaces, Method, RcPlace))
    for thing in (Core.MethodInstance, Core.Binding, Module, Any)
        precompile(rc_note_use!, (RcUseWalk, thing))
    end
    precompile(rc_later_uses, (RcPlaces, RcPlace, Vector{Any}, UInt))
    precompile(rc_note_method!, (RcUseWalk, Method))
    precompile(rc_note_name!, (RcUseWalk, Module, Symbol))
    precompile(rc_note_binding!, (RcUseWalk, Core.Binding))
    precompile(rc_note_instance!, (RcUseWalk, Core.MethodInstance))
    precompile(rc_note_query!, (RcUseWalk, Any))
    precompile(rc_note_edges!, (RcUseWalk, Core.SimpleVector))
    precompile(rc_note_code!, (RcUseWalk, Core.MethodInstance))
    for known in (Nothing, RcModuleNames)
        precompile(rc_ordered_prints, (RcPlaces, RcCandidate, Module, RcPlace, Set{Symbol}, known, Vector{String}))
    end
    precompile(rc_hide!, (RcPlaces, Vector{Method}, Vector{RcBindingName}))
    precompile(rc_hide_after!, (RcPlaces, RcPlace))
    precompile(rc_prints_at_place!, (RcPlaces, RcOrdered, Vector{String}))
    precompile(rc_long_prints_at_place!, (RcPlaces, RcOrdered, Vector{String}))
    precompile(rc_is_early, (RcOrdered, Tuple{UInt, UInt}, Vector{String}))
    precompile(rc_module_path, (Vector{Vector{Symbol}}, RcItem))
    precompile(changes_new_counters, (Base.IdSet{Module}, ChangesLook))
    # The replay of the shown names, in the results process and in the trial.
    precompile(rc_shown_text, (RcShown,))
    precompile(rc_read_shown, (SubString{String},))
    precompile(rc_collect_in_copy!, ())
    precompile(rc_shows, (Vector{Symbol}, Symbol))
    precompile(rc_still_shown, (Vector{RcShown},))
    precompile(rc_is_own_name, (RcShown,))
    precompile(rc_program_paths, (RcEvaluation,))
    precompile(rc_shown_names, (Vector{Vector{Symbol}},))
    precompile(rc_shown_replay!, (RcEvaluation, Vector{RcCandidate}, Vector{RcShown}, Bool))
    precompile(rc_new_shown_text, (Set{RcShown}, Set{RcShown}))
    precompile(rc_left_shown_text, (Vector{RcShown},))
    precompile(rc_shown_record!, (IOBuffer, RcEvaluation, Vector{RcCandidate}, Set{RcShown}))
    precompile(rc_other_shown_text, (Set{RcShown}, Set{RcShown}))
    precompile(rc_kept_shower, (RcEvaluation, Vector{Symbol}, Set{Tuple{Vector{Symbol}, Symbol}}))
    precompile(rc_trial_shown, ())
    for paths in (Nothing, Vector{Vector{Symbol}})
        precompile(rc_shown_answer!, (IOBuffer, RcEvaluation, Vector{RcCandidate}, Vector{RcShown}, Bool, paths))
        precompile(rc_shown_left, (RcEvaluation, Vector{RcCandidate}, Vector{RcShown}, Bool, paths, String))
    end
    precompile(rc_shown_removal, (RcShown,))
    precompile(rc_shown_start!, (IOBuffer, RcEvaluation, Vector{RcCandidate}))
    precompile(rc_settle_removals!, (Vector{RcNameRemoval}, Vector{RcShown}, Vector{RcShown}))
    precompile(rc_shown_missing, (RcShownTrial,))
    precompile(rc_shown_given_back!, (RcShownTrial,))
    precompile(rc_shown_end!, (IOBuffer, RcShownTrial, RcEvaluation, Vector{RcCandidate}))
    pages_warm()
    return nothing
end
