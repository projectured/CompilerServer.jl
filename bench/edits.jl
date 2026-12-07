# The edits of the generated project of `generate.jl`. An edit is a function that
# changes a model. It names no text of a file: the files follow from the model, so
# an edit applies to each seed and size, edits go one on top of the other, and the
# project of each step is a valid program whose tests know their values.
#
# An edit has a name, a kind and a function. The kind is the kind of the change that
# a count of a history gives (`history_mix.jl`), such as "method: changed". The
# function takes the model and a source of choices: with `nothing` it takes the
# first place that fits, which is a place in the first unit of the low package or of
# the first middle package; with random numbers it takes any place that fits.
#
# `gen_apply_edit!` applies an edit by its name to the project of a folder, and
# answers a function that takes it back. The description of the folder lists the
# edits that its files hold.

@isdefined(gen_model) || include(joinpath(@__DIR__, "generate.jl"))
@isdefined(gen_read_description) || include(joinpath(@__DIR__, "description.jl"))

# ── The places of a model ───────────────────────────────────────────────────

struct GenPlace
    package::GenPackage
    file::GenFile
    form::GenForm
end

gen_package(model::GenModel, name::String) = only(package for package in model.packages if package.name == name)
gen_low(model::GenModel) = first(model.packages)
gen_middle(model::GenModel) = model.packages[2]
gen_first_part(model::GenModel) = first(package for package in model.packages if package.role === :part)

# Each place of the model whose form has one of `shapes`, in a package that `fits`.
gen_all_places(model::GenModel, shapes; fits = package -> true) =
    GenPlace[GenPlace(package, file, form) for package in model.packages if fits(package)
             for file in package.files for form in file.forms if form.shape in shapes]

# The places where an edit can take place: when the model has a focus and a place
# is in a file of the focus, only these places count. What follows from an edit
# takes each place of the model (`gen_all_places`).
function gen_places(model::GenModel, shapes; fits = package -> true)
    places = gen_all_places(model, shapes; fits)
    focused = [place for place in places if place.file.name in model.builder.focus]
    return isempty(focused) ? places : focused
end

# One of `items`: the first one with no source of choices, and else a random one.
gen_choose(random::Nothing, items) = first(items)
gen_choose(random::GenRandom, items) = gen_pick!(random, items)

gen_first_unit(package::GenPackage) = first(package.units)
# The unit whose file holds the place: the unit of the number in the name of the
# file, and the first unit for another file.
function gen_unit_of(place::GenPlace)
    found = match(r"^(?:unit|tree)(\d+)", place.file.name)
    found === nothing && return gen_first_unit(place.package)
    number = parse(Int, found.captures[1])
    index = findfirst(unit -> unit.number == number, place.package.units)
    return index === nothing ? gen_first_unit(place.package) : place.package.units[index]
end

# The file of the package that gets a new definition: the second file of a unit,
# and with no source of choices the one of the first unit.
function gen_new_file(model::GenModel, random, package::GenPackage)
    files = [file for file in package.files[2:end] if startswith(file.name, "tree")]
    focused = [file for file in files if file.name in model.builder.focus]
    return gen_choose(random, isempty(focused) ? files : focused)
end

# The next number of a definition that an edit adds.
function gen_next_added!(model::GenModel)
    number = model.builder.next_added
    model.builder.next_added += 1
    return number
end

# Add a call to the workload and to the tests of a unit.
function gen_add_call!(unit::GenUnit, call::GenExpr)
    push!(unit.calls, call)
    push!(unit.checks, call)
    return unit
end

# ── What a change of the model must keep ────────────────────────────────────

# Take each call out of the units that the model can not give a value any more.
function gen_prune!(model::GenModel)
    index = gen_index(model)
    works(call) = try
        gen_value(index, call)
        true
    catch
        false
    end
    for package in model.packages, unit in package.units
        filter!(works, unit.calls)
        filter!(works, unit.checks)
        filter!(works, unit.session_calls)
    end
    return model
end

# Give each form that names the function `removed` as a callee another callee: a
# function that existed before `removed` and that the package of the form can
# use. Take `removed` out of the functions that a later unit can use.
function gen_retarget!(model::GenModel, removed::String, random)
    functions = model.builder.functions
    place = findfirst(item -> first(item) == removed, functions)
    place === nothing && return model
    for package in model.packages, file in package.files, form in file.forms, key in (:callee, :second)
        haskey(form.params, key) && gen_qualify(package.name, form.params[key]) == removed || continue
        usable = [name for (name, owner) in functions[1:place - 1] if owner == package.name || owner in package.deps]
        isempty(usable) && error("no function can take the place of $removed in $(package.name)")
        form.params[key] = gen_choose(random, usable)
    end
    deleteat!(functions, place)
    return model
end

# The names that the package defines, as a line of names writes them.
function gen_defined_names(package::GenPackage)
    names = Set{String}()
    for file in package.files, form in file.forms
        form.shape in (:export_names, :using_names, :import_names, :using_module, :using_alias, :import, :include) && continue
        haskey(form.params, :owner) && continue
        push!(names, form.shape === :node_macro ? string("@", form.name) : form.name)
        form.shape === :loop_functions && union!(names, (name for (name, _) in form.params[:functions]))
    end
    return names
end

# Take each name that its package does not define any more out of each `export`,
# `using` and `import` line, and take a line with no name left out of its file.
function gen_clean_names!(model::GenModel)
    defined = Dict(package.name => gen_defined_names(package) for package in model.packages)
    for package in model.packages, file in package.files
        for form in file.forms
            if form.shape === :export_names
                filter!(in(defined[package.name]), form.params[:names])
            elseif form.shape in (:using_names, :import_names)
                filter!(in(defined[form.name]), form.params[:names])
            end
        end
        filter!(form -> !(form.shape in (:export_names, :using_names, :import_names) && isempty(form.params[:names])), file.forms)
    end
    return model
end

# Take the forms of `places` out of the model, with what follows from it: a type by
# the macro leaves each tree and takes its methods of the wide functions with it, a
# function leaves each caller, and each line of names and each call follows.
function gen_drop!(model::GenModel, places::Vector{GenPlace}, random)
    dropped = Base.IdSet{GenForm}()
    foreach(place -> push!(dropped, place.form), places)
    for place in places
        place.form.shape === :node || continue
        type = string(place.package.name, ".", place.form.name)
        for other in gen_all_places(model, (:weight_method, :render_method); fits = package -> package === place.package)
            other.form.params[:on] == place.form.name && push!(dropped, other.form)
        end
        for tree in gen_all_places(model, (:tree,))
            filter!(part -> first(part) != type, tree.form.params[:parts])
        end
        filter!(item -> first(item) != type, model.builder.nodes)
    end
    removed = String[]
    for package in model.packages, file in package.files, form in file.forms
        form in dropped && !haskey(form.params, :owner) && push!(removed, string(package.name, ".", form.name))
    end
    for package in model.packages, file in package.files
        filter!(form -> !(form in dropped), file.forms)
    end
    defined = Dict(package.name => gen_defined_names(package) for package in model.packages)
    for name in unique(removed)
        owner, short = String.(split(name, '.'))
        short in defined[owner] || gen_retarget!(model, name, random)
    end
    gen_clean_names!(model)
    return gen_prune!(model)
end

# ── The kinds of edit ───────────────────────────────────────────────────────

# A new body: the constant of the form gets its next value.
function gen_change_body!(form::GenForm)
    form.params[:k] = form.params[:k] == 9 ? 2 : form.params[:k] + 1
    return form
end

gen_in(package::GenPackage) = other -> other === package

# The body of a leaf function of the application gets a string that no other
# place of the project holds, or a longer one. The application defines the
# function after its loops: a build that evaluates a loop again defines the
# method after the loop.
function gen_edit_body_text!(model, random; fits = gen_in(last(model.packages)))
    form = gen_choose(random, gen_places(model, (:leaf,); fits)).form
    form.params[:text] = string(get(form.params, :text, string("the text of ", form.name)), " and more")
    return model
end

# The body of a function of one of `shapes` changes.
gen_edit_body!(model, random, shapes; fits = gen_in(gen_low(model))) =
    gen_change_body!(gen_choose(random, gen_places(model, shapes; fits)).form)

# A new function of the package, with a call of it. Answer its name with the
# package name.
function gen_edit_new_function!(model, random; package = gen_low(model), doc = "", exported = false)
    number = gen_next_added!(model)
    file = gen_new_file(model, random, package)
    place = GenPlace(package, file, GenForm(:leaf, "added$number"; gap = true, doc, k = gen_choose(random, 2:9)))
    exported && push!(file.forms, GenForm(:export_names, "export"; gap = true, names = ["added$number"]))
    push!(file.forms, place.form)
    gen_add_call!(gen_unit_of(place), gen_call(package.name, "added$number", 3))
    name = string(package.name, ".added", number)
    push!(model.builder.functions, (name, package.name))
    return name
end

# A method of a function of a package below for a text, in a package that depends
# on it, with a call of it. A function gets one such method at most.
function gen_edit_string_method!(model, random; package = gen_middle(model), target = nothing)
    if target === nothing
        taken = Set((place.form.params[:owner], place.form.name) for place in gen_all_places(model, (:string_method,)))
        usable = [place for place in gen_places(model, (:leaf,); fits = other -> other.name in package.deps)
                  if !haskey(place.form.params, :annotation) && !((place.package.name, place.form.name) in taken)]
        chosen = gen_choose(random, usable)
        target = string(chosen.package.name, ".", chosen.form.name)
    end
    owner, name = String.(split(target, '.'))
    file = gen_new_file(model, random, package)
    push!(file.forms, GenForm(:string_method, name; gap = true, owner))
    gen_add_call!(gen_unit_of(GenPlace(package, file, last(file.forms))), gen_call(owner, name, "ab"))
    return target
end

# A function of a middle package that calls `callee` two times. With `called`, the
# workload and the tests call it. With no call, no build compiles it: a program
# that calls it compiles it and asks its module for the names that it reads.
function gen_edit_reader!(model, random, callee::String; package = gen_middle(model), called::Bool = true)
    number = gen_next_added!(model)
    file = gen_new_file(model, random, package)
    push!(file.forms, GenForm(:caller_sum, "probe$number"; gap = true, callee, second = callee))
    called && gen_add_call!(gen_unit_of(GenPlace(package, file, last(file.forms))), gen_call(package.name, "probe$number", 2))
    return model
end

# The function of the first middle package that calls into the package below gets
# `callee` as its first callee.
function gen_edit_use!(model, random, callee::String; package = gen_middle(model))
    gen_choose(random, gen_places(model, (:usebelow,); fits = gen_in(package))).form.params[:callee] = callee
    return model
end

# A file of a package gets another name, and the line that includes it follows.
function gen_edit_rename_file!(model, random; package = gen_middle(model))
    file = gen_choose(random, [file for file in package.files[2:end] if !endswith(file.name, "_renamed.jl")])
    renamed = replace(file.name, r"\.jl$" => "_renamed.jl")
    for place in gen_places(model, (:include,); fits = gen_in(package))
        place.form.name == file.name && (place.form.name = renamed)
    end
    file.name = renamed
    return model
end

# A function leaves, and each caller gets another callee.
function gen_edit_remove_function!(model, random; fits = gen_in(gen_low(model)))
    place = gen_choose(random, gen_places(model, (:caller_sum, :caller_chain, :caller_kw, :table_reader, :constant_reader); fits))
    return gen_drop!(model, [place], random)
end

# A new type by the macro, with its method of a wide function and two calls.
function gen_edit_new_node!(model, random; package = gen_low(model))
    number = gen_next_added!(model)
    file = gen_new_file(model, random, package)
    type = "Added$number"
    push!(file.forms, GenForm(:node, type; gap = true, code = gen_choose(random, 1:9), doc = "A node that an edit adds."),
          GenForm(:weight_method, "weight"; owner = "GenLow", on = type, k = gen_choose(random, 2:9),
                  callee = first(first(model.builder.functions)), qualified = true))
    unit = gen_unit_of(GenPlace(package, file, last(file.forms)))
    gen_add_call!(unit, gen_call("GenLow", "kind", gen_call(package.name, type, 1)))
    gen_add_call!(unit, gen_call("GenLow", "weight", gen_call(package.name, type, 2)))
    push!(model.builder.nodes, (string(package.name, ".", type), package.name))
    return model
end

# A type by the macro leaves, with its methods and its places in the trees.
function gen_edit_remove_node!(model, random; fits = gen_in(gen_low(model)))
    place = gen_choose(random, [place for place in gen_places(model, (:node,); fits) if !startswith(place.form.name, "Alpha")])
    return gen_drop!(model, [place], random)
end

# A new type with a function of it and a call.
function gen_edit_new_type!(model, random; package = gen_low(model))
    number = gen_next_added!(model)
    file = gen_new_file(model, random, package)
    push!(file.forms, GenForm(:plain_struct, "Extra$number"; gap = true, field_type = "Int"),
          GenForm(:plain_measure, "measure$number"; on = "Extra$number", k = gen_choose(random, 2:9)))
    gen_add_call!(gen_unit_of(GenPlace(package, file, last(file.forms))),
                  gen_call(package.name, "measure$number", gen_call(package.name, "Extra$number", 3)))
    return model
end

# The type of a field of a type changes.
function gen_edit_change_type!(model, random; fits = gen_in(gen_low(model)))
    usable = [place for place in gen_places(model, (:counter_struct, :plain_struct); fits) if place.form.params[:field_type] == "Int"]
    gen_choose(random, usable).form.params[:field_type] = "Int32"
    return model
end

# A type leaves: a type of a package that extends a function of a package below,
# with the methods that name it.
function gen_edit_remove_type!(model, random; fits = gen_in(gen_middle(model)))
    place = gen_choose(random, gen_places(model, (:thing_struct,); fits))
    named = [other for other in gen_places(model, (:extend_boxsum, :extend_pick, :usebelow); fits = gen_in(place.package))
             if get(other.form.params, :on, get(other.form.params, :type, "")) == place.form.name]
    return gen_drop!(model, [place; named], random)
end

# A new constant with a function that reads it and a call.
function gen_edit_new_constant!(model, random; package = gen_low(model))
    number = gen_next_added!(model)
    file = gen_new_file(model, random, package)
    push!(file.forms, GenForm(:number_constant, "EXTRA$number"; gap = true, k = gen_choose(random, 2:9)),
          GenForm(:constant_reader, "extra$number"; constant = "EXTRA$number"))
    gen_add_call!(gen_unit_of(GenPlace(package, file, last(file.forms))), gen_call(package.name, "extra$number", 3))
    return model
end

# The value of a constant changes.
function gen_edit_change_constant!(model, random; fits = gen_in(gen_low(model)))
    form = gen_choose(random, gen_places(model, (:table, :number_constant); fits)).form
    form.shape === :table ? (form.params[:a] = get(form.params, :a, form.params[:k]) + 90) : gen_change_body!(form)
    return model
end

# A constant leaves, with the function that reads it.
function gen_edit_remove_constant!(model, random; fits = gen_in(gen_low(model)))
    place = gen_choose(random, gen_places(model, (:seen_table, :number_constant); fits))
    readers = [other for other in gen_places(model, (:seen, :constant_reader); fits = gen_in(place.package))
               if get(other.form.params, :table, get(other.form.params, :constant, "")) == place.form.name]
    return gen_drop!(model, [place; readers], random)
end

# A new line that exports a function of the package.
function gen_edit_new_export!(model, random; package = gen_low(model))
    place = gen_choose(random, gen_places(model, (:lookup, :poly, :apply, :mapsum); fits = gen_in(package)))
    push!(place.file.forms, GenForm(:export_names, "export"; gap = true, names = [place.form.name]))
    return model
end

# A line of names gets one more name, or loses its last name.
function gen_edit_change_names!(model, random, shape::Symbol; package = gen_low(model))
    place = gen_choose(random, gen_places(model, (shape,); fits = gen_in(package)))
    names = place.form.params[:names]
    if length(names) > 1
        pop!(names)
    else
        owner = shape === :export_names ? package : gen_package(model, place.form.name)
        push!(names, gen_choose(random, gen_places(model, (:inl, :deep_top, :lookup); fits = gen_in(owner))).form.name)
    end
    return model
end

# A line of names gets one more name: a name of the package for an `export` line,
# and a name of the package of the line for a `using` line.
function gen_edit_add_name!(model, random, shape::Symbol; package = gen_low(model))
    place = gen_choose(random, gen_places(model, (shape,); fits = gen_in(package)))
    owner = shape === :export_names ? package : gen_package(model, place.form.name)
    usable = [other.form.name for other in gen_places(model, (:inl, :deep_top, :lookup, :poly, :mapsum, :apply); fits = gen_in(owner))
              if !(other.form.name in place.form.params[:names])]
    push!(place.form.params[:names], gen_choose(random, usable))
    return model
end

# A line of names with more than one name loses its last name.
function gen_edit_remove_name!(model, random, shape::Symbol; package = gen_low(model))
    place = gen_choose(random, [place for place in gen_places(model, (shape,); fits = gen_in(package)) if length(place.form.params[:names]) > 1])
    pop!(place.form.params[:names])
    return model
end

# A line of names leaves. The code that it let write a short name writes the name
# with its package then.
function gen_edit_remove_names!(model, random, shape::Symbol; package = gen_low(model))
    place = gen_choose(random, gen_places(model, (shape,); fits = gen_in(package)))
    filter!(form -> form !== place.form, place.file.forms)
    return model
end

# A new line that lets the code of a package write a name of a package below with
# no package name: a callee of the package that it writes with a package name.
function gen_edit_new_using!(model, random; package = gen_middle(model))
    gen_refresh!(model)
    written = unique(String[form.params[key] for file in package.files for form in file.forms for key in (:callee, :second)
                            if haskey(form.params, key) && occursin('.', form.params[key]) &&
                               gen_ref(package, form.params[key]) == form.params[key]])
    isempty(written) && (written = [first(first(model.builder.functions))])
    owner, short = String.(split(gen_choose(random, written), '.'))
    pushfirst!(gen_new_file(model, random, package).forms, GenForm(:using_names, owner; gap = true, names = [short]))
    return model
end

# A type of a unit gets its method of the second wide function.
function gen_edit_new_wide_method!(model, random; fits = gen_in(gen_low(model)))
    rendered = Set((place.package.name, place.form.params[:on]) for place in gen_all_places(model, (:render_method,)))
    place = gen_choose(random, [place for place in gen_places(model, (:node,); fits) if !((place.package.name, place.form.name) in rendered)])
    push!(place.file.forms, GenForm(:render_method, "render"; gap = true, owner = "GenLow", on = place.form.name, k = gen_choose(random, 2:9)))
    gen_add_call!(gen_unit_of(place), gen_call("GenLow", "render", gen_call(place.package.name, place.form.name, 2)))
    return model
end

# A method of a wide function leaves.
function gen_edit_remove_wide_method!(model, random; fits = gen_in(gen_low(model)))
    place = gen_choose(random, [place for place in gen_places(model, (:render_method,); fits) if startswith(place.form.params[:on], "Beta")])
    return gen_drop!(model, [place], random)
end

# A new file with two functions, and the line that includes it.
function gen_edit_new_file!(model, random; package = gen_low(model))
    number = gen_next_added!(model)
    callee = first(first(model.builder.functions))
    file = GenFile("extra$number.jl", [GenForm(:leaf, "extra$(number)a"; gap = true, k = gen_choose(random, 2:9),
                                               doc = "A function of a file that an edit adds."),
                                       GenForm(:caller_sum, "extra$(number)b"; callee, second = string(package.name, ".extra", number, "a"))])
    push!(package.files, file)
    main = first(package.files)
    insert!(main.forms, findlast(form -> form.shape === :include, main.forms) + 1, GenForm(:include, file.name))
    unit = gen_first_unit(package)
    gen_add_call!(unit, gen_call(package.name, "extra$(number)a", 3))
    gen_add_call!(unit, gen_call(package.name, "extra$(number)b", 2))
    append!(model.builder.functions, [(string(package.name, ".extra", number, "a"), package.name),
                                      (string(package.name, ".extra", number, "b"), package.name)])
    return model
end

# A file leaves: the second file of a unit of a package that is not its first unit,
# with the line that includes it and with what follows from each of its forms.
function gen_edit_remove_file!(model, random; package = gen_middle(model))
    file = gen_choose(random, reverse([file for file in package.files[2:end] if startswith(file.name, "tree")])[1:end - 1])
    filter!(form -> !(form.shape === :include && form.name == file.name), first(package.files).forms)
    places = [GenPlace(package, file, form) for form in file.forms]
    filter!(other -> other !== file, package.files)
    return gen_drop!(model, places, random)
end

# The loop at the top level of a module changes: one of its functions gets another
# factor.
function gen_edit_change_loop!(model, random; package = gen_low(model))
    form = gen_choose(random, gen_places(model, (:loop_functions,); fits = gen_in(package))).form
    name, factor = first(form.params[:functions])
    form.params[:functions][1] = (name, factor == 9 ? 2 : factor + 1)
    return model
end

# A new part package above the last one, which the application uses. It has two
# units: a new package starts small.
function gen_edit_new_package!(model, random)
    application = last(model.packages)
    parts = [package for package in model.packages if package.role === :part]
    name = "GenPart$(length(parts) + 1)"
    painters = only(gen_places(model, (:painters,))).form.params[:functions]
    trees = only(gen_places(model, (:forest,))).form.params[:trees]
    pop!(model.packages)
    gen_add_package!(model, length(model.packages) + 2, name, :part, ["GenLow", gen_middle(model).name, last(parts).name], painters, trees;
                     unit_count = 2)
    push!(model.packages, application)
    push!(application.deps, name)
    main = first(application.files)
    insert!(main.forms, findlast(form -> form.shape === :import, main.forms) + 1, GenForm(:import, name))
    return model
end

# A new function of the low package, and a function of the first middle package
# that uses it. `bring` is the line that brings the name to the middle package: a
# `using` of the name, the `using` of the whole module that the package has, or an
# `import` of the name with a new method by that name.
function gen_edit_brought!(model, random, bring::Symbol)
    name = gen_edit_new_function!(model, random; exported = bring !== :import)
    owner, short = String.(split(name, '.'))
    file = gen_new_file(model, random, gen_middle(model))
    bring === :using && push!(file.forms, GenForm(:using_names, owner; gap = true, names = [short]))
    if bring === :import
        push!(file.forms, GenForm(:import_names, owner; gap = true, names = [short]))
        gen_edit_string_method!(model, random; target = name)
    end
    gen_edit_use!(model, random, name)
    return gen_edit_reader!(model, random, name; called = false)
end

# A line that gives a function of the low package another name, and a function that
# reads a table through it. No call of the workload names the function.
function gen_edit_alias!(model, random)
    number = gen_next_added!(model)
    place = gen_choose(random, gen_places(model, (:lookup,); fits = gen_in(gen_low(model))))
    middle = gen_middle(model)
    file = gen_new_file(model, random, middle)
    push!(file.forms, GenForm(:using_alias, place.package.name; gap = true, name = place.form.name, alias = "low_lookup$number"),
          GenForm(:table_reader, "probe$number"; callee = string(place.package.name, ".", place.form.name)))
    return model
end

# A comment gets more text, or the first form of a file gets a comment of three
# lines, which moves the code below it.
function gen_edit_comment!(model, random, text::String; moves::Bool = false)
    low = gen_low(model)
    places = moves ? [GenPlace(low, file, first(file.forms)) for file in low.files[2:end]] : gen_places(model, (:inl,); fits = gen_in(low))
    form = gen_choose(random, places).form
    form.comment = moves ? string(text, isempty(form.comment) ? "" : "\n" * form.comment) : string(form.comment, text)
    return model
end

function gen_edit_doc!(model, random, change; fits = gen_in(gen_low(model)))
    documented = [place for place in gen_places(model, (:box_struct, :poly, :kw, :tree, :caller_sum, :leaf, :node); fits)
                  if !isempty(place.form.doc)]
    form = gen_choose(random, documented).form
    form.doc = change(form.doc)
    return model
end

function gen_edit_param!(model, random, shapes, key::Symbol, change; usable = form -> true, fits = gen_in(gen_low(model)))
    form = gen_choose(random, [place for place in gen_places(model, shapes; fits) if usable(place.form)]).form
    form.params[key] = change(get(form.params, key, nothing))
    return model
end

# ── The named edits ─────────────────────────────────────────────────────────

# The edits of the measurements: the name, the kind and the function of each one.
const GEN_EDITS = [
    "a comment" => ("comment", (model, random) -> gen_edit_comment!(model, random, " (an edited comment)")),
    "the body of a leaf function" => ("method: changed", (model, random) -> gen_edit_body!(model, random, (:leaf,))),
    "the body of a function that callers inline" => ("method: changed", (model, random) -> gen_edit_body!(model, random, (:inl,))),
    "the bottom of a chain of inlined functions" => ("method: changed", (model, random) -> gen_edit_body!(model, random, (:deep_bottom,))),
    "a new function" => ("method: new", (model, random) -> gen_edit_new_function!(model, random)),
    "a new method of a function of the package below" => ("method: new", (model, random) -> gen_edit_string_method!(model, random)),
    "the type of a field of a struct" => ("type: changed", (model, random) -> gen_edit_change_type!(model, random)),
    "the value of a constant" => ("constant: changed", (model, random) -> gen_edit_change_constant!(model, random)),
    "lines that move" => ("comment", (model, random) ->
        gen_edit_comment!(model, random, "# Three lines that move the code below.\n#\n#"; moves = true)),
    "a file with a new name" => ("file: new name", (model, random) -> gen_edit_rename_file!(model, random)),
]

# The edits of a docstring. The doc macro of Julia makes a hidden global at each
# evaluation of a documented definition, and a docstring is data of the store of
# its module, not code.
const GEN_DOC_EDITS = [
    "a new function with a docstring" => ("method: new", (model, random) ->
        gen_edit_new_function!(model, random; doc = "A function that the edit adds.")),
    "the text of a docstring" => ("docstring only", (model, random) -> gen_edit_doc!(model, random, doc -> string(doc, " The edit adds this sentence."))),
    "a docstring that leaves" => ("docstring only", (model, random) -> gen_edit_doc!(model, random, doc -> "")),
]

# An edit that changes code that the evaluation of one form runs.
const GEN_RECORD_EDITS = [
    "the body of a macro" => ("macro definition: changed", (model, random) ->
        gen_edit_param!(model, random, (:times_macro,), :plus, plus -> something(plus, 0) + 1)),
]

# The edits of `export`, `using` and `import`.
const GEN_NAME_EDITS = [
    "a new exported function, and a using of its name" => ("export, using or import: new", (model, random) -> gen_edit_brought!(model, random, :using)),
    "a new exported function, and a using of its module" => ("export, using or import: new", (model, random) -> gen_edit_brought!(model, random, :module)),
    "an import of a name, and a new method by that name" => ("export, using or import: new", (model, random) -> gen_edit_brought!(model, random, :import)),
    "a using of a name of the first build by another name, and a new reader" => ("export, using or import: new", gen_edit_alias!),
    "an export of a function of the first build" => ("export, using or import: new", (model, random) -> gen_edit_new_export!(model, random)),
]

# The edits that make a loop of the application write the data of a global when
# a build evaluates the loop again. A file of changes does not carry them.
const GEN_DATA_EDITS = [
    "an export of a function of the middle package of the first build" =>
        ("export, using or import: new", (model, random) -> gen_edit_new_export!(model, random; package = gen_middle(model))),
]

# The edits that make the definition of a method write the table of the global
# roots of the runtime: the definition adds each string of its body to the
# table. A file of changes carries them, also after a statement that a build
# evaluates again.
const GEN_ROOT_EDITS = [
    "the body of a leaf function of the application with a new text" =>
        ("method: changed", (model, random) -> gen_edit_body_text!(model, random)),
]

# The edits that take a name out of an export line of the first part package.
# The loops of the application show the names of that package again, and the
# package has no statement of its own that runs again. So a file of changes
# carries them.
const GEN_LEAVE_EDITS = [
    "an export line of a part package that loses a name" =>
        ("export, using or import: new", (model, random) -> gen_edit_remove_name!(model, random, :export_names; package = gen_first_part(model))),
    "an export line of a part package that leaves" =>
        ("export, using or import: removed", (model, random) -> gen_edit_remove_names!(model, random, :export_names; package = gen_first_part(model))),
]

# The kinds of edit that the lists above do not have.
const GEN_KIND_EDITS = [
    "a method that leaves, with a change of each caller" => ("method: removed", (model, random) -> gen_edit_remove_function!(model, random)),
    "a changed signature" => ("method: changed", (model, random) ->
        gen_edit_param!(model, random, (:inl,), :annotation, annotation -> "Number"; usable = form -> !haskey(form.params, :annotation))),
    "the body of a function with keyword arguments" => ("method: changed", (model, random) -> gen_edit_body!(model, random, (:kw, :caller_kw))),
    "the body of a function that holds a closure" => ("method: changed", (model, random) -> gen_edit_body!(model, random, (:mapsum, :adder, :apply))),
    "the body of a helper of the macro" => ("method: changed", (model, random) -> gen_edit_body!(model, random, (:node_code,))),
    "a new call of the macro" => ("macro call: new", (model, random) -> gen_edit_new_node!(model, random)),
    "a changed call of the macro" => ("macro call: changed", (model, random) ->
        gen_edit_param!(model, random, (:node,), :code, code -> code == 9 ? 1 : code + 1)),
    "a call of the macro that leaves" => ("macro call: removed", (model, random) -> gen_edit_remove_node!(model, random)),
    "a new type" => ("type: new", (model, random) -> gen_edit_new_type!(model, random)),
    "a type that leaves" => ("type: removed", (model, random) -> gen_edit_remove_type!(model, random)),
    "a new constant" => ("constant: new", (model, random) -> gen_edit_new_constant!(model, random)),
    "a constant that leaves" => ("constant: removed", (model, random) -> gen_edit_remove_constant!(model, random)),
    "a changed export line" => ("export, using or import: new", (model, random) -> gen_edit_change_names!(model, random, :export_names)),
    "an export line that leaves" => ("export, using or import: removed", (model, random) -> gen_edit_remove_names!(model, random, :export_names)),
    "a new using line" => ("export, using or import: new", (model, random) -> gen_edit_new_using!(model, random)),
    "a changed using line" => ("export, using or import: new", (model, random) ->
        gen_edit_change_names!(model, random, :using_names; package = gen_middle(model))),
    "a using line that leaves" => ("export, using or import: removed", (model, random) ->
        gen_edit_remove_names!(model, random, :using_names; package = gen_middle(model))),
    "an import line that leaves" => ("export, using or import: removed", (model, random) ->
        gen_edit_remove_names!(model, random, :import_names; package = gen_middle(model))),
    "a new method of a wide function" => ("method: new", (model, random) -> gen_edit_new_wide_method!(model, random)),
    "a method of a wide function that leaves" => ("method: removed", (model, random) -> gen_edit_remove_wide_method!(model, random)),
    "a new file with its include line" => ("file: new", (model, random) -> gen_edit_new_file!(model, random)),
    "a file that leaves" => ("file: removed", (model, random) -> gen_edit_remove_file!(model, random)),
    "a changed loop at the top level" => ("code that runs: changed", (model, random) -> gen_edit_change_loop!(model, random)),
    "a new part package" => ("file: new", (model, random) -> gen_edit_new_package!(model, random)),
]

gen_all_edits() = vcat(GEN_EDITS, GEN_DOC_EDITS, GEN_RECORD_EDITS, GEN_NAME_EDITS, GEN_DATA_EDITS, GEN_ROOT_EDITS, GEN_LEAVE_EDITS,
                       GEN_KIND_EDITS)

# Apply the edit `name` to the model, at the first place that fits, and note its
# name in the model.
function gen_edit!(model::GenModel, name::String)
    kind, edit! = Dict{String, Any}(gen_all_edits())[name]
    edit!(model, nothing)
    push!(model.edits, name)
    return model
end

# The model of the project of `folder`: the model of its seed and size with each
# edit that its description lists.
function gen_read_model(folder::String)
    description = TOML.parsefile(joinpath(folder, "description.toml"))
    description["history"] == 0 || error("the project of $folder holds the commits of a history: `gen_history_model` of `history.jl` gives its model")
    model = gen_model(; seed = description["seed"], size = Symbol(description["size"]))
    foreach(name -> gen_edit!(model, name), description["edits"])
    return model
end

# Apply the edit `name` to the project in `folder`, and answer a function that
# takes it back. An edit must change a file of the sources.
function gen_apply_edit!(folder::String, name::String)
    model = gen_edit!(gen_read_model(folder), name)
    before = gen_sync!(folder, model)
    any(path -> occursin("/src/", path) && !occursin("Test/", path), keys(before)) || error("the edit \"$name\" changes no source file")
    return () -> gen_restore!(folder, before)
end
