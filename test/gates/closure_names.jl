# A probe: which name does Julia give a closure when its expression is evaluated again in the same process?
# It prints the names; it checks nothing. See section 11.5 of documentation/design/architecture.md.
module M end
closure_of(f, args...) = [string(t) for t in Base.uncompressed_ast(only(methods(f))).code if false]
inner_type(f) = begin
    # the type of the closure that the method of f makes: found in its lowered code
    ci = Base.uncompressed_ast(only(methods(f)))
    names = String[]
    for st in ci.code
        s = string(st)
        for m in eachmatch(r"var\"#[^\"]+\"", s)
            push!(names, m.match)
        end
    end
    unique(names)
end
ex_fun = :(f(v) = map(x -> x + 1, v))
ex_top = :(const A = map(x -> x + 2, [1, 2]))
top_names() = sort!([string(n) for n in names(M; all = true) if occursin(r"^#\d+", string(n))])
for round_ in 1:3
    Core.eval(M, ex_fun)
    println("NAMES evaluation ", round_, " of `f(v) = map(x -> x + 1, v)`: the closure is ", Base.invokelatest(inner_type, Base.invokelatest(getglobal, M, :f)))
end
for round_ in 1:3
    before = top_names()
    Core.eval(M, :(B = map(x -> x + 2, [1, 2])))
    println("NAMES evaluation ", round_, " of the top-level `B = map(x -> x + 2, [1, 2])`: new names ", setdiff(top_names(), before))
end
println("NAMES counter of the module now (the call takes one number): ", ccall(:jl_module_next_counter, UInt32, (Any,), M))
