# The shape of Julia source, from its syntax trees alone: the kinds of the top-level
# forms, the methods of each function name, the closures, the macro uses, and the graph
# of the packages. No package is loaded. The same counts for a real project and for the
# generated project say how far the generated one is from real code.
#
#   julia bench/shape.jl PACKAGES_FOLDER SOURCE_FOLDER...
#
# PACKAGES_FOLDER holds one folder with a Project.toml for each package. A method is
# counted by the last part of its function name.

import TOML

const DEFINITION_MACROS = Set(["@inline", "@noinline", "@generated", "@propagate_inbounds", "@assume_effects",
                               "@constprop", "@nospecializeinfer"])

read_macro_name(name::Symbol) = String(name)
read_macro_name(name::GlobalRef) = String(name.name)
read_macro_name(name::QuoteNode) = read_macro_name(name.value)
read_macro_name(name::Expr) = name.head === :. ? read_macro_name(name.args[end]) : "?"
read_macro_name(name) = "?"

function strip_signature(signature)
    while signature isa Expr
        if signature.head === :where
            signature = signature.args[1]
        elseif signature.head === :(::) && length(signature.args) == 2 && signature.args[1] isa Expr &&
               signature.args[1].head in (:call, :where)
            signature = signature.args[1]
        else
            break
        end
    end
    return signature
end

function is_method_definition(form)
    form isa Expr || return false
    (form.head === :function && length(form.args) == 2) || form.head === :(=) || return false
    signature = strip_signature(form.args[1])
    return signature isa Expr && signature.head === :call
end

function read_function_name(call::Expr)
    name = call.args[1]
    while name isa Expr && name.head === :curly
        name = name.args[1]
    end
    name isa Symbol && return String(name)
    name isa Expr && name.head === :. && return read_macro_name(name)
    return "(callable object)"
end

mutable struct Shape
    files::Int
    lines::Int
    bytes::Int
    forms::Int
    documented::Int
    generated::Int
    keyword_methods::Int
    all_functions::Int
    arrows::Int
    generators::Int
    kinds::Dict{String, Int}
    methods::Dict{String, Int}
    top_macros::Dict{String, Int}
    macros::Dict{String, Int}
end
Shape() = Shape(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, Dict(), Dict(), Dict(), Dict())

add!(table, key) = (table[key] = get(table, key, 0) + 1)

function walk!(shape::Shape, node)
    node isa Expr || return
    if node.head === :->
        shape.arrows += 1
    elseif node.head === :generator
        shape.generators += 1
    elseif is_method_definition(node) || (node.head === :function && length(node.args) == 2)
        shape.all_functions += 1
    elseif node.head === :macrocall
        name = read_macro_name(node.args[1])
        name == "@doc" || add!(shape.macros, name)
    end
    foreach(argument -> walk!(shape, argument), node.args)
end

function classify!(shape::Shape, form)
    form isa LineNumberNode && return
    if form isa Expr && form.head in (:toplevel, :block)
        foreach(argument -> classify!(shape, argument), form.args)
        return
    end
    if form isa Expr && form.head === :module
        add!(shape.kinds, "module")
        classify!(shape, form.args[3])
        return
    end
    shape.forms += 1
    walk!(shape, form)
    generated = false
    while form isa Expr && form.head === :macrocall
        name = read_macro_name(form.args[1])
        if name == "@doc" && length(form.args) >= 4
            shape.documented += 1
            form = form.args[4]
        elseif name in DEFINITION_MACROS
            generated |= name == "@generated"
            form = form.args[end]
        else
            break
        end
    end
    if form isa Expr && form.head === :module
        shape.forms -= 1
        add!(shape.kinds, "module")
        classify!(shape, form.args[3])
        return
    end
    kind = if !(form isa Expr)
        "other"
    elseif is_method_definition(form)
        call = strip_signature(form.args[1])
        add!(shape.methods, read_function_name(call))
        any(argument -> argument isa Expr && argument.head === :parameters, call.args) && (shape.keyword_methods += 1)
        generated && (shape.generated += 1)
        "method"
    elseif form.head === :function
        "function with no method"
    elseif form.head === :struct
        "struct"
    elseif form.head in (:abstract, :primitive)
        "abstract or primitive type"
    elseif form.head === :macro
        "macro definition"
    elseif form.head === :const
        inner = form.args[1]
        inner isa Expr && inner.head === :(=) && inner.args[2] isa Expr ? "constant that code computes" : "constant with a literal"
    elseif form.head === :global
        "global"
    elseif form.head === :(=)
        "assignment"
    elseif form.head in (:export, :public)
        "export"
    elseif form.head in (:using, :import)
        "using or import"
    elseif form.head === :call && form.args[1] === :include
        "include"
    elseif form.head === :call
        "call"
    elseif form.head === :macrocall
        add!(shape.top_macros, read_macro_name(form.args[1]))
        "macro call"
    elseif form.head in (:for, :while, :if, :let, :try)
        "loop or condition"
    else
        String(form.head)
    end
    add!(shape.kinds, kind)
end

function read_shape(folders)
    shape = Shape()
    for folder in folders, (root, _, files) in walkdir(folder), file in files
        endswith(file, ".jl") || continue
        text = read(joinpath(root, file), String)
        shape.files += 1
        shape.lines += count(==('\n'), text)
        shape.bytes += sizeof(text)
        classify!(shape, Meta.parseall(text; filename = file))
    end
    return shape
end

function print_top(io, title, table, limit)
    println(io, title)
    for (key, value) in first(sort!(collect(table); by = pair -> (-pair.second, pair.first)), limit)
        println(io, "    ", rpad(key, 34), value)
    end
end

# The graph of the packages of `folder`: for each package its direct dependencies inside
# the set, the length of the longest chain of packages that ends at it (1 for a package
# with no dependency in the set), and each package below it.
function read_package_graph(folder)
    deps = Dict{String, Vector{String}}()
    for name in readdir(folder)
        file = joinpath(folder, name, "Project.toml")
        isfile(file) || continue
        project = TOML.parsefile(file)
        deps[get(project, "name", name)] = collect(keys(get(project, "deps", Dict())))
    end
    names = Set(keys(deps))
    foreach(list -> filter!(in(names), list), values(deps))
    depth = Dict{String, Int}()
    below = Dict{String, Set{String}}()
    function visit(name)
        haskey(depth, name) && return
        depth[name] = 1
        below[name] = Set{String}()
        for dep in deps[name]
            visit(dep)
            depth[name] = max(depth[name], depth[dep] + 1)
            push!(below[name], dep)
            union!(below[name], below[dep])
        end
    end
    foreach(visit, names)
    return (; deps, depth, below)
end

function print_packages(io, folder)
    graph = read_package_graph(folder)
    names = keys(graph.deps)
    users = Dict(name => count(other -> name in graph.below[other], names) for name in names)
    tests = count(endswith("Test"), names)
    println(io, "packages: ", length(names), " (", tests, " with a name that ends in Test)")
    println(io, "the longest chain of packages: ", maximum(values(graph.depth)))
    println(io, "direct deps of a package inside the set, mean: ",
            round(sum(length, values(graph.deps)) / length(graph.deps); digits = 1))
    print_top(io, "packages by the count of packages above them:", users, 6)
end

function main(arguments)
    shape = read_shape(arguments[2:end])
    io = stdout
    println(io, "files ", shape.files, ", lines ", shape.lines, ", bytes ", shape.bytes)
    println(io, "top-level forms ", shape.forms, ", with a docstring ", shape.documented)
    print_top(io, "kinds of top-level form:", shape.kinds, 30)
    counts = collect(values(shape.methods))
    println(io, "top-level methods ", sum(counts), " of ", length(counts), " function names")
    println(io, "    names with 1 method ", count(==(1), counts), ", 2 to 9 ", count(n -> 2 <= n <= 9, counts),
            ", 10 to 99 ", count(n -> 10 <= n <= 99, counts), ", 100 or more ", count(>=(100), counts))
    print_top(io, "function names with the most methods:", shape.methods, 10)
    println(io, "methods with keyword arguments ", shape.keyword_methods, ", generated ", shape.generated)
    println(io, "functions inside a form ", shape.all_functions - sum(counts), ", arrow functions ", shape.arrows,
            ", generators ", shape.generators)
    print_top(io, "macro calls as a top-level form:", shape.top_macros, 12)
    print_top(io, "all macro calls:", shape.macros, 14)
    print_packages(io, arguments[1])
end

abspath(PROGRAM_FILE) == (@__FILE__) && main(ARGS)
