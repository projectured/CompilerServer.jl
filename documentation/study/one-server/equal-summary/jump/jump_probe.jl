# The probe of the jump: a function of a package image gets a new body with an equal summary. The
# callers keep their machine code. A jump at the entry of the old machine code sends their calls
# to the new machine code. The probe needs no change of Julia: it writes the fields and the bytes
# from this script.
#
#   julia --startup-file=no --threads=1 --project=env jump_probe.jl
#
# The steps:
#   0. the values and the code before the change;
#   1. the change, and what the walk of Julia ended;
#   2. the test of the summary of the old and the new code of `rate`;
#   3. the callers become valid again, with no jump: they call the old machine code;
#   4. the jump at the old entry, the private memory that the write makes, and the values;
#   5. a second change: the walk finds the kept callers, and a jump at each older entry sends the
#      calls to the newest code.

using JumpProbe, JumpProbeUser

const O_RDWR = Cint(2)
const PROT_READ, PROT_WRITE, PROT_EXEC = Cint(1), Cint(2), Cint(4)
const PAGE = 4096
const OPEN = typemax(UInt)

# A caller that the JIT compiles in this process before the change.
@noinline jit_cost(n::Int, x::Float64) = JumpProbe.rate(x) - n

const N = Ref(2)
const X = Ref(1.0)

# The code instances of the native compiler of `mi`.
function list_code(mi::Core.MethodInstance)
    found = Core.CodeInstance[]
    isdefined(mi, :cache) || return found
    ci = mi.cache
    while true
        ci.owner === nothing && push!(found, ci)
        isdefined(ci, :next) || return found
        ci = ci.next
    end
end

get_entry(ci::Core.CodeInstance) = UInt(getfield(ci, :specptr))

# The code instance of `mi` with machine code that is valid now, or the newest with machine code.
function find_compiled(mi::Core.MethodInstance)
    compiled = [ci for ci in list_code(mi) if get_entry(ci) != 0]
    isempty(compiled) && error("no machine code for $mi")
    for ci in compiled
        ci.max_world == OPEN && return ci
    end
    return first(compiled)
end

# The row of /proc/self/maps that holds `address`: its range, its permissions and its file.
function find_mapping(address::UInt)
    for line in eachline("/proc/self/maps")
        fields = split(line)
        low, high = parse.(UInt, split(fields[1], '-'); base = 16)
        low <= address < high || continue
        return (low = low, high = high, permissions = String(fields[2]), file = length(fields) >= 6 ? basename(String(fields[6])) : "(no file)")
    end
    return (low = UInt(0), high = UInt(0), permissions = "", file = "(not mapped)")
end

# The memory, in kB, of the mapping that holds `address`, from /proc/self/smaps.
function read_memory(address::UInt)
    memory = Dict{String, Int}()
    inside = false
    for line in eachline("/proc/self/smaps")
        fields = split(line)
        if occursin('-', fields[1]) && !endswith(fields[1], ':')
            low, high = parse.(UInt, split(fields[1], '-'); base = 16)
            inside = low <= address < high
        elseif inside && length(fields) >= 3 && fields[3] == "kB"
            memory[chop(String(fields[1]))] = parse(Int, fields[2])
        end
    end
    return memory
end

# The state of the page that holds `address`, from /proc/self/pagemap: "of the file" when the
# process reads the page of the file, "a private copy" after a write to it.
function read_page(address::UInt)
    entry = open("/proc/self/pagemap") do io
        seek(io, (address ÷ PAGE) * 8)
        read(io, UInt64)
    end
    entry >> 63 & 1 == 1 || return "not in memory"
    return entry >> 61 & 1 == 1 ? "of the file" : "a private copy"
end

# The state of each page of the mapping that holds `address`.
function show_pages(address::UInt)
    mapping = find_mapping(address)
    return join((string("page ", index, " ", read_page(low)) for (index, low) in enumerate(mapping.low:PAGE:mapping.high - 1)), ", ")
end

show_bytes(address::UInt, count::Int) = join((string(unsafe_load(Ptr{UInt8}(address), index); base = 16, pad = 2) for index in 1:count), ' ')

# Write a jump to `target` at `entry`: `jmp *0(%rip)` and the address, 14 bytes. First through
# /proc/self/mem, which writes to a page that the process can not write. If the system refuses
# that, make the pages open for a write, store the bytes, and close the pages again. Answers the
# way that it used.
function write_jump!(entry::UInt, target::UInt)
    bytes = vcat(UInt8[0xff, 0x25, 0x00, 0x00, 0x00, 0x00], collect(reinterpret(UInt8, [UInt64(target)])))
    fd = ccall(:open, Cint, (Cstring, Cint), "/proc/self/mem", O_RDWR)
    if fd >= 0
        written = ccall(:pwrite, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Int64), fd, bytes, length(bytes), Int64(entry))
        ccall(:close, Cint, (Cint,), fd)
        written == length(bytes) && return "/proc/self/mem"
    end
    low = entry - entry % PAGE
    size = (entry + length(bytes) - 1) - low + 1
    size = cld(size, PAGE) * PAGE
    opened = ccall(:mprotect, Cint, (Ptr{Cvoid}, Csize_t, Cint), Ptr{Cvoid}(low), size, PROT_READ | PROT_WRITE | PROT_EXEC)
    opened == 0 || error("the system refused the write to the code at 0x$(string(entry; base = 16))")
    unsafe_copyto!(Ptr{UInt8}(entry), pointer(bytes), length(bytes))
    ccall(:mprotect, Cint, (Ptr{Cvoid}, Csize_t, Cint), Ptr{Cvoid}(low), size, PROT_READ | PROT_EXEC)
    return "mprotect"
end

# Make an ended code instance valid again, and put it in the list of the callers of `callee`, so
# that a later change of `callee` finds it.
function revive!(ci::Core.CodeInstance, callee::Core.MethodInstance)
    @atomic :monotonic ci.max_world = OPEN
    ccall(:jl_method_instance_add_backedge, Cvoid, (Any, Any, Any), callee, nothing, ci)
    return nothing
end

struct Caller
    name::String
    call::Any
    instance::Core.MethodInstance
    code::Core.CodeInstance   # its code instance with machine code when the probe first saw it
    count::Int                # the count of its code instances at that time
end

function make_caller(name::String, call)
    Base.invokelatest(call, N[], X[])   # the JIT compiles a caller of this process here
    instance = Base.method_instance(call, (Int, Float64))
    return Caller(name, call, instance, find_compiled(instance), length(list_code(instance)))
end

function show_code(name::String, ci::Core.CodeInstance)
    entry = get_entry(ci)
    mapping = find_mapping(entry)
    println("  ", rpad(name, 10), " entry 0x", string(entry; base = 16), "  in ", mapping.file, " (", mapping.permissions, ")  ",
            ci.max_world == OPEN ? "valid" : "ended", "  flags 0b", string(ci.flags; base = 2))
end

# The values of the callers now, and whether a caller still has only the code that it had when
# the probe first saw it.
function show_values(callers::Vector{Caller})
    for caller in callers
        value = Base.invokelatest(caller.call, N[], X[])
        codes = list_code(caller.instance)
        same = length(codes) == caller.count && find_compiled(caller.instance) === caller.code
        println("  ", rpad(caller.name, 10), " = ", rpad(value, 20), same ? "kept its code" : "NEW CODE: Julia compiled the caller again")
    end
end

show_states(callers::Vector{Caller}) =
    println("  ", join((string(caller.name, " ", caller.code.max_world == OPEN ? "valid" : "ended") for caller in callers), ", "))

# The fields of the summary of two code instances, and whether each is equal.
function show_summary(old::Core.CodeInstance, new::Core.CodeInstance)
    equal = true
    for field in (:rettype, :exctype, :ipo_purity_bits, :analysis_results)
        values = (isdefined(old, field) ? getfield(old, field) : "(none)", isdefined(new, field) ? getfield(new, field) : "(none)")
        same = values[1] === values[2]
        equal &= same
        println("  ", rpad(field, 18), same ? "equal" : "DIFFERENT", "  ", values[1], " / ", values[2])
    end
    constants = isdefined(old, :rettype_const), isdefined(new, :rettype_const)
    same = constants[1] == constants[2] && (!constants[1] || old.rettype_const === new.rettype_const)
    equal &= same
    println("  ", rpad("rettype_const", 18), same ? "equal" : "DIFFERENT", "  ", constants[1] ? old.rettype_const : "(none)", " / ", constants[2] ? new.rettype_const : "(none)")
    same = (old.flags & 0b1) == (new.flags & 0b1)
    equal &= same
    println("  ", rpad("form of the call", 18), same ? "equal" : "DIFFERENT", "  specialized: ", old.flags & 0b1, " / ", new.flags & 0b1)
    return equal
end

# The new code of `rate` after a change: the code instance, with machine code of the JIT.
function compile_rate()
    Base.invokelatest(JumpProbe.rate, X[])
    return find_compiled(Base.method_instance(JumpProbe.rate, (Float64,)))
end

println("== 0. before the change")
rate_1 = find_compiled(Base.method_instance(JumpProbe.rate, (Float64,)))
callers = [make_caller("price", JumpProbe.price), make_caller("total", JumpProbe.total),
           make_caller("cost", JumpProbeUser.cost), make_caller("jit_cost", jit_cost)]
show_code("rate", rate_1)
for caller in callers
    show_code(caller.name, caller.code)
end
show_values(callers)
entry_1 = get_entry(rate_1)
println("  the entry of rate is at ", entry_1 % 16, " after a multiple of 16; its first 16 bytes: ", show_bytes(entry_1, 16))
println("  the mapping of the code of rate: ", show_pages(entry_1), "; rate is in page ", (entry_1 - find_mapping(entry_1).low) ÷ PAGE + 1)

println("== 1. the change: rate(x) = x * 3.15")
Core.eval(JumpProbe, :(@noinline rate(x::Float64) = x * 3.15))
show_states(callers)
println("  the old code of rate: ", rate_1.max_world == OPEN ? "valid" : "ended")
rate_2 = compile_rate()
show_code("rate (new)", rate_2)

println("== 2. the test of the summary, old / new")
println("  the summary is ", show_summary(rate_1, rate_2) ? "equal" : "DIFFERENT")

println("== 3. the callers are valid again, with no jump")
price_instance = callers[1].instance
for caller in callers
    revive!(caller.code, caller.name == "total" ? price_instance : Base.get_ci_mi(rate_2))
end
show_states(callers)
show_values(callers)

println("== 4. the jump at the old entry of rate")
before = read_memory(entry_1)
page_before = read_page(entry_1)
way = write_jump!(entry_1, get_entry(rate_2))
after = read_memory(entry_1)
println("  written through ", way, "; the first 16 bytes now: ", show_bytes(entry_1, 16))
println("  the page of the old entry, before / after the write: ", page_before, " / ", read_page(entry_1))
println("  the mapping of the old code, before / after the write (kB): ",
        join((string(key, " ", get(before, key, 0), " / ", get(after, key, 0)) for key in ("Rss", "Private_Dirty", "Private_Clean", "Shared_Clean")), ", "))
show_values(callers)

# A caller that the JIT compiles after the first change: it calls the second code of `rate`.
@noinline jit_cost_2(n::Int, x::Float64) = JumpProbe.rate(x) - n - 100
push!(callers, make_caller("jit_cost_2", jit_cost_2))
show_code("jit_cost_2", callers[end].code)

println("== 5. a second change: rate(x) = x * 3.16")
Core.eval(JumpProbe, :(@noinline rate(x::Float64) = x * 3.16))
show_states(callers)
rate_3 = compile_rate()
show_code("rate (new)", rate_3)
println("  the summary is ", show_summary(rate_2, rate_3) ? "equal" : "DIFFERENT")
for caller in callers
    revive!(caller.code, caller.name == "total" ? price_instance : Base.get_ci_mi(rate_3))
end
before = read_memory(entry_1)
way_1 = write_jump!(entry_1, get_entry(rate_3))
after = read_memory(entry_1)
before_2 = read_memory(get_entry(rate_2))
page_before_2 = read_page(get_entry(rate_2))
way_2 = write_jump!(get_entry(rate_2), get_entry(rate_3))
after_2 = read_memory(get_entry(rate_2))
println("  the jump at the first entry, through ", way_1, ": Private_Dirty ", get(before, "Private_Dirty", 0), " / ", get(after, "Private_Dirty", 0), " kB")
println("  the jump at the second entry, in the memory of the JIT, through ", way_2, ": Private_Dirty ", get(before_2, "Private_Dirty", 0), " / ",
        get(after_2, "Private_Dirty", 0), " kB; its page before / after: ", page_before_2, " / ", read_page(get_entry(rate_2)))
show_values(callers)
