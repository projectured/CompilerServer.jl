# The writers of package files and of system images with code from parts (step C
# of the plan). The provider that a writer calls is in `provider.jl`.

# The files of the provider of a writer of a system image: the build process
# loads them in a module that nothing names, so that the image takes no more of
# CompilerServer than they make, and none of PackageCompiler.
const APART_PROVIDER_FILES = Tuple(joinpath(@__DIR__, f) for f in ("walk.jl", "memory.jl", "apart.jl", "codec.jl", "store.jl", "provider.jl"))

"""
    apart_product(pkg::Base.PkgId) -> (product, root)

The name of the product of the package file of `pkg` in a store, and its root:
the name of the package with a hash of its UUID and of the path of its source,
so that each worktree of a package has a manifest of its own; and the folder of
the package, whose removal ends the product.
"""
function apart_product(pkg::Base.PkgId)
    path = Base.locate_package(pkg)
    path === nothing && error("no source of the package $pkg")
    path = abspath(path)
    return string(pkg.name, "-", string(hash((string(pkg.uuid), path)); base = 16)), dirname(dirname(path))
end

# The text of the prelude of the writer of a package file with parts. It names the
# provider and loads nothing: the writer loads CompilerServer only when it calls
# the provider, after the package is done (`apart_provide`). `Main` of the writer
# is closed: the prelude makes no global in it and no closure. The storage of the
# root task keeps the name alive until the writer calls it at exit on that task:
# in an array, so that the writer gets that very object, and not a box of a copy.
function apart_package_prelude(store::String, product::String, root::String)
    return """
        let holder = Any[(Base.PkgId(Base.UUID($(repr(string(Base.PkgId(CompilerServer).uuid)))), "CompilerServer"),
                          :apart_provide, ($(repr(abspath(store))), $(repr(product)), $(repr(root))))]
            task_local_storage(:CompilerServerProvider, holder)
            ccall(:jl_set_code_parts, Cvoid, (Any,), holder[1])
        end
        """
end

"""
    compilecache_with_parts(pkg::Base.PkgId, store::String; kwargs...)

Write the package file of `pkg` as `Base.compilecache` does, with the machine
code of each function whose part of `store` holds in the process of the
writer, and the manifest of the product of `pkg` (`apart_product`). The process
of the writer loads CompilerServer, so `JULIA_LOAD_PATH` must name an
environment that has it, after the active project: the name of a package file
depends on the active project, so a process with another active project does
not find the file and writes its own. The writer gives fixed ids to the objects
(`--deterministic-object-ids=yes`), and the build id of the file comes from its
content: so a whole build and a rebuild of the same sources into the same depot
write the same bytes. Answer the answer of `Base.compilecache`.
"""
function compilecache_with_parts(pkg::Base.PkgId, store::String; kwargs...)
    product, root = apart_product(pkg)
    prelude = tempname() * ".jl"
    write(prelude, apart_package_prelude(store, product, root))
    try
        # Fixed object ids: a rebuild and a whole build of the same sources
        # write the same bytes.
        r = Base.compilecache(pkg; flags = `--deterministic-object-ids=yes -L $prelude`, kwargs...)
        if r isa Tuple && r[2] isa String
            manifest = apart_read_manifest(store, product)
            apart_content_build_id!(r[1], r[2], manifest === nothing ? nothing : manifest.parts)
        end
        return r
    finally
        rm(prelude; force = true)
    end
end

# Set the build id of the package file `ji` (with its native code `so`) from its
# content: the heap with no build id in it, and the parts `parts` that its
# native code takes. Two writes of the same sources then name the same build id,
# and the files of the packages above them the same build ids too.
function apart_content_build_id!(ji::String, so::String, parts)
    # A fixed id first, which also gives each submodule its id from it: the
    # heap then holds no random build id.
    link_build_id!(ji, so, APART_BUILD_ID_PLACEHOLDER)
    f = read_package_file(ji)
    lo = UInt64(hash(parts, hash(String(f.bytes[f.datastart+1:f.dataend]))))
    return link_build_id!(ji, so, lo == 0 ? one(UInt64) : lo)
end

# The build id of a package file while its id from its content is made: a
# random constant, which no other word of a file holds by chance.
const APART_BUILD_ID_PLACEHOLDER = 0x6a4f1c2d9b8e7a35

# The process that writes package files with parts runs this code after each
# write: its package file holds it, so that no build compiles it with the JIT.
precompile(apart_content_build_id!, (String, String, Vector{Tuple{String, String}}))
precompile(apart_content_build_id!, (String, String, Nothing))
precompile(compilecache_with_parts, (Base.PkgId, String))
precompile(apart_package_prelude, (String, String, String))
precompile(apart_product, (Base.PkgId,))
precompile(apart_read_manifest, (String, String))

"""
    create_sysimage_with_parts(packages, store::String; sysimage_build_args = ``, kwargs...)

Build a system image as `PackageCompiler.create_sysimage(packages; kwargs...)`
does, with the machine code of each function whose part of `store` holds in the
build process. A whole build, with an empty store, compiles each function of the
image as a part and writes it into the store. The product of the image in the
store is named by the path of the image, which is its root. The build process loads the files of the provider
(`APART_PROVIDER_FILES`) only at its exit, in a module that nothing names, when
the writer has selected the code of the image, and gives the objects fixed ids
(`--deterministic-object-ids=yes`). When that process made new parts, the build
runs once more, and its process then only takes parts (`apart_image_passes`): so
a whole build writes the image of a rebuild. `APART_IMAGE_PASSES` has the count
of the new parts of each pass.
`kwargs` must give a `cpu_target` with one target: the parts have one.
"""
function create_sysimage_with_parts(packages, store::String; sysimage_build_args::Cmd = ``, kwargs...)
    image = get(kwargs, :sysimage_path, nothing)
    root = image === nothing ? nothing : abspath(image)
    product = root === nothing ? "sysimage" : string("sysimage-", string(hash(root); base = 16))
    prelude = apart_image_prelude(store, product, root)
    return apart_image_passes(store, product) do pass
        Base.invokelatest(package_compiler().create_sysimage, packages;
                          sysimage_build_args = `$sysimage_build_args --deterministic-object-ids=yes -L $prelude`,
                          kwargs...)
    end
end

# The count of the parts that each pass of the last build of an image by this
# process made, in the order of the passes; -1 for a pass whose provider wrote
# no manifest.
const APART_IMAGE_PASSES = Int[]

# Build an image with the parts of `store` as the product `product`: call
# `build(pass)`, and when the process of that pass made new parts, call it once
# more. The process of the last pass then only takes parts of the store: the
# work of a provider that makes parts leaves objects in the image that it
# writes, and the work of a provider that only takes parts leaves the same
# objects in each build. So the image of a whole build has the bytes of the image
# of a rebuild. Answer the answer of the last call.
function apart_image_passes(build, store::String, product::String)
    empty!(APART_IMAGE_PASSES)
    result = nothing
    for pass in 1:2
        started = time()
        result = build(pass)
        manifest = apart_read_manifest(store, product)
        new = manifest === nothing || manifest.written < started ? -1 : manifest.counts.new::Int
        push!(APART_IMAGE_PASSES, new)
        new > 0 || break
    end
    return result
end

"""
    create_app_with_parts(package_dir, app_dir, store::String; sysimage_build_args = ``, kwargs...)

Build an application as `PackageCompiler.create_app(package_dir, app_dir;
kwargs...)` does, with the machine code of each function of its system image
whose part of `store` holds in the build process, as `create_sysimage_with_parts`
does. The product of the application in the store is named by the folder of the
application, which is its root. `kwargs` must give a `cpu_target` with one
target.
"""
function create_app_with_parts(package_dir::String, app_dir::String, store::String; sysimage_build_args::Cmd = ``,
                               kwargs...)
    root = abspath(app_dir)
    product = string("app-", string(hash(root); base = 16))
    prelude = apart_image_prelude(store, product, root)
    return apart_image_passes(store, product) do pass
        # The second pass writes the folder of the first one again.
        options = pass == 1 ? (; kwargs...) : (; kwargs..., force = true)
        Base.invokelatest(package_compiler().create_app, package_dir, app_dir;
                          sysimage_build_args = `$sysimage_build_args --deterministic-object-ids=yes -L $prelude`,
                          options...)
    end
end

# The prelude of the build process of a system image with parts, as a file. It
# loads nothing of the provider: it names a function that the writer calls at
# exit, when it has selected the code of the image, and that function includes
# the files of the provider in a module of its own and calls the provider of
# `store` for the product `product` with the root `root`. So the image compiles
# no code of the provider, and the code that the provider makes is not selected.
# The storage of the root task keeps the function alive until that call. Answer
# the path of the file, which stays in the store.
function apart_image_prelude(store::String, product::String, root)
    text = """
        let files = $(repr(APART_PROVIDER_FILES)), args = ($(repr(abspath(store))), $(repr(product)), $(repr(root)))
            provider = function (codeinfos)
                # The image saves the storage of the root task: this function
                # stays in no place that the image saves.
                delete!(task_local_storage(), :CompilerServerProvider)
                try
                    m = Module(:CompilerServerParts)
                    for file in files
                        Base.include(m, file)
                    end
                    return Base.invokelatest(Base.invokelatest(getproperty, m, :apart_provide_image), args, codeinfos)
                catch err
                    # The writer can not show the error, and then compiles each
                    # function itself.
                    print(stderr, "CompilerServer: the load of the provider failed: ")
                    showerror(stderr, err, catch_backtrace())
                    println(stderr)
                    return nothing
                end
            end
            holder = Any[provider]
            task_local_storage(:CompilerServerProvider, holder)
            ccall(:jl_set_code_parts, Cvoid, (Any,), holder[1])
        end
        """
    # The image keeps the name of the file of the function above. So the file
    # has a name from its text, in the store: two builds of one product give the
    # same name, and the file goes with the store.
    prelude = joinpath(abspath(store), "preludes", string(hash(text); base = 16, pad = 16) * ".jl")
    isfile(prelude) || apart_write_file(prelude, text)
    return prelude
end
