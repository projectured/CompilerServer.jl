# The oracle: the digest of the program of a process, one line for each fact,
# sorted, so that a comparison of two lists compares two programs. It comes
# from `tool/oracle.jl` of the reactive compiler in the fork, as a function.
#
#   method <signature> @<file>:<line> text <file>:<line> <hash of the lowered code>
#                       a method of a tracked module, valid in the world, with
#                       the place of the top-level expression that defined it
#                       (`rc_toplevel_file`, `rc_toplevel_line`) and the place of
#                       its text, which can be in a macro (not for a constructor
#                       of a `struct`, `oracle_text_place`); the hash is
#                       without gensym counters and quoted line numbers
#   root <signature> compiled|inferred|absent|unresolved|gensym
#                       a statement of the trace
#   global <Module>.<name> = <value>
#                       a binding of a tracked module that is no function,
#                       type or module
#   info ...            counts; not compared
#
# The digest is semantic: two programs with the same method tables, the same
# roots and the same globals give the same `method`, `root` and `global` lines.

# Is `mod` one of the modules of `roots` or inside one?
function oracle_inside(mod::Module, roots)
    while true
        mod in roots && return true
        parent = parentmodule(mod)
        parent === mod && return false
        mod = parent
    end
end

# Each entry of the method table that is valid in `world`.
function oracle_entries(f, world::UInt)
    rc_visit_entries(Core.methodtable.defs) do entry
        entry.min_world <= world <= entry.max_world && f(entry)
    end
    return nothing
end

# The method table entries and the code instances that no world of the
# compiler runs: (closed entries, invalid code instances).
function oracle_dead()
    typeinf = unsafe_load(cglobal(:jl_typeinf_world, UInt))
    dead(min_world, max_world) = max_world != typemax(UInt) && !(min_world <= typeinf <= max_world)
    nentries = 0
    methods = Base.IdSet{Method}()
    rc_visit_entries(Core.methodtable.defs) do entry
        dead(entry.min_world, entry.max_world) && (nentries += 1)
        entry.func isa Method && push!(methods, entry.func)
    end
    ninstances = 0
    for m in methods, mi in Base.specializations(m)
        mi isa Core.MethodInstance || continue
        ci = isdefined(mi, :cache) ? mi.cache : nothing
        while ci isa Core.CodeInstance
            dead(ci.min_world, ci.max_world) && (ninstances += 1)
            ci = isdefined(ci, :next) ? ci.next : nothing
        end
    end
    return nentries, ninstances
end

# The place of the text of a method. A constructor of a `struct` has none here: a default one has no text, and its
# line is that of the `struct` or of its first field.
oracle_text_place(m::Method) =
    startswith(m.slot_syms, "#ctor-self#") ? "" : string(" text ", basename(String(m.file)), ":", m.line)

# The hash of the lowered code of a method, without line information. A
# generated method stands for the code of its generator.
function oracle_lowered(m::Method)
    isdefined(m, :generator) && (m = only(methods(something(rc_generator_function(m), m.generator))))
    ci = Base.uncompressed_ast(m)
    code = Any[oracle_strip_lines(stmt) for stmt in ci.code]
    slots = Symbol[oracle_slot(name) for name in ci.slotnames]
    return string(hash(oracle_canonical(repr(code)), hash(oracle_canonical(repr(slots)))); base = 16)
end

# A slot whose name is a gensym counter alone (`Symbol("1843")`).
oracle_slot(name::Symbol) = !isempty(String(name)) && all(isdigit, String(name)) ? Symbol("#") : name
oracle_strip_lines(x) = x
oracle_strip_lines(::LineNumberNode) = LineNumberNode(0)
oracle_strip_lines(q::QuoteNode) = QuoteNode(oracle_strip_lines(q.value))
oracle_strip_lines(e::Expr) = Expr(e.head, Any[oracle_strip_lines(a) for a in e.args]...)
# The expansion of a macro can hold the text of its call in a vector, as `@test` does.
oracle_strip_lines(v::Vector{Any}) = Any[oracle_strip_lines(x) for x in v]

# The text without the gensym counters, which two processes count differently.
oracle_canonical(text::AbstractString) = replace(text, r"#+s?\d+" => "#")

# The state of a signature in `world`: `compiled`, `inferred` or `absent`.
function oracle_root_state(sig, world::UInt)
    matches = Base._methods_by_ftype(sig, -1, world)
    matches === nothing && return "absent"
    for match in matches
        for mi in Base.specializations(match.method)
            mi isa Core.MethodInstance && mi.specTypes === sig || continue
            ci = isdefined(mi, :cache) ? mi.cache : nothing
            state = "absent"
            while ci isa Core.CodeInstance
                if ci.min_world <= world <= ci.max_world
                    ci.invoke != C_NULL && return "compiled"
                    state = "inferred"
                end
                ci = isdefined(ci, :next) ? ci.next : nothing
            end
            return state
        end
    end
    return "absent"
end

# The module in which a statement of the trace is read: it binds each loaded
# package by its name.
function oracle_scope()
    scope = Module(:OracleScope)
    for (pkgid, loaded) in Base.loaded_modules
        name = Symbol(pkgid.name)
        isdefined(scope, name) || Core.eval(scope, :(const $name = $loaded))
    end
    return scope
end

"""
    oracle_lines(roots; trace = nothing) -> (lines, info)

The digest of the program of this process for the modules `roots`: the sorted
`method`, `global` and `root` lines, and the `info` lines apart.
"""
function oracle_lines(roots::Vector{Module}; trace::Union{Nothing, String} = nothing)
    world = Base.get_world_counter()
    lines = String[]
    # A redefinition does not close the world of the replaced entry, and
    # dispatch takes the newest one: the digest keeps the newest entry of each
    # signature and counts the others.
    newest = Dict{String, Tuple{UInt, Method}}()
    nshadowed = 0
    oracle_entries(world) do e
        m = e.func
        m isa Method || return
        oracle_inside(m.module, roots) || return
        key = string(m.sig)
        if haskey(newest, key)
            nshadowed += 1
            newest[key][1] < e.min_world || return
        end
        newest[key] = (e.min_world, m)
    end
    ninstances = 0
    for (_, (_, m)) in newest
        for mi in Base.specializations(m)
            mi isa Core.MethodInstance || continue
            ci = isdefined(mi, :cache) ? mi.cache : nothing
            while ci isa Core.CodeInstance
                ci.min_world <= world <= ci.max_world && (ninstances += 1; break)
                ci = isdefined(ci, :next) ? ci.next : nothing
            end
        end
        push!(lines, string("method ", oracle_canonical(string(m.sig)), " @", basename(String(rc_toplevel_file(m))), ":",
                            rc_toplevel_line(m), oracle_text_place(m), " ", oracle_lowered(m)))
    end
    for mod in roots, name in names(mod; all = true, imported = false)
        startswith(string(name), '#') && continue
        isdefined(mod, name) || continue
        value = getglobal(mod, name)
        value isa Union{Function, Type, Module} && continue
        push!(lines, string("global ", mod, ".", name, " = ", repr(value)))
    end
    gensym_of = [Regex(string("\\b", mod, "\\.(?:[A-Za-z_]\\w*\\.)*var\"[^\"]*#\\d")) for mod in roots]
    if trace !== nothing
        scope = oracle_scope()
        for line in eachline(trace)
            startswith(line, "precompile(") || continue
            text = line[12:end-1]
            ex = Meta.parse(line)
            sig = try
                Core.eval(scope, ex.args[2])
            catch
                nothing
            end
            state = any(re -> occursin(re, text), gensym_of) ? "gensym" :
                    sig === nothing ? "unresolved" : oracle_root_state(sig, world)
            push!(lines, string("root ", oracle_canonical(text), " ", state))
        end
    end
    sort!(lines)
    nentries, ndead = oracle_dead()
    info = String[string("info world ", world),
                  string("info methods ", length(newest), " of the tracked modules, ", ninstances,
                         " code instances valid in the world"),
                  string("info shadowed ", nshadowed, " replaced methods still in the table"),
                  string("info dead ", nentries, " closed entries, ", ndead, " invalid code instances in the heap")]
    return lines, info
end
