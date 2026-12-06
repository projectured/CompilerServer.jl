# The process of the changes at the size of the test project. It starts from
# the image of the executable, applies one edit of the bench as an evaluation of
# the changed top-level expressions, runs the workload again, and writes the
# changes as a package file.
#   julia --sysimage=<image of the app> --threads=1 scale_write.jl <tree> <out> <edit>
const T0 = time()
const tree, OUT, edit = abspath(ARGS[1]), abspath(ARGS[2]), ARGS[3]
include(joinpath(dirname(dirname(dirname(dirname(@__DIR__)))), "bench", "edits.jl"))
const OUT_O = joinpath(OUT, "Changes.o.a")
const OUT_JI = joinpath(OUT, "Changes.ji")
mkpath(OUT)
const NEWLY = Any[]    # the runtime does not keep the list alive
in_image(@nospecialize(x)) = ccall(:jl_object_in_image, UInt8, (Any,), x) != 0
function set_option!(name::Symbol, value)
    index = findfirst(==(name), fieldnames(Base.JLOptions))
    T = fieldtype(Base.JLOptions, index)
    p = Ptr{T}(cglobal(:jl_options, Base.JLOptions)) + fieldoffset(Base.JLOptions, index)
    unsafe_store!(p, value isa String ? pointer(value) : T(value))
end
function begin_session()
    set_option!(:incremental, 1)
    set_option!(:outputji, OUT_JI)
    m = Core.eval(Base.__toplevel__, :(module Changes
        const METHODS = Any[]
        const BINDINGS = Any[]
    end))
    set_option!(:outputji, C_NULL)
    set_option!(:incremental, 0)
    return m
end
loaded(name::Symbol) = only(m for m in Base.loaded_modules_array() if nameof(m) === name)
strip_lines(ex) = Base.remove_linenums!(deepcopy(ex))
function changed_expressions(old::String, new::String)
    before = Set(Any[strip_lines(ex) for ex in Meta.parseall(old).args if !(ex isa LineNumberNode)])
    return Any[ex for ex in Meta.parseall(new).args if !(ex isa LineNumberNode) && !(strip_lines(ex) in before)]
end
function cover()
    redirect_stdout(devnull) do
        Base.include(Module(), joinpath(tree, "workload.jl"))
        for line in eachline(joinpath(tree, "statements.jl"))
            try
                Core.eval(Main, Meta.parse(line))
            catch
            end
        end
        Base.invokelatest(getglobal(loaded(:GenApp), :julia_main))
    end
end
# Each valid code instance that no image holds, of a method of a module.
function new_code()
    methods_new = Any[]; cis = Any[]
    Base.visit(Core.methodtable) do m
        m.module === Main && return    # the functions of this script are no part of the program
        in_image(m) || push!(methods_new, m)
        for mi in Base.specializations(m)
            isdefined(mi, :cache) || continue
            ci = mi.cache
            while true
                if !in_image(ci) && ci.max_world == typemax(UInt) && ci.owner === nothing
                    push!(cis, ci)
                end
                isdefined(ci, :next) || break
                ci = ci.next
            end
        end
    end
    return methods_new, cis
end
# Compile again each specialization whose compiled code of an image the edit
# made invalid, by its signature: the method that dispatch finds now gets it.
# Is `m` a method that dispatch does not find any more for its own signature?
function replaced(m::Method)
    in_image(m) || return false
    found = Base._which(m.sig; world = Base.get_world_counter(), raise = false)
    return found === nothing || found.method !== m
end
function recompile_invalid()
    todo = Any[]
    Base.visit(Core.methodtable) do m
        for mi in Base.specializations(m)
            isdefined(mi, :cache) || continue
            ci = mi.cache
            valid = false; had = false
            while true
                if ci.owner === nothing
                    ci.max_world == typemax(UInt) && (valid = true)
                    in_image(ci) && getfield(ci, :invoke) != C_NULL && (had = true)
                end
                isdefined(ci, :next) || break
                ci = ci.next
            end
            # Code of the image that is invalid now, or code of a method that the
            # edit replaced: dispatch finds the replacement for the same call.
            had && (!valid || replaced(m)) && push!(todo, mi.specTypes)
        end
    end
    done = 0
    for sig in todo
        precompile(sig) && (done += 1)
    end
    return length(todo), done
end

function main()
    session = length(ARGS) >= 4 ? ARGS[4] == "session" : true
    Changes = begin_session()
    println("SW start ", round(time() - T0; digits = 2), " s after the process start; session methods rule: ", session)
    i0, _ = recompile_invalid()
    println("SW before the edit: specializations with invalid code of the image: ", i0)
    m0, c0 = new_code()
    println("SW before the edit: methods of no image ", length(m0), ", valid code instances of no image ", length(c0))
    file, rule = Dict(GEN_EDITS)[edit]
    path = joinpath(tree, file)
    old = read(path, String)
    gen_apply_edit!(tree, edit)
    changed = changed_expressions(old, read(path, String))
    target = loaded(Symbol(first(splitpath(file))))
    t_apply = @elapsed for ex in changed
        Core.eval(target, ex)
    end
    println("SW edit (", edit, "): ", length(changed), " changed expressions in ", target, ", evaluated in ", round(t_apply * 1000; digits = 1), " ms")
    t_again = @elapsed ((invalid, again) = Base.invokelatest(recompile_invalid))
    println("SW specializations with invalid code of the image: ", invalid, ", compiled again: ", again, ", in ", round(t_again; digits = 2), " s")
    if get(ENV, "SW_COVER", "no") == "yes"
        t_cover = @elapsed cover()
        println("SW workload after the edit: ", round(t_cover; digits = 2), " s")
    end
    t_find = @elapsed ((methods_new, cis) = Base.invokelatest(new_code))
    seen = Set{Any}(c0)
    cis = Any[ci for ci in cis if !(ci in seen)]
    println("SW new methods ", length(methods_new), ", new code instances ", length(cis), ", found in ", round(t_find; digits = 2), " s")
    Base.invokelatest(append!, Base.invokelatest(getglobal, Changes, :METHODS), methods_new)
    # The names of the modules of the program whose meaning the session made or changed.
    BINDINGS = Base.invokelatest(getglobal, Changes, :BINDINGS)
    t_names = @elapsed for mod in (loaded(:GenLow), loaded(:GenMid), loaded(:GenApp)), name in Base.invokelatest(Base.unsorted_names, mod; all = true, imported = true)
        b = convert(Core.Binding, GlobalRef(mod, name))
        isdefined(b, :partitions) || continue
        p = b.partitions
        (in_image(p) || p.max_world != typemax(UInt)) && continue
        kind = Base.binding_kind(p)
        Base.is_defined_const_binding(kind) || continue
        push!(BINDINGS, (mod, name, Int(kind), p.restriction))
    end
    println("SW names to carry: ", length(BINDINGS), " ", [e[2] for e in BINDINGS][1:min(end, 6)], ", found in ", round(t_names * 1000; digits = 1), " ms")
    ccall(:jl_set_newly_inferred, Cvoid, (Any,), NEWLY)
    ccall(:jl_tag_newly_inferred_enable, Cvoid, ())
    for ci in cis
        ccall(:jl_push_newly_inferred, Cvoid, (Any,), ci)
    end
    ccall(:jl_tag_newly_inferred_disable, Cvoid, ())
    session && ccall(:jl_set_session_methods, Cvoid, (Any,), Base.invokelatest(getglobal, Changes, :METHODS))
    println("SW the write starts ", round(time() - T0; digits = 2), " s after the process start")
    flush(stdout)
    set_option!(:incremental, 1)
    set_option!(:outputo, OUT_O)
    set_option!(:outputji, OUT_JI)
    exit(0)    # the exit of Julia closes its listeners and writes the output
end
main()
