# The edits of the measurements (Step 12 of the plan), for the generated project
# of `generate.jl`. Each edit is a rule on the text of one file, so it applies to
# each seed: the name, the file inside the project, and a function from the old
# text to the new one. `gen_apply_edit!` applies one, and answers a function that
# takes it back.

const GEN_EDITS = [
    "a comment" => ("GenLow/src/part2.jl",
        text -> replace(text, "# Generated: package GenLow, file 2" => "# Generated: package GenLow, file 2 (an edited comment)"; count = 1)),
    "the body of a leaf function" => ("GenLow/src/part1.jl",
        text -> replace(text, r"(leaf1\(x\) = x \* \d+) \+ 1" => s"\1 + 2"; count = 1)),
    "the body of a function that callers inline" => ("GenLow/src/part1.jl",
        text -> replace(text, r"(inl1\(x\) = x \+ \d+)\n" => s"\1 + 1\n"; count = 1)),
    "the bottom of a chain of inlined functions" => ("GenLow/src/part1.jl",
        text -> replace(text, r"(deepA1\(x\) = x \+ \d+)\n" => s"\1 + 1\n"; count = 1)),
    "a new function" => ("GenLow/src/part3.jl",
        text -> text * "\nadded_function(x) = 2x\n"),
    "a new method of a function of the package below" => ("GenMid/src/part3.jl",
        text -> text * "\nGenLow.leaf1(x::AbstractString) = length(x)\n"),
    # The constructor of a struct with no parameters converts its arguments.
    "the type of a field of a struct" => ("GenLow/src/part1.jl",
        text -> replace(text, r"(mutable struct Counter1\n    n::)Int\n" => s"\1Int32\n"; count = 1)),
    "the value of a constant" => ("GenLow/src/part3.jl",
        text -> replace(text, r"(const TABLE1 = Dict\(:a => )\d+" => s"\g<1>99"; count = 1)),
    "lines that move" => ("GenLow/src/part1.jl",
        text -> replace(text, "\n\n" => "\n\n# Three lines that move the code below.\n#\n#\n\n"; count = 1)),
    "a file with a new name" => ("GenMid/src/part2.jl", nothing),
]

# The edits that only the gate of the file of changes runs
# (`test/gates/changes.jl`): the harness does not measure them. The doc macro of
# Julia makes a hidden global at each evaluation of a documented definition, and
# a docstring is data of the store of its module, not code.
const GEN_DOC_EDITS = [
    "a new function with a docstring" => ("GenLow/src/part3.jl",
        text -> text * "\n\"A function that the edit adds.\"\nadded_documented(x) = 3x\n"),
    "the text of a docstring" => ("GenLow/src/part1.jl",
        text -> replace(text, "A box of unit 1 of" => "An edited box of unit 1 of"; count = 1)),
    "a docstring that leaves" => ("GenLow/src/part1.jl",
        text -> replace(text, r"\"\"\"\n    Box1\{T\}\n\nA box of unit 1 of \w+\.\n\"\"\"\n" => ""; count = 1)),
]

# An edit that only the gate of the file of changes runs, for the record of
# what each form used (`src/record.jl`): the edit changes code that the
# evaluation of one form runs. The trial evaluates that form and spares the
# others.
const GEN_RECORD_EDITS = [
    "the body of a macro" => ("GenLow/src/part3.jl",
        text -> replace(text, r"(macro times1\(ex\)\n    return :\(\$\(esc\(ex\)\) \* \d+)\)" => s"\1 + 1)"; count = 1)),
]

# The edits of `export`, `using` and `import` that only the gate of the file
# of changes runs. Each one is a list of rules, one for each file. The
# packages of the generated project name each other with the module name
# (`import GenLow`), and each package binds the same names, so the edits add
# names of their own. The body of `usebelow1`, which the workload calls, gets
# a call by the short name: the checksum of the program shows how that name
# resolves in code of the file. A new function `probe_reader` reads the name
# too, and no build compiles it: the gate calls it in the program, which then
# compiles it and asks the module for the name.
const GEN_NAME_CALL = "usebelow1(x) = GenLow.twice1(x) +"
const GEN_NAME_EDITS = [
    "a new exported function, and a using of its name" => [
        ("GenLow/src/part3.jl", text -> text * "\nexport added_exported\nadded_exported(x) = 5x\n"),
        ("GenMid/src/part3.jl", text -> replace(text, GEN_NAME_CALL => "usebelow1(x) = added_exported(x) + GenLow.twice1(x) +"; count = 1) *
                                        "\nusing GenLow: added_exported\nprobe_reader(x) = added_exported(x) + 1\n")],
    "a new exported function, and a using of its module" => [
        ("GenLow/src/part3.jl", text -> text * "\nexport added_exported\nadded_exported(x) = 5x\n"),
        ("GenMid/src/GenMid.jl", text -> replace(text, "import GenLow\n" => "import GenLow\nusing GenLow\n"; count = 1)),
        ("GenMid/src/part3.jl", text -> replace(text, GEN_NAME_CALL => "usebelow1(x) = added_exported(x) + GenLow.twice1(x) +"; count = 1) *
                                        "\nprobe_reader(x) = added_exported(x) + 1\n")],
    "an import of a name, and a new method by that name" => [
        ("GenLow/src/part3.jl", text -> text * "\nadded_imported(x) = 7x\n"),
        ("GenMid/src/part3.jl", text -> replace(text, GEN_NAME_CALL => "usebelow1(x) = added_imported(x) + added_imported(\"ab\") + GenLow.twice1(x) +"; count = 1) *
                                        "\nimport GenLow: added_imported\nadded_imported(x::AbstractString) = length(x)\n" *
                                        "probe_reader(x) = added_imported(x) + 1\n")],
    "a using of a name of the first build by another name, and a new reader" => [
        ("GenMid/src/part3.jl", text -> text * "\nusing GenLow: lookup1 as low_lookup\nprobe_reader(x) = low_lookup(:b) + x\n")],
    "an export of a function of the first build" => [
        ("GenLow/src/part3.jl", text -> text * "\nexport lookup1\n")],
]

# Apply the edit `name` to the project in `folder`, and answer a function that
# takes it back. An edit must change each of its files.
function gen_apply_edit!(folder::String, name::String)
    edit = Dict{String, Any}(vcat(GEN_EDITS, GEN_DOC_EDITS, GEN_RECORD_EDITS, GEN_NAME_EDITS))[name]
    if edit isa Vector
        before = Tuple{String, String}[]
        for (edited, edited_rule) in edit
            edited_path = joinpath(folder, edited)
            text = read(edited_path, String)
            edited_rule(text) == text && error("the edit \"$name\" does not change $edited")
            push!(before, (edited_path, text))
        end
        for (i, (_, edited_rule)) in enumerate(edit)
            write(before[i][1], edited_rule(before[i][2]))
        end
        return () -> (foreach(((edited_path, text),) -> write(edited_path, text), before); nothing)
    end
    file, rule = edit
    path = joinpath(folder, file)
    if rule === nothing
        # The file gets a new name, and the include of the module follows it.
        main = joinpath(folder, "GenMid", "src", "GenMid.jl")
        old_main = read(main, String)
        renamed = joinpath(dirname(path), "part2_renamed.jl")
        mv(path, renamed)
        write(main, replace(old_main, "include(\"part2.jl\")" => "include(\"part2_renamed.jl\")"))
        return () -> (mv(renamed, path); write(main, old_main); nothing)
    end
    old = read(path, String)
    new = rule(old)
    new == old && error("the edit \"$name\" does not change $file")
    write(path, new)
    return () -> (write(path, old); nothing)
end
