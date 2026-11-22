# The writers of package files and of system images with code from parts (step C
# of the plan). The provider that a writer calls is in `provider.jl`.

# The files of the provider of a writer of a system image: the build process
# loads them in a module that nothing names, so that the image takes no more of
# CompilerServer than they make, and none of PackageCompiler.
const APART_PROVIDER_FILES = Tuple(joinpath(@__DIR__, f) for f in ("walk.jl", "apart.jl", "store.jl", "provider.jl"))

"""
    compilecache_with_parts(pkg::Base.PkgId, store::String; kwargs...)

Write the package file of `pkg` as `Base.compilecache` does, with the machine
code of each function whose part of `store` holds in the process of the
writer. The process of the writer loads CompilerServer, so `JULIA_LOAD_PATH`
must name an environment that has it. Answer the answer of `Base.compilecache`.
"""
function compilecache_with_parts(pkg::Base.PkgId, store::String; kwargs...)
    prelude = tempname() * ".jl"
    # `Main` of the writer is closed: the prelude makes no global in it, and no
    # closure, whose type would be a global.
    write(prelude, """
        let t = time_ns(), server = Base.require(Base.PkgId(Base.UUID($(repr(string(Base.PkgId(CompilerServer).uuid)))), "CompilerServer"))
            Base.invokelatest(Base.invokelatest(getproperty, server, :apart_set_provider), $(repr(abspath(store))))
            @debug "CompilerServer: the prelude" seconds = (time_ns() - t) / 1e9 _module = server
        end
        """)
    try
        return Base.compilecache(pkg; flags = `-L $prelude`, kwargs...)
    finally
        rm(prelude; force = true)
    end
end

"""
    create_sysimage_with_parts(packages, store::String; sysimage_build_args = ``, kwargs...)

Build a system image as `PackageCompiler.create_sysimage(packages; kwargs...)`
does, with the machine code of each function whose part of `store` holds in the
build process. A whole build, with no store, compiles each function of the image
as a part and writes the store. The build process loads only the files of the
provider (`APART_PROVIDER_FILES`), in a module that nothing names, before the
packages.
`kwargs` must give a `cpu_target` with one target: the parts have one.
"""
function create_sysimage_with_parts(packages, store::String; sysimage_build_args::Cmd = ``, kwargs...)
    prelude = tempname() * ".jl"
    # The module of the provider lives in the storage of the root task: nothing
    # that the image holds reaches it, and the writer calls the provider at exit
    # on that task.
    write(prelude, """
        let t = time_ns(), m = Module(:CompilerServerParts)
            for file in $(repr(APART_PROVIDER_FILES))
                Base.include(m, file)
            end
            task_local_storage(:CompilerServerParts, m)
            Base.invokelatest(Base.invokelatest(getproperty, m, :apart_set_provider), $(repr(abspath(store))), true)
            @debug "CompilerServer: the prelude" seconds = (time_ns() - t) / 1e9
        end
        """)
    try
        return PackageCompiler.create_sysimage(packages; sysimage_build_args = `$sysimage_build_args -L $prelude`, kwargs...)
    finally
        rm(prelude; force = true)
    end
end

