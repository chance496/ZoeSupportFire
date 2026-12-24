#pragma once
#include "glider_load_guard.hpp"

namespace zsf_glider_trace
{
    constexpr auto kCopyPattern = zsf_glider::pattern(
        "48 89 5C 24 18 48 89 6C 24 20 56 57 41 56 48 83 "
        "EC 20 48 8D 7A 10 48 89 7C 24 40 48 8D 05 ?? ?? "
        "?? ?? 48 89 07 48 8B 41 08 48 89 47 08 48 8D 5F "
        "10 48 89 5C 24 48 33 C0 48 89 03 48 63 71 18 48 "
        "8B 69 10 89 73 08 85 F6 75 05 89 43 0C EB 1F 45 "
        "33 C0 8B D6 48 8B CB E8 ?? ?? ?? ?? 4C 8B C6 4D "
        "03 C0 48 8B D5 48 8B 0B E8 ?? ?? ?? ?? 90 48 8D "
        "05 ?? ?? ?? ?? 48 89 07 48 8D 47 08 48 8B 5C 24 "
        "50 48 8B 6C 24 58 48 83 C4 20 41 5E 5F 5E C3 ");
    // Complete relocation-free prologues only. The clone returns Capture*,
    // while request has no result; all four input registers are preserved.
    constexpr unsigned char kRequestPrologue[]{0x48,0x89,0x5C,0x24,0x20,
        0x55,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24,0xC9};
    constexpr unsigned char kCopyPrologue[]{0x48,0x89,0x5C,0x24,0x18,
        0x48,0x89,0x6C,0x24,0x20,0x56,0x57,0x41,0x56};
    bool resolve_copy(const zsf_glider::Image& image,
        const zsf_glider::Binding& binding, std::size_t& copy_rva)
    {
        copy_rva = 0;
        const auto vtable = image.relative(binding.request_rva + 0xD1);
        std::uintptr_t copy{};
        if (!vtable || !image.read(vtable, copy)
            || copy < reinterpret_cast<std::uintptr_t>(image.base)) return false;
        const auto candidate = copy - reinterpret_cast<std::uintptr_t>(image.base);
        if (!image.matches(candidate, kCopyPattern)
            || image.relative(candidate + 0x71) != vtable) return false;
        copy_rva = candidate;
        return true;
    }
    constexpr unsigned kLimit = 128;
    struct Request
    {
        std::uintptr_t component{};
        std::int32_t index{}, serial{};
        wchar_t path[zsf_glider::kMaxPath]{};
        bool captured{}, conflicting{}, completed{}, ended{};
    };
    struct Match { unsigned candidate{}, count{}; bool incomplete{}; };
    struct Ledger
    {
        Request requests[kLimit]{};
        unsigned count{};
        bool incomplete{};
        unsigned begin(std::uintptr_t component)
        {
            if (count == kLimit) { incomplete = true; return 0; }
            requests[count].component = component;
            return ++count;
        }
        bool bind(unsigned id, const zsf_glider::Snapshot& snapshot)
        {
            if (id == 0 || id > count || snapshot.serial <= 0 || !snapshot.requested[0]) return false;
            auto& request = requests[id - 1];
            if (request.captured)
            {
                if (request.index != snapshot.index || request.serial != snapshot.serial
                    || std::wcscmp(request.path, snapshot.requested) != 0)
                { request.conflicting = true; incomplete = true; return false; }
                return !request.conflicting;
            }
            request.index = snapshot.index; request.serial = snapshot.serial;
            std::memcpy(request.path, snapshot.requested, sizeof(request.path));
            request.captured = true;
            return true;
        }
        void end(unsigned id)
        {
            if (id && id <= count)
            {
                requests[id - 1].ended = true;
                if (!requests[id - 1].captured) incomplete = true;
            }
        }
        Match match(const zsf_glider::Snapshot& snapshot)
        {
            Match result{}; result.incomplete = incomplete;
            for (unsigned i = 0; i < count; ++i)
            {
                const auto& request = requests[i];
                if (!request.captured || request.conflicting || request.completed) continue;
                if (request.index == snapshot.index && request.serial == snapshot.serial
                    && std::wcscmp(request.path, snapshot.requested) == 0)
                { result.candidate = i + 1; ++result.count; }
            }
            // This is a unique PENDING KEY candidate, never a token supplied
            // by the game. Do not guess FIFO when identical requests overlap.
            if (result.count != 1 || result.incomplete) result.candidate = 0;
            if (result.candidate) requests[result.candidate - 1].completed = true;
            return result;
        }
    };
}
