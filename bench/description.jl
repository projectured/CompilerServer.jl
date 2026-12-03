# The description of a generated project (`description.toml`, which `generate.jl`
# writes): what a tool needs to know of the project. A tool takes the names of the
# packages, of the files and of the functions from it, and names none itself.

import TOML

gen_read_description(folder::String) = TOML.parsefile(joinpath(folder, "description.toml"))

# The names of the packages, in load order.
gen_package_names(description) = String[package["name"] for package in description["packages"]]

gen_application_name(description) = String(description["application"]["package"])

# The name of the first package of a role: `low`, `middle`, `part` or `application`.
gen_role_name(description, role::String) = String(first(package for package in description["packages"] if package["role"] == role)["name"])

# The packages that the package `name` depends on directly.
gen_deps_of(description, name::String) = String.(only(package for package in description["packages"] if package["name"] == name)["deps"])

# The path of the file of the module of a package, from the folder of the project.
gen_module_file(name::String) = joinpath(name, "src", string(name, ".jl"))

# The first target of an edit with the shape `shape` in the package `package` (the
# low package with no argument): its name, and the path of its file from the
# folder of the project.
function gen_target(description, shape::String; package::String = gen_role_name(description, "low"))
    target = first(target for target in description["targets"] if target["shape"] == shape && target["package"] == package)
    return (name = String(target["name"]), file = String(target["file"]))
end

# The code of a session that runs the entry of the application.
gen_entry_code(description) = string("using ", gen_application_name(description), "; ", gen_application_name(description), ".",
                                     description["application"]["entry"], "()")
