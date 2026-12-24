#include <vector>
#include <fstream>
#include <filesystem>
#include <chrono>
#include "../zoe_damage_bridge.cpp"

static void check(bool ok, const char* message)
{
    if (!ok) { std::fprintf(stderr, "GLIDER_CONTRACT FAIL %s\n", message); std::exit(1); }
}
static std::array<unsigned char, 0x500> component;
static bool alive = true;
static int formatter_fault{}, format_calls{}, frees{}, originals{}, writes{};
static void* last_class{};
static void* expected[4]{};
static bool weak_valid(const void* p)
{
    const auto* capture = static_cast<const zsf_glider::Capture*>(p);
    return alive && capture->index == 1 && capture->serial == 100;
}
static void* weak_get(const void* p) { return weak_valid(p) ? component.data() : nullptr; }
static zsf_glider::EngineString* path_string(const void* p, zsf_glider::EngineString* out)
{
    ++format_calls;
    if (formatter_fault == 1) RaiseException(EXCEPTION_ACCESS_VIOLATION, 0, 0, nullptr);
    const wchar_t* path{};
    std::memcpy(&path, p, sizeof(path));
    if (!path || !*path) { *out = {}; return out; }
    const auto count = std::wcslen(path) + 1;
    out->data = static_cast<wchar_t*>(HeapAlloc(GetProcessHeap(), 0, count * sizeof(wchar_t)));
    check(out->data != nullptr, "fake formatter allocation");
    std::memcpy(out->data, path, count * sizeof(wchar_t));
    out->num = static_cast<int>(count); out->capacity = out->num;
    if (formatter_fault == 2) out->num = -1;
    return out;
}
static void free_string(void* p) { ++frees; check(HeapFree(GetProcessHeap(), 0, p) != 0, "paired allocator"); }
static void original(void* a, void* b, void* c, void* d)
{
    check(a == expected[0] && b == expected[1] && c == expected[2] && d == expected[3], "RCX/RDX/R8/R9 preserved");
    ++originals;
    if (alive && b) { ++writes; last_class = b; }
}
static void select(const wchar_t* path) { std::memcpy(component.data() + 0x100, &path, sizeof(path)); }
static zsf_glider::Capture capture(const wchar_t* path)
{
    const auto count = static_cast<int>(std::wcslen(path) + 1);
    return {1, 100, {const_cast<wchar_t*>(path), count, count}};
}
static void apply(void* cap, void* cls)
{
    expected[0] = cap; expected[1] = cls;
    expected[2] = reinterpret_cast<void*>(0x88776655); expected[3] = reinterpret_cast<void*>(0x11223344);
    glider_apply_hook(cap, cls, expected[2], expected[3]);
}
static void policy_tests()
{
    constexpr auto eagle = L"/Game/Pal/Glider/BP_Glider_Eagle_Tier1.BP_Glider_Eagle_Tier1_C";
    constexpr auto good = L"/Game/Pal/Glider/BP_Glider_Good.BP_Glider_Good_C";
    auto a = capture(good), b = capture(eagle);
    auto* eagle_class = reinterpret_cast<void*>(0x20000);
    auto* good_class = reinterpret_cast<void*>(0x30000);
    g_glider_binding = {1, 2, 0x100, weak_valid, weak_get, path_string, free_string};
    g_glider_apply_original = original;
    g_bridge_operational.store(true); g_glider_guard_enabled.store(true);
    select(eagle); apply(&b, eagle_class);
    check(writes == 1 && last_class == eagle_class, "current Eagle completion allowed");
    apply(&a, good_class);
    check(writes == 1 && originals == 1 && last_class == eagle_class, "late Good cannot write class/stats/actor");
    select(good); apply(&b, eagle_class); apply(&a, good_class);
    check(writes == 2 && originals == 2 && last_class == good_class, "opposite switch blocks stale Eagle only");
    select(L""); apply(&b, eagle_class);
    check(writes == 2, "cleared selection rejects pending completion");
    select(eagle); apply(&b, good_class);
    check(writes == 3, "same request path accepts redirected class without inspecting it");
    select(good); select(eagle); apply(&b, eagle_class);
    check(writes == 4, "A-B-A same-path result still usable (not a request-generation guard)");
    check(format_calls == frees + 1, "every nonempty formatted string freed exactly once");
    const auto formats_before_expiry = format_calls;
    alive = false; apply(&b, eagle_class);
    check(format_calls == formats_before_expiry && g_glider_guard_enabled.load(), "expired weak skips formatter, keeps guard usable");
    alive = true;
    std::uint32_t flags = 0x60000000U;
    std::memcpy(component.data() + 8, &flags, 4); apply(&b, eagle_class);
    check(format_calls == formats_before_expiry, "pending kill skips formatter");
    flags = 0; std::memcpy(component.data() + 8, &flags, 4);
    auto corrupt = b; corrupt.requested.num = 513;
    apply(&corrupt, eagle_class);
    check(!g_glider_guard_enabled.load() && format_calls == formats_before_expiry, "unknown capture disables guard, forwards unchanged");
    g_glider_guard_enabled.store(true); formatter_fault = 1; apply(&b, eagle_class);
    check(!g_glider_guard_enabled.load(), "formatter fault fails open once, never escapes hook");
    g_glider_guard_enabled.store(true); formatter_fault = 2;
    const auto before_invalid_free = frees; apply(&b, eagle_class);
    check(!g_glider_guard_enabled.load() && frees == before_invalid_free + 1, "invalid formatted data still frees owned temporary");
    formatter_fault = 0;
    zsf_glider::Snapshot snapshot;
    auto* pages = static_cast<unsigned char*>(VirtualAlloc(nullptr, 8192, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
    DWORD old{};
    check(pages && VirtualProtect(pages + 4096, 4096, PAGE_NOACCESS, &old), "guard page");
    check(zsf_glider::decide(g_glider_binding, pages + 4096 - 16, is_readable_region, snapshot)
        == zsf_glider::Decision::Unavailable, "cross-page capture not dereferenced");
    VirtualFree(pages, 0, MEM_RELEASE);
    auto unterminated = capture(L"/abc"); wchar_t bad[5]{L'/', L'a', L'b', L'c', L'x'};
    unterminated.requested.data = bad;
    check(zsf_glider::decide(g_glider_binding, &unterminated, is_readable_region, snapshot)
        == zsf_glider::Decision::Unavailable, "nonterminated capture not compared");
    wchar_t embedded[5]{L'/', L'a', 0, L'c', 0}; unterminated.requested.data = embedded;
    check(zsf_glider::decide(g_glider_binding, &unterminated, is_readable_region, snapshot)
        == zsf_glider::Decision::Unavailable, "embedded nul not compared as truncated path");
    g_glider_guard_enabled.store(true); g_bridge_operational.store(false);
    const auto inactive_formats = format_calls; apply(&b, good_class);
    check(format_calls == inactive_formats, "inactive bridge never reads native state");
    g_bridge_operational.store(true); g_bridge_retired.store(true); apply(&b, good_class);
    check(format_calls == inactive_formats, "retired bridge passes through without helper calls");
    g_bridge_retired.store(false); g_bridge_operational.store(false);
    std::puts("GLIDER_POLICY PASS reorder=both clear=true redirects=true registers=4 invalid_data=fail_open expiry=true allocator=paired no_lua=true");
}

static void generic_glider_policy_tests()
{
    // Deliberately synthetic paths: this checks species/tier independence of
    // the common completion guard, not the existence or gameplay of any asset.
    constexpr const wchar_t* paths[] = {
        L"/Contract/Gliders/PalOne_Tier1",
        L"/Contract/Gliders/PalOne_Tier2",
        L"/Contract/Gliders/PalTwo",
        L"/Contract/Gliders/Equipment",
    };
    g_glider_binding = {1, 2, 0x100, weak_valid, weak_get, path_string, free_string};
    g_glider_apply_original = original;
    g_bridge_operational.store(true); g_bridge_retired.store(false);
    g_glider_guard_enabled.store(true); alive = true; formatter_fault = 0;
    for (std::size_t i = 0; i < std::size(paths); ++i)
    {
        auto older = capture(paths[i]), current = capture(paths[(i + 1) % std::size(paths)]);
        select(paths[(i + 1) % std::size(paths)]);
        const auto writes_before = writes, calls_before = originals;
        apply(&older, reinterpret_cast<void*>(0x40000));
        check(writes == writes_before && originals == calls_before,
            "non-Eagle stale pal/tier/equipment completion cannot overwrite selection");
        apply(&current, reinterpret_cast<void*>(0x50000));
        check(writes == writes_before + 1 && originals == calls_before + 1,
            "non-Eagle currently selected path is allowed");
    }
    g_bridge_operational.store(false);
    std::puts("GLIDER_GENERIC_POLICY PASS synthetic_paths=4 species_id_required=false tier_switch=true equipment_switch=true stale_no_write=true current_allowed=true");
}

static void discovery_tests(const wchar_t* executable)
{
    // Read and relocate a PRIVATE, NONEXECUTABLE image. No game process, game
    // helper call, on-disk executable write or injection occurs in this test.
    std::ifstream input(std::filesystem::path(executable), std::ios::binary);
    check(input.good(), "shipping image input");
    std::vector<unsigned char> raw((std::istreambuf_iterator<char>(input)), {});
    check(raw.size() > sizeof(IMAGE_DOS_HEADER), "raw DOS header");
    IMAGE_DOS_HEADER dos{}; std::memcpy(&dos, raw.data(), sizeof(dos));
    check(dos.e_lfanew > 0 && static_cast<std::size_t>(dos.e_lfanew) + sizeof(IMAGE_NT_HEADERS64) <= raw.size(), "raw PE bounds");
    IMAGE_NT_HEADERS64 nt{}; std::memcpy(&nt, raw.data() + dos.e_lfanew, sizeof(nt));
    check(nt.OptionalHeader.SizeOfImage > 0 && nt.OptionalHeader.SizeOfImage < 512 * 1024 * 1024, "private image limit");
    std::vector<unsigned char> memory(nt.OptionalHeader.SizeOfImage);
    check(nt.OptionalHeader.SizeOfHeaders <= raw.size() && nt.OptionalHeader.SizeOfHeaders <= memory.size(), "raw headers bounds");
    std::memcpy(memory.data(), raw.data(), nt.OptionalHeader.SizeOfHeaders);
    zsf_glider::Image image;
    check(image.open(memory.data(), memory.size()), "PE image layout");
    for (unsigned i = 0; i < image.count; ++i)
    {
        const auto& section = image.sections[i];
        check(section.PointerToRawData <= raw.size() && section.SizeOfRawData <= raw.size() - section.PointerToRawData
            && image.contains(section.VirtualAddress, section.SizeOfRawData), "raw section bounds");
        std::memcpy(memory.data() + section.VirtualAddress, raw.data() + section.PointerToRawData, section.SizeOfRawData);
    }
    const auto delta = reinterpret_cast<std::uintptr_t>(memory.data()) - nt.OptionalHeader.ImageBase;
    const auto& directory = nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_BASERELOC];
    check(image.contains(directory.VirtualAddress, directory.Size), "relocation directory bounds");
    std::size_t offset = directory.VirtualAddress, end = offset + directory.Size;
    while (offset < end)
    {
        IMAGE_BASE_RELOCATION block{};
        check(image.read(offset, block) && block.SizeOfBlock >= 8 && block.SizeOfBlock <= end - offset, "relocation block");
        for (std::size_t slot = offset + 8; slot < offset + block.SizeOfBlock; slot += 2)
        {
            std::uint16_t entry{}; check(image.read(slot, entry), "relocation slot");
            if ((entry >> 12) == IMAGE_REL_BASED_ABSOLUTE) continue;
            check((entry >> 12) == IMAGE_REL_BASED_DIR64, "supported relocation type");
            const auto target = block.VirtualAddress + (entry & 0xFFF);
            std::uintptr_t value{}; check(image.read(target, value), "relocation target");
            value += delta; std::memcpy(memory.data() + target, &value, sizeof(value));
        }
        offset += block.SizeOfBlock;
    }
    zsf_glider::Binding binding;
    const auto start = std::chrono::steady_clock::now();
    check(zsf_glider::discover(image, binding), "current shipping request/callback/capture/helpers resolve");
#if ZSF_GLIDER_CAUSE_TRACE
    std::size_t trace_copy{};
    check(zsf_glider_trace::resolve_copy(image, binding, trace_copy), "current glider-specific clone ABI resolves");
    const auto copy_first = memory[trace_copy]; memory[trace_copy] ^= 1;
    std::size_t invalid_copy{};
    check(!zsf_glider_trace::resolve_copy(image, binding, invalid_copy), "unknown clone layout refused");
    memory[trace_copy] = copy_first;
#endif
    const auto elapsed = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    std::printf("GLIDER_DISCOVERY PASS request_rva=0x%llX apply_rva=0x%llX path_offset=0x%llX scan_ms=%.2f\n",
        static_cast<unsigned long long>(binding.request_rva), static_cast<unsigned long long>(binding.apply_rva),
        static_cast<unsigned long long>(binding.path_offset), elapsed);
    const auto base_binding = binding;
    auto* request = memory.data() + base_binding.request_rva;
    const auto signature = std::vector<unsigned char>(request, request + zsf_glider::kRequestPattern.size());
    request[0] ^= 1;
    check(!zsf_glider::discover(image, binding) && !binding.weak_get, "unknown signature has no binding");
    request[0] ^= 1;
    // Simulate a relocated function without changing its captured layout.
    const std::size_t shift = 0x1000;
    auto* relocated = request + shift;
    const auto saved = std::vector<unsigned char>(relocated, relocated + signature.size());
    std::memcpy(relocated, signature.data(), signature.size());
    check(!zsf_glider::discover(image, binding), "ambiguous signature rejected");
    for (auto relative : {0x1F, 0x36, 0x47, 0x8C, 0x9F, 0xD1, 0xDC, 0xEC, 0x114, 0x15C, 0x16B})
    {
        std::int32_t displacement{}; std::memcpy(&displacement, relocated + relative, 4);
        displacement -= static_cast<std::int32_t>(shift); std::memcpy(relocated + relative, &displacement, 4);
    }
    request[0] ^= 1;
    check(zsf_glider::discover(image, binding) && binding.request_rva == base_binding.request_rva + shift
        && binding.apply_rva == base_binding.apply_rva, "function movement resolves dynamically, no fixed RVA");
    std::memcpy(request, signature.data(), signature.size()); std::memcpy(relocated, saved.data(), saved.size());
    std::int32_t member{}; std::memcpy(&member, request + 0x29, 4); member += 8;
    std::memcpy(request + 0x29, &member, 4);
    check(zsf_glider::discover(image, binding) && binding.path_offset == base_binding.path_offset + 8, "path member comes from verified native operand");
    std::memcpy(request, signature.data(), signature.size());
    memory[base_binding.apply_rva + 0x86] ^= 8;
    check(!zsf_glider::discover(image, binding), "changed class write layout disables guard");
    memory[base_binding.apply_rva + 0x86] ^= 8;
    check(zsf_glider::discover(image, binding), "private fixture restored");
    std::puts("GLIDER_RESOLVER_CONTRACT PASS relocated_image=true moved_function=true duplicate=disabled unknown_layout=disabled no_game_code_executed=true");
}

static void trampoline_test()
{
    auto* code = static_cast<unsigned char*>(VirtualAlloc(nullptr, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE));
    check(code != nullptr, "private trampoline fixture");
    const unsigned char prefix[]{0x48,0x85,0xD2,0x0F,0x84,0,0,0,0};
    std::memcpy(code, prefix, sizeof(prefix));
    std::memcpy(code + 9, zsf_glider::kApplyPrologue, sizeof(zsf_glider::kApplyPrologue));
    // Store RDX/R8/R9, restore the displaced prologue, return. RCX is the output buffer.
    const unsigned char body[]{0x48,0x89,0x11,0x4C,0x89,0x41,0x08,0x4C,0x89,0x49,0x10,
        0x48,0x8B,0x5C,0x24,0x30,0x48,0x83,0xC4,0x20,0x5F,0xC3};
    const auto body_start = 9 + sizeof(zsf_glider::kApplyPrologue);
    std::memcpy(code + body_start, body, sizeof(body));
    const auto skip = static_cast<std::int32_t>(body_start + sizeof(body) - 1 - 9);
    std::memcpy(code + 5, &skip, 4);
    g_game_base = code; g_game_size = 4096; g_bridge_operational.store(false);
    check(install_inline_hook(g_glider_apply_hook, 9, zsf_glider::kApplyPrologue, sizeof(zsf_glider::kApplyPrologue),
        reinterpret_cast<void*>(&glider_apply_hook), g_glider_apply_original), "exact 13-byte hook install");
    auto entry = reinterpret_cast<GliderApplyFunction>(code);
    void* output[3]{};
    entry(output, reinterpret_cast<void*>(11), reinterpret_cast<void*>(22), reinterpret_cast<void*>(33));
    check(output[0] == reinterpret_cast<void*>(11) && output[1] == reinterpret_cast<void*>(22)
        && output[2] == reinterpret_cast<void*>(33), "real detour/trampoline preserves incoming arguments");
    entry(output, nullptr, nullptr, nullptr);
    check(output[0] == reinterpret_cast<void*>(11), "original null branch bypasses prologue unchanged");
    // Exercise the real machine-code adapter AFTER helper calls have clobbered
    // volatile registers, not only its inactive fast path.
    constexpr auto live_path = L"/Game/Pal/Glider/BP_Glider_Eagle_Tier1.BP_Glider_Eagle_Tier1_C";
    auto live = capture(live_path); select(live_path);
    g_bridge_operational.store(true); g_glider_guard_enabled.store(true);
    entry(&live, reinterpret_cast<void*>(77), reinterpret_cast<void*>(88), reinterpret_cast<void*>(99));
    std::memcpy(output, &live, sizeof(output));
    check(output[0] == reinterpret_cast<void*>(77) && output[1] == reinterpret_cast<void*>(88)
        && output[2] == reinterpret_cast<void*>(99), "active native helper path preserves all four registers");
    live = capture(live_path); select(L"/Game/Pal/Glider/BP_Glider_Good.BP_Glider_Good_C");
    entry(&live, reinterpret_cast<void*>(77), reinterpret_cast<void*>(88), reinterpret_cast<void*>(99));
    check(live.index == 1 && live.serial == 100, "real stale detour returns before original writes");
    shutdown_bridge();
    entry(output, reinterpret_cast<void*>(44), reinterpret_cast<void*>(55), reinterpret_cast<void*>(66));
    check(output[0] == reinterpret_cast<void*>(44) && output[2] == reinterpret_cast<void*>(66), "retired trampoline remains callable");
    std::puts("GLIDER_TRAMPOLINE PASS exact_prologue=true null_branch=true four_registers=true active_helpers=true stale_no_write=true retirement_passthrough=true");
}
int wmain(int argc, wchar_t** argv)
{
    check(argc == 2, "provide the current shipping executable for read-only signature validation");
    policy_tests(); generic_glider_policy_tests(); discovery_tests(argv[1]); trampoline_test();
    std::puts("GLIDER_CONTRACT PASS");
}
