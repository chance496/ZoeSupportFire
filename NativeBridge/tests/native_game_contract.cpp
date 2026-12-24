// Checks the CURRENT shipping file as nonexecuting data. In particular, short
// hook prologues alone do not prove a function's identity or reflected layout.
#include "../zoe_damage_bridge.cpp"
#include <filesystem>
#include <fstream>
#include <type_traits>
#include <vector>

static void check(bool value, const char* message)
{
    if (!value) { std::fprintf(stderr, "NATIVE_GAME_CONTRACT FAIL %s\n", message); std::exit(1); }
}
static std::vector<unsigned char> memory;
static zsf_glider::Image image;
static std::uintptr_t preferred_base;
template<class T> static T read(std::size_t rva)
{
    T value{}; check(image.read(rva, value), "bounded current image read"); return value;
}
static bool name_is(std::size_t record, const char* name)
{
    const auto address = read<std::uintptr_t>(record);
    return address >= preferred_base && image.contains(address - preferred_base, std::strlen(name) + 1)
        && std::memcmp(memory.data() + address - preferred_base, name, std::strlen(name) + 1) == 0;
}
template<std::size_t N> static void signature(std::size_t rva, const unsigned char (&bytes)[N])
{
    check(image.executable(rva, N) && std::memcmp(memory.data() + rva, bytes, N) == 0,
        "hook/owner prologue matches the current shipping function");
}
static void call(std::size_t rva, std::size_t target)
{
    check(read<unsigned char>(rva) == 0xE8 && image.relative(rva + 1) == target,
        "native call relationship identifies the intended function");
}
static void jump(std::size_t rva, std::size_t target)
{
    check(read<unsigned char>(rva) == 0xE9 && image.relative(rva + 1) == target,
        "native tail jump identifies the intended function");
}
static void property(std::size_t record, const char* name, std::uint32_t kind, std::size_t expected)
{
    check(name_is(record, name) && read<std::uint64_t>(record + 16) == 0x0010000000020005ULL
        && read<std::uint32_t>(record + 24) == kind, "current PalDamageInfo property name/type/flags");
    std::size_t actual = read<std::uint32_t>(record + 56);
    if (kind == 0x4C)
    {
        // A generated bool setter encodes its offset; it is never called.
        const auto setter = read<std::uintptr_t>(record + 72) - preferred_base;
        check(image.executable(setter, 8) && read<unsigned char>(setter) == 0xC6,
            "bool setter is a bounded store instruction");
        if (read<unsigned char>(setter + 1) == 0x41)
        {
            actual = read<unsigned char>(setter + 2);
            check(read<unsigned char>(setter + 3) == 1 && read<unsigned char>(setter + 4) == 0xC3,
                "bool setter disp8 native bool contract");
        }
        else
        {
            check(read<unsigned char>(setter + 1) == 0x81, "bool setter uses audited disp32 encoding");
            actual = read<std::uint32_t>(setter + 2);
            check(read<unsigned char>(setter + 6) == 1 && read<unsigned char>(setter + 7) == 0xC3,
                "bool setter disp32 native bool contract");
        }
    }
    if (actual != expected)
    {
        std::fprintf(stderr, "property=%s reflected=0x%llX bridge=0x%llX\n", name,
            static_cast<unsigned long long>(actual), static_cast<unsigned long long>(expected));
        check(false, "current reflected offset differs from bridge access");
    }
}
int wmain(int argc, wchar_t** argv)
{
    check(argc == 2, "provide current shipping executable");
    std::ifstream input(std::filesystem::path(argv[1]), std::ios::binary);
    check(input.good(), "shipping image input");
    const std::vector<unsigned char> raw((std::istreambuf_iterator<char>(input)), {});
    check(raw.size() >= sizeof(IMAGE_DOS_HEADER), "raw DOS bounds");
    IMAGE_DOS_HEADER dos{}; std::memcpy(&dos, raw.data(), sizeof(dos));
    check(dos.e_lfanew > 0 && static_cast<std::size_t>(dos.e_lfanew) + sizeof(IMAGE_NT_HEADERS64) <= raw.size(), "raw PE bounds");
    IMAGE_NT_HEADERS64 nt{}; std::memcpy(&nt, raw.data() + dos.e_lfanew, sizeof(nt));
    check(nt.FileHeader.TimeDateStamp == kExpectedTimestamp && nt.OptionalHeader.SizeOfImage == kExpectedImageSize,
        "shipping identity matches bridge profile");
    preferred_base = nt.OptionalHeader.ImageBase;
    memory.resize(nt.OptionalHeader.SizeOfImage);
    check(nt.OptionalHeader.SizeOfHeaders <= raw.size() && nt.OptionalHeader.SizeOfHeaders <= memory.size(), "header size");
    std::memcpy(memory.data(), raw.data(), nt.OptionalHeader.SizeOfHeaders);
    const auto table = static_cast<std::size_t>(dos.e_lfanew) + sizeof(nt);
    check(table + nt.FileHeader.NumberOfSections * sizeof(IMAGE_SECTION_HEADER) <= raw.size(), "section table bounds");
    for (unsigned index = 0; index < nt.FileHeader.NumberOfSections; ++index)
    {
        IMAGE_SECTION_HEADER section{}; std::memcpy(&section, raw.data() + table + index * sizeof(section), sizeof(section));
        check(section.PointerToRawData + static_cast<std::uint64_t>(section.SizeOfRawData) <= raw.size()
            && section.VirtualAddress + static_cast<std::uint64_t>(section.SizeOfRawData) <= memory.size(), "section data bounds");
        std::memcpy(memory.data() + section.VirtualAddress, raw.data() + section.PointerToRawData, section.SizeOfRawData);
    }
    check(image.open(memory.data(), memory.size()), "private nonexecuting image opens");
    signature(kDamageEntryRva, kDamageEntrySignature); signature(kResolveOwnerRva, kResolveOwnerSignature);
    signature(kPlayActionRva, kPlayActionSignature); signature(kPlayActionByTypeRva, kPlayActionByTypeSignature);
    signature(kAdvanceActionQueueRva, kAdvanceActionQueueSignature); signature(kDamagePopupRva, kDamagePopupSignature);

    // FNativeFunctionRegistrar name/exec table, then the exec's actual call.
    check(name_is(0x6EAFEE0, "PlayAction") && read<std::uintptr_t>(0x6EAFEE8) - preferred_base == 0x2813CB0,
        "PlayAction registered exec identity");
    check(name_is(0x6EAFF20, "PlayActionByType") && read<std::uintptr_t>(0x6EAFF28) - preferred_base == 0x2813D80,
        "PlayActionByType registered exec identity");
    check(name_is(0x70116B8, "AddDamagePopUp") && read<std::uintptr_t>(0x70116C0) - preferred_base == 0x28EE1E0,
        "AddDamagePopUp registered exec identity");
    call(0x2813D64, kPlayActionRva); call(0x2813E35, kPlayActionByTypeRva);

    // 1.1 popup contract: the reflected route clears the deferred flag in R9B
    // and falls into the hooked body. The damage route passes the flag, keeps
    // the returned id (initially -1) and resolves it after damage is applied,
    // so a detour that drops R9 or RAX would corrupt the displayed number.
    constexpr std::size_t popup_thunk_rva = 0x2EE73F0;
    call(0x28EE2BF, popup_thunk_rva); call(0x2C5562D, popup_thunk_rva);
    check(image.matches(popup_thunk_rva, zsf_glider::pattern("45 33 C9 ")), "popup thunk clears the deferred flag");
    jump(popup_thunk_rva + 3, kDamagePopupRva);
    check(image.matches(0x33F3B66, zsf_glider::pattern("49 C7 C4 FF FF FF FF "))
        && image.matches(0x33F3CD2, zsf_glider::pattern("45 0F B6 CF "))
        && image.matches(0x33F3CEA, zsf_glider::pattern("45 84 FF 74 06 48 8B FB 4C 8B E0 ")),
        "damage route passes R9B and keeps the popup id returned in RAX");
    call(0x33F3CE5, kDamagePopupRva); call(0x33F3D6A, 0x2C56060); call(0x33F3D7A, 0x2EEBD40);
    static_assert(std::is_same_v<DamagePopupFunction,
        std::uint64_t(__fastcall*)(void*, void*, void*, void*)>);
    static_assert(kNoDamagePopupId == 0xFFFFFFFFFFFFFFFFULL);

    // Current 1.1.1 stamina route: registered SetSP exec passes the raw
    // eight-byte FixedPoint64 in RDX to the native body. The actual mounted
    // PlaySkill caller subtracts before calling this same body directly,
    // bypassing reflected exec hooks and the movement infinity-SP flag.
    constexpr std::size_t set_sp_rva = 0x2C5D060;
    constexpr unsigned char set_sp_prologue[]{
        0x48,0x89,0x5C,0x24,0x10,0x57,0x48,0x83,0xEC,0x40,
        0x48,0x83,0xB9,0x78,0x01,0x00,0x00,0x00,
    };
    static_assert(kSetSPRva == set_sp_rva && kCurrentSPOffset == 0x4B0);
    static_assert(sizeof(kSetSPSignature) == sizeof(set_sp_prologue));
    check(std::memcmp(kSetSPSignature, set_sp_prologue, sizeof(set_sp_prologue)) == 0,
        "bridge SetSP displaced bytes equal the audited complete instruction span");
    signature(set_sp_rva, set_sp_prologue);
    check(name_is(0x6FC7470, "SetSP")
        && read<std::uintptr_t>(0x6FC7478) - preferred_base == 0x28C2D10,
        "SetSP registered exec identity");
    call(0x28C2D80, set_sp_rva);
    check(image.matches(0x28C2D6B, zsf_glider::pattern("48 8B 54 24 38 "))
        && image.matches(0x28C2D7D, zsf_glider::pattern("48 8B CF ")),
        "SetSP ABI passes this in RCX and raw signed FixedPoint64 in RDX");
    check(name_is(0x6FC6FF0, "GetSP")
        && read<std::uintptr_t>(0x6FC6FF8) - preferred_base == 0x28C10B0,
        "GetSP registered exec identity");
    call(0x28C10D3, 0x2C4BD50);
    check(image.matches(0x2C4BD50, zsf_glider::pattern("48 8B 81 B0 04 00 00 48 89 02 48 8B C2 C3 "))
        && name_is(0x6FC1A40, "SP") && read<std::uint32_t>(0x6FC1A40 + 24) == 0x19
        && read<std::uint64_t>(0x6FC1A40 + 16) == 0x0040000000002000ULL
        && read<std::uint32_t>(0x6FC1A40 + 56) == 0x4B0,
        "SP raw eight-byte field agrees between current getter and reflection");
    check(name_is(0x6FC0890, "bIsInfinitySP") && name_is(0x6FC08E0, "IsSPOverheat")
        && read<std::uint32_t>(0x6FC0890 + 24) == 0x4C
        && read<std::uint32_t>(0x6FC08E0 + 24) == 0x4C
        && image.matches(read<std::uintptr_t>(0x6FC0890 + 72) - preferred_base,
            zsf_glider::pattern("C6 81 C8 00 00 00 01 C3 "))
        && image.matches(read<std::uintptr_t>(0x6FC08E0 + 72) - preferred_base,
            zsf_glider::pattern("C6 81 C9 00 00 00 01 C3 ")),
        "SP infinity and overheat flags corroborated by current generated setters");
    check(image.matches(set_sp_rva + 0x74, zsf_glider::pattern("C6 87 C9 00 00 00 01 "))
        && image.matches(set_sp_rva + 0xDE, zsf_glider::pattern("48 8D 8F B0 04 00 00 ")),
        "SetSP body owns overheat and SP writes after interception boundary");
    check(name_is(0x72F0470, "PlaySkill")
        && read<std::uintptr_t>(0x72F0478) - preferred_base == 0x2A98270,
        "mounted PlaySkill registered exec identity");
    call(0x2A982E6, 0x320F8C0);
    check(name_is(0x709A7C0, "RideWazaStaminaRate")
        && read<std::uint32_t>(0x709A7C0 + 24) == 0xA
        && read<std::uint32_t>(0x709A7C0 + 56) == 0x3A8
        && image.matches(0x320FA3A, zsf_glider::pattern("F3 0F 59 B1 A8 03 00 00 ")),
        "PlaySkill reads current global RideWazaStaminaRate field");
    call(0x320FA6D, 0x2C4BD50); call(0x320FA80, 0x3468830);
    check(image.matches(0x346883B,
        zsf_glider::pattern("F3 48 0F 2A 02 F3 0F 5C C2 F3 48 0F 2C C0 48 89 01 ")),
        "skill cost subtracts from signed raw SP before SetSP");
    call(0x320FA8B, set_sp_rva);
    // Every damage route (authority wrapper, interface, multiplayer and the
    // in-body redirect) still converges on the hooked implementation.
    call(0x2C55E01, kDamageEntryRva); call(0x2C560E2, kDamageEntryRva); call(0x2C56398, kDamageEntryRva);
    jump(0x2C55ACA, kDamageEntryRva); jump(0x2C560B6, kDamageEntryRva);
    call(kDamageEntryRva + 0x8F, kResolveOwnerRva); call(kDamageEntryRva + 0x165, kResolveOwnerRva);
    check(image.matches(kAdvanceActionQueueRva + 0x141, zsf_glider::pattern(
        "48 8B 8E 78 01 00 00 0F 29 74 24 30 48 8B 01 48 89 86 70 01 00 00 8B 86 80 01 00 00 ")),
        "stock queue reads pending data, writes current action and reads pending count");
    check(read<std::uint32_t>(kAdvanceActionQueueRva + 0x144) == kActionQueueDataOffset
        && read<std::uint32_t>(kAdvanceActionQueueRva + 0x153) == kCurrentActionOffset
        && read<std::uint32_t>(kAdvanceActionQueueRva + 0x159) == kActionQueueCountOffset,
        "bridge queue offsets equal stock instruction operands");
    // The queue body is TickComponent: one vtable slot jumps to it, and it
    // ticks the running action before touching XMM1. The detour must therefore
    // declare and forward a float DeltaTime.
    constexpr std::size_t action_tick_slot = 0x6EAFC00;
    check(read<std::uintptr_t>(action_tick_slot) - preferred_base == 0x2BF50D0, "action component tick slot");
    jump(0x2BF50D0, kAdvanceActionQueueRva);
    check(image.matches(kAdvanceActionQueueRva + 0xC, zsf_glider::pattern("48 8B 89 70 01 00 00 48 85 C9 74 05 E8 "))
        && image.relative(kAdvanceActionQueueRva + 0x19) == 0x280EF80
        && image.matches(0x280EF97, zsf_glider::pattern("F3 0F 11 4C 24 38 ")),
        "queue body ticks the current action with DeltaTime from XMM1");
    static_assert(std::is_same_v<AdvanceActionQueueFunction,
        void(__fastcall*)(void*, float, void*, void*)>);

    property(0x6FFF500, "NativeDamageValue", 3, kNativeDamageOffset);
    property(0x6FFF540, "BasePower", 3, kBasePowerOffset);
    property(0x6FFF660, "IsBlowAttack", 0x4C, kBlowAttackOffset);
    property(0x6FFF6B0, "IsLeanBack", 0x4C, kLeanBackOffset);
    property(0x6FFF700, "BlowVelocity", 0x19, kBlowVelocityOffset);
    property(0x6FFF920, "Attacker", 0x12, kAttackerOffset);
    property(0x6FFFA10, "AttackType", 0x1E, kAttackTypeOffset);
    property(0x6FFFAB0, "WeaponType", 0x1E, kWeaponTypeOffset);
    property(0x6FFFB00, "HitLocation", 0x19, kHitLocationOffset);
    property(0x6FFFC70, "EffectType1", 0x1E, kEffectType1Offset);
    property(0x6FFFD90, "EffectType2", 0x1E, kEffectType2Offset);
    property(0x70000D0, "DamageReactionAnimationType", 0x1E, kDamageReactionOffset);
    property(0x70002B0, "CameraShake", 0x1E, kCameraShakeOffset);
    property(0x7000350, "ForceRagdollSize", 0x1E, kForceRagdollSizeOffset);
    property(0x70005C0, "statusID", 0x1E, kStatusIdOffset);
    property(0x7000740, "HumanStunType", 0x1E, kHumanStunOffset);
    property(0x7000790, "bIsExplosionDamage", 0x4C, kExplosionOffset);
    check(name_is(0x8B6ABC8, "PalDamageInfo") && read<std::uint32_t>(0x8B6ABD0) == 0x138,
        "current PalDamageInfo registered struct size");
    check(name_is(0x6FFF7A0, "BodyPartsType") && name_is(0x6FFFB50, "FoliageModelId")
        && read<std::uint32_t>(0x6FFF7A0 + 56) - kBlowVelocityOffset == kBlowVelocitySize
        && read<std::uint32_t>(0x6FFFB50 + 56) - kHitLocationOffset == kHitLocationSize,
        "vector copy spans end at the next current reflected member");
    std::printf("NATIVE_GAME_CONTRACT PASS profile=%s entries=7 registered_execs=6 call_edges=18 tail_jumps=4 damage_fields=17 queue_fields=3 stamina_route=true no_game_code_executed=true\n",
        ZSF_NativeGameProfileV1());
}
