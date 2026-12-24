#pragma once
#include <array>
#include <cstdint>

namespace zsf_glider
{
    // Audited against the current shipping executable; addresses and external
    // rel32 displacements are NOT part of the signature. Unknown layouts must
    // disable this optional guard. See docs/10_GLIDER_INITIAL_WRITER_AUDIT_20260905.md.
    template <std::size_t N> constexpr auto pattern(const char (&text)[N])
    {
        static_assert((N - 1) % 3 == 0);
        std::array<std::int16_t, (N - 1) / 3> result{};
        auto hex = [](char c) { return c <= '9' ? c - '0' : c - 'A' + 10; };
        for (std::size_t i = 0; i < result.size(); ++i)
            result[i] = text[i * 3] == '?' ? -1
                : static_cast<std::int16_t>(hex(text[i * 3]) * 16 + hex(text[i * 3 + 1]));
        return result;
    }
    constexpr auto kRequestPattern = pattern(
        "48 89 5C 24 20 55 56 57 41 56 41 57 48 8D 6C 24 "
        "C9 48 81 EC 00 01 00 00 48 8B D9 45 33 FF E8 ?? "
        "?? ?? ?? 4C 8B F0 48 8D B3 ?? ?? ?? ?? 48 8D 4E "
        "?? 48 8D 55 8F E8 ?? ?? ?? ?? 90 4C 89 7D 67 48 "
        "8B D3 48 8D 4D 67 E8 ?? ?? ?? ?? 48 8D 45 A7 48 "
        "89 45 6F 48 8B 45 67 48 89 44 24 40 48 8D 4C 24 "
        "48 48 89 4D 77 41 8B D7 48 89 54 24 48 48 8B 5D "
        "97 48 8B 7D 8F 89 5D 87 85 DB 75 05 41 8B CF EB "
        "32 45 33 C0 8B D3 48 8D 4C 24 48 E8 ?? ?? ?? ?? "
        "4C 63 C3 4D 03 C0 48 8B D7 48 8B 4C 24 48 E8 ?? "
        "?? ?? ?? 8B 4D 8B 8B 5D 87 48 8B 54 24 48 48 8B "
        "44 24 40 4C 89 7D B7 48 89 45 CF 48 89 55 D7 4C "
        "89 7C 24 48 89 5D DF 89 4D E3 4C 89 7D 87 48 8D "
        "05 ?? ?? ?? ?? 48 89 45 C7 48 8D 05 ?? ?? ?? ?? "
        "48 89 45 A7 48 8B D6 48 8D 4D F7 E8 ?? ?? ?? ?? "
        "90 C6 44 24 38 00 C6 44 24 30 00 C6 44 24 28 00 "
        "44 89 7C 24 20 4C 8D 4D A7 4C 8B C0 48 8D 55 E7 "
        "49 8B CE E8 ?? ?? ?? ?? 90 48 8B 5D EF 48 85 DB "
        "74 2F BF FF FF FF FF 8B C7 F0 0F C1 43 08 83 F8 "
        "01 75 1E 48 8B 03 48 8B CB FF 10 F0 0F C1 7B 0C "
        "83 FF 01 75 0C 48 8B 03 8B D7 48 8B CB FF 50 08 "
        "90 48 8B 4C 24 48 48 85 C9 74 06 E8 ?? ?? ?? ?? "
        "90 48 8B 4D 8F 48 85 C9 74 06 E8 ?? ?? ?? ?? 90 "
        "48 8B 9C 24 48 01 00 00 48 81 C4 00 01 00 00 41 "
        "5F 41 5E 5F 5E 5D C3 ");
    // 1.1.1 keeps the audited callback: same weak/class checks, selected class
    // (+0x130), actor (+0xF0) and actor-created delegate (+0xC0). Only the
    // trailing component flag moved (+0x140 -> +0x168). Keep the whole layout
    // exact; the detour still runs before its first write.
    constexpr auto kApplyPattern = pattern(
        "48 85 D2 0F 84 42 01 00 00 48 89 5C 24 08 57 48 "
        "83 EC 20 48 8B FA 48 8B D9 E8 ?? ?? ?? ?? 48 85 "
        "C0 0F 84 1A 01 00 00 48 8D 50 30 48 63 40 38 3B "
        "47 38 7F 11 48 8B C8 48 8B 47 30 48 39 14 C8 75 "
        "04 B0 01 EB 02 32 C0 84 C0 0F 84 F2 00 00 00 48 "
        "8B CB E8 ?? ?? ?? ?? 84 C0 0F 84 E2 00 00 00 48 "
        "8B CB E8 ?? ?? ?? ?? 48 8B D8 48 85 C0 0F 84 CE "
        "00 00 00 F7 40 08 00 00 00 60 0F 85 C1 00 00 00 "
        "48 8B D7 48 89 B8 30 01 00 00 48 8B C8 E8 ?? ?? "
        "?? ?? E8 ?? ?? ?? ?? 48 85 C0 74 24 48 8D 50 30 "
        "48 63 40 38 3B 47 38 7F 11 48 8B C8 48 8B 47 30 "
        "48 39 14 C8 75 04 B0 01 EB 02 32 C0 84 C0 75 02 "
        "33 FF 48 8B D7 48 8B CB E8 ?? ?? ?? ?? 48 8D 8B "
        "C0 00 00 00 48 89 83 F0 00 00 00 48 8D 54 24 38 "
        "48 89 44 24 38 E8 ?? ?? ?? ?? 48 8B 83 F0 00 00 "
        "00 48 85 C0 74 2D 80 B8 00 03 00 00 00 74 24 80 "
        "B8 02 03 00 00 00 74 1B 45 33 C0 B2 01 48 8B CB "
        "E8 ?? ?? ?? ?? 48 8B 8B F0 00 00 00 E8 ?? ?? ?? "
        "?? EB 0D 45 33 C0 33 D2 48 8B CB E8 ?? ?? ?? ?? "
        "80 BB 68 01 00 00 00 74 08 48 8B CB E8 ?? ?? ?? "
        "?? 48 8B 5C 24 30 48 83 C4 20 5F C3 ");
    constexpr auto kPathStringPattern = pattern(
        "48 89 5C 24 10 48 89 74 24 18 57 48 83 EC 40 33 "
        "F6 48 8B DA 89 74 24 50 48 8B 01 48 89 44 24 50 "
        "48 85 C0 75 14 48 89 74 24 20 48 8D 44 24 20 48 "
        "89 74 24 28 8D 7E 01 EB 14 48 8D 54 24 30 48 8D "
        "4C 24 50 E8 ?? ?? ?? ?? BF 02 00 00 00 48 89 33 "
        "48 8B 08 48 89 0B 48 89 30 8B 48 08 89 4B 08 8B "
        "48 0C 89 4B 0C 48 89 70 08 40 F6 C7 02 74 12 48 "
        "8B 4C 24 30 83 E7 FD 48 85 C9 74 05 E8 ?? ?? ?? "
        "?? 40 F6 C7 01 74 0F 48 8B 4C 24 20 48 85 C9 74 "
        "05 E8 ?? ?? ?? ?? 48 8B 74 24 60 48 8B C3 48 8B "
        "5C 24 58 48 83 C4 40 5F C3 ");
    // Patch AFTER test rdx / relative je. These 13 bytes are complete,
    // relocation-free instructions; never copy the relative branch to a trampoline.
    constexpr std::size_t kApplyPatchOffset = 9;
    constexpr unsigned char kApplyPrologue[]{
        0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x48,0x8B,0xFA};
}
