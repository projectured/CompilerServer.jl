# The mix of edits in the commits of a repository, from the syntax trees of the
# changed files before and after each commit. No package is loaded.
#
#   julia bench/history_mix.jl REPOSITORY COUNT FOLDER...
#
# FOLDER is the folder of the source inside the repository, such as `source`, or a
# pathspec of git; more than one is possible. The script reads the last COUNT
# commits that change a file of a FOLDER, with no merge commit. It compares each top-level form before and after the commit with no line
# number: a form is new, changed, removed, moved to another file, or only its
# docstring changes.

include(joinpath(@__DIR__, "shape.jl"))

strip_lines(node) = node
strip_lines(node::LineNumberNode) = nothing
function strip_lines(node::Expr)
    arguments = Any[]
    for argument in node.args
        if argument isa LineNumberNode
            node.head === :macrocall && push!(arguments, nothing)
        else
            push!(arguments, strip_lines(argument))
        end
    end
    return Expr(node.head, arguments...)
end

const RUNS = Dict{String, Int}()

struct Form
    kind::String
    key::String
    text::String
    doc::String
end

function collect_forms!(forms::Vector{Form}, form)
    form isa LineNumberNode && return
    if form isa Expr && form.head in (:toplevel, :block)
        foreach(argument -> collect_forms!(forms, argument), form.args)
        return
    end
    if form isa Expr && form.head === :module
        collect_forms!(forms, form.args[3])
        return
    end
    doc = ""
    while form isa Expr && form.head === :macrocall
        name = read_macro_name(form.args[1])
        if name == "@doc" && length(form.args) >= 4
            doc = string(form.args[3])
            form = form.args[4]
        elseif name in DEFINITION_MACROS
            form = form.args[end]
        else
            break
        end
    end
    if form isa Expr && form.head === :module
        collect_forms!(forms, form.args[3])
        return
    end
    form = strip_lines(form)
    text = string(form)
    kind, key = if !(form isa Expr)
        "other", text
    elseif is_method_definition(form)
        "method", string(form.args[1])
    elseif form.head === :function
        "function with no method", string(form.args[1])
    elseif form.head === :struct
        "type", string(form.args[2])
    elseif form.head in (:abstract, :primitive)
        "type", string(form.args[1])
    elseif form.head === :macro
        "macro definition", string(form.args[1])
    elseif form.head === :const
        inner = form.args[1]
        "constant", inner isa Expr && inner.head === :(=) ? string(inner.args[1]) : text
    elseif form.head in (:global, :(=))
        "global", string(form.args[1])
    elseif form.head in (:export, :public, :using, :import)
        "export, using or import", text
    elseif form.head === :call && form.args[1] === :include
        "include", text
    elseif form.head === :macrocall
        arguments = filter(!isnothing, form.args[2:end])
        "macro call", string(read_macro_name(form.args[1]), " ", isempty(arguments) ? "" : first(string(first(arguments)), 80))
    else
        "code that runs", text
    end
    push!(forms, Form(kind, key, text, doc))
end

function read_forms(text::Union{Nothing, String})
    forms = Form[]
    text === nothing && return forms
    collect_forms!(forms, Meta.parseall(text; filename = "file"))
    return forms
end

function read_git(repository, arguments...)
    command = Cmd(`git $(collect(String, arguments))`; dir = repository)
    return success(pipeline(command; stdout = devnull, stderr = devnull)) ? read(command, String) : nothing
end

quantile(values, share) = isempty(values) ? 0 : sort(values)[clamp(ceil(Int, share * length(values)), 1, length(values))]

function main_mix(arguments)
    repository, count, folders = arguments[1], parse(Int, arguments[2]), arguments[3:end]
    commits = split(read_git(repository, "log", "--no-merges", "--format=%H", "-n", string(count), "--", folders...), '\n'; keepempty = false)
    totals = Dict{String, Int}()
    commits_with = Dict{String, Int}()
    forms_of_commit = Int[]
    files_of_commit = Int[]
    folders_of_commit = Int[]
    failed = 0
    for commit in commits
        status = read_git(repository, "diff-tree", "--no-commit-id", "--name-status", "-r", "-M", commit, "--", folders...)
        status === nothing && continue
        removed = Tuple{String, String, String, String}[]
        added = Tuple{String, String, String, String}[]
        here = Dict{String, Int}()
        files = 0
        changed_folders = Set{String}()
        for line in split(status, '\n'; keepempty = false)
            fields = split(line, '\t')
            letter = first(fields[1])
            old_path, new_path = letter == 'R' ? (fields[2], fields[3]) : (fields[2], fields[2])
            endswith(new_path, ".jl") || continue
            files += 1
            push!(changed_folders, join(first(split(new_path, '/'), 3), '/'))
            letter == 'A' && add!(here, "file: new")
            letter == 'D' && add!(here, "file: removed")
            letter == 'R' && add!(here, "file: new name")
            before, after = try
                read_forms(letter == 'A' ? nothing : read_git(repository, "show", string(commit, "^:", old_path))),
                read_forms(letter == 'D' ? nothing : read_git(repository, "show", string(commit, ":", new_path)))
            catch
                failed += 1
                continue
            end
            old = Dict{Tuple{String, String}, Vector{Form}}()
            new = Dict{Tuple{String, String}, Vector{Form}}()
            foreach(form -> push!(get!(() -> Form[], old, (form.kind, form.key)), form), before)
            foreach(form -> push!(get!(() -> Form[], new, (form.kind, form.key)), form), after)
            for key in union(keys(old), keys(new))
                olds, news = get(old, key, Form[]), get(new, key, Form[])
                same = intersect(Set((form.text, form.doc) for form in olds), Set((form.text, form.doc) for form in news))
                olds = [form for form in olds if !((form.text, form.doc) in same)]
                news = [form for form in news if !((form.text, form.doc) in same)]
                pairs = min(length(olds), length(news))
                for index in 1:pairs
                    add!(here, string(key[1], ": ", olds[index].text == news[index].text ? "docstring only" : "changed"))
                end
                foreach(form -> push!(removed, (new_path, form.kind, form.key, form.text)), olds[pairs+1:end])
                foreach(form -> push!(added, (new_path, form.kind, form.key, form.text)), news[pairs+1:end])
            end
        end
        moved = intersect(Set(item[2:4] for item in removed), Set(item[2:4] for item in added))
        for item in removed
            add!(here, string(item[2], ": ", item[2:4] in moved ? "moved" : "removed"))
        end
        for item in added
            item[2:4] in moved || add!(here, string(item[2], ": new"))
            item[2] == "code that runs" && add!(RUNS, string(item[1], " | ", first(item[4], 70)))
        end
        for (key, number) in here
            totals[key] = get(totals, key, 0) + number
            add!(commits_with, key)
        end
        push!(forms_of_commit, sum(number for (key, number) in here if !startswith(key, "file:") && !endswith(key, ": moved"); init = 0))
        push!(files_of_commit, files)
        push!(folders_of_commit, length(changed_folders))
    end
    println("commits ", length(forms_of_commit), ", files that did not parse ", failed)
    for (title, values) in (("changed forms in a commit", forms_of_commit), ("changed files in a commit", files_of_commit),
                            ("changed folders of depth 3 in a commit", folders_of_commit))
        println(title, ": median ", quantile(values, 0.5), ", 75 % ", quantile(values, 0.75), ", 90 % ", quantile(values, 0.9),
                ", largest ", maximum(values; init = 0), ", sum ", sum(values))
    end
    println("commits with no changed form: ", Base.count(==(0), forms_of_commit))
    print_top(stdout, "code that runs, new, by file and start of text:", RUNS, 14)
    println(rpad("kind of edit", 44), rpad("forms", 10), "commits that hold one")
    for (key, number) in sort!(collect(totals); by = pair -> (-pair.second, pair.first))
        println(rpad(key, 44), rpad(number, 10), commits_with[key])
    end
end

abspath(PROGRAM_FILE) == (@__FILE__) && main_mix(ARGS)
