# The walks of the runtime state that the provider of parts needs too: whether an
# object comes from an image, the function of the generator of a generated
# method, and each entry of a method table. The provider of a system image loads
# this file in a module of its own (`APART_PROVIDER_FILES`).

rc_in_image(x) = ccall(:jl_object_in_image, UInt8, (Any,), x) != 0

# The function that answers the body of the generated method `method`, or
# `nothing` for a method with no generator and for a generator that answers the
# lowered code itself. The generator that the lowering of Julia makes is a stub
# with that function in its field `gen`: `Base.SyntaxGeneratedFunctionStub`,
# and `Core.GeneratedFunctionStub` with the lowering of before
# (`JULIA_USE_FLISP_LOWERING`).
function rc_generator_function(method::Method)
    isdefined(method, :generator) || return nothing
    generator = method.generator
    generator isa Union{Core.GeneratedFunctionStub, Base.SyntaxGeneratedFunctionStub} || return nothing
    return generator.gen
end

# Each entry of a typemap of a method table, in the order of the typemap.
rc_visit_entries(f, ::Nothing) = nothing
function rc_visit_entries(f, entry::Core.TypeMapEntry)
    while entry !== nothing
        f(entry)
        entry = entry.next
    end
end
function rc_visit_entries(f, level::Core.TypeMapLevel)
    # Slot 1 of a table holds the index of its hash; the key and value pairs
    # follow, so the values are on the odd slots from 3 on (`src/typemap.c`).
    for field in (:targ, :arg1, :tname, :name1)
        memory = getfield(level, field)
        memory === nothing && continue
        for i in 3:2:length(memory)
            isassigned(memory, i) || continue
            child = memory[i]
            if child isa Memory{Any}
                for j in 3:2:length(child)
                    isassigned(child, j) && rc_visit_entries(f, child[j])
                end
            else
                rc_visit_entries(f, child)
            end
        end
    end
    rc_visit_entries(f, level.list)
    rc_visit_entries(f, level.any)
end
