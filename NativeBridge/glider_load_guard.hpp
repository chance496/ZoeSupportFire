#pragma once
#include "glider_load_signatures.hpp"
#include <cstring>
#include <cwchar>
#include <windows.h>

namespace zsf_glider
{
    struct EngineString { wchar_t* data; std::int32_t num, capacity; };
    struct Capture { std::int32_t index, serial; EngineString requested; };
    static_assert(sizeof(wchar_t) == 2 && sizeof(EngineString) == 16);
    static_assert(offsetof(Capture, requested) == 8 && sizeof(Capture) == 24);
    using WeakValid = bool (*)(const void*);
    using WeakGet = void* (*)(const void*);
    using PathString = EngineString* (*)(const void*, EngineString*);
    using EngineFree = void (*)(void*);
    using Readable = bool (*)(const void*, std::size_t);
    struct Binding
    {
        std::size_t request_rva{}, apply_rva{}, path_offset{};
        WeakValid weak_valid{};
        WeakGet weak_get{};
        PathString path_string{};
        EngineFree free_string{};
    };

    struct Image
    {
        unsigned char* base{};
        std::size_t size{};
        std::array<IMAGE_SECTION_HEADER, 96> sections{};
        unsigned count{};
        bool contains(std::size_t offset, std::size_t length) const
        { return offset <= size && length <= size - offset; }
        template <class T> bool read(std::size_t offset, T& value) const
        {
            if (!contains(offset, sizeof(T))) return false;
            std::memcpy(&value, base + offset, sizeof(T));
            return true;
        }
        bool open(unsigned char* address, std::size_t length)
        {
            base = address; size = length; count = 0;
            IMAGE_DOS_HEADER dos{};
            IMAGE_NT_HEADERS64 nt{};
            if (!base || !read(0, dos) || dos.e_magic != IMAGE_DOS_SIGNATURE
                || dos.e_lfanew < 0 || !read(dos.e_lfanew, nt)
                || nt.Signature != IMAGE_NT_SIGNATURE
                || nt.FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64
                || nt.OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC
                || nt.OptionalHeader.SizeOfImage != size
                || nt.FileHeader.SizeOfOptionalHeader != sizeof(IMAGE_OPTIONAL_HEADER64)
                || nt.FileHeader.NumberOfSections == 0
                || nt.FileHeader.NumberOfSections > sections.size()) return false;
            const auto table = static_cast<std::size_t>(dos.e_lfanew) + sizeof(nt);
            for (unsigned i = 0; i < nt.FileHeader.NumberOfSections; ++i)
            {
                if (!read(table + i * sizeof(IMAGE_SECTION_HEADER), sections[i])
                    || !contains(sections[i].VirtualAddress, sections[i].Misc.VirtualSize)) return false;
            }
            count = nt.FileHeader.NumberOfSections;
            return true;
        }
        bool executable(std::size_t rva, std::size_t length = 1) const
        {
            if (!contains(rva, length)) return false;
            for (unsigned i = 0; i < count; ++i)
            {
                const auto& section = sections[i];
                if ((section.Characteristics & IMAGE_SCN_MEM_EXECUTE) != 0
                    && rva >= section.VirtualAddress
                    && rva - section.VirtualAddress <= section.Misc.VirtualSize
                    && length <= section.Misc.VirtualSize - (rva - section.VirtualAddress)) return true;
            }
            return false;
        }
        template <std::size_t N> bool matches(std::size_t rva,
            const std::array<std::int16_t, N>& bytes) const
        {
            if (!executable(rva, N)) return false;
            for (std::size_t i = 0; i < N; ++i)
                if (bytes[i] >= 0 && base[rva + i] != bytes[i]) return false;
            return true;
        }
        // Offset of a rel32 operand, not a fixed game RVA.
        std::size_t relative(std::size_t displacement) const
        {
            std::int32_t delta{};
            if (!read(displacement, delta)) return 0;
            const auto target = static_cast<std::int64_t>(displacement) + 4 + delta;
            return target > 0 && static_cast<std::uint64_t>(target) < size
                ? static_cast<std::size_t>(target) : 0;
        }
    };

    bool discover(Image& image, Binding& binding)
    {
        binding = {};
        std::size_t request{};
        unsigned matches{};
        for (unsigned i = 0; i < image.count; ++i)
        {
            const auto& section = image.sections[i];
            if ((section.Characteristics & IMAGE_SCN_MEM_EXECUTE) == 0
                || section.Misc.VirtualSize < kRequestPattern.size()) continue;
            auto pos = static_cast<std::size_t>(section.VirtualAddress);
            const auto end = pos + section.Misc.VirtualSize - kRequestPattern.size() + 1;
            while (pos < end)
            {
                const auto* candidate = static_cast<const unsigned char*>(
                    std::memchr(image.base + pos, 0x48, end - pos));
                if (!candidate) break;
                pos = static_cast<std::size_t>(candidate - image.base);
                if (image.matches(pos, kRequestPattern))
                {
                    request = pos;
                    if (++matches > 1) return false;
                }
                ++pos;
            }
        }
        if (matches != 1) return false;
        const auto thunk = image.relative(request + 0xDC);
        if (!image.matches(thunk, pattern("48 8B 12 E9 ?? ?? ?? ?? "))) return false;
        const auto apply = image.relative(thunk + 4);
        if (!image.matches(apply, kApplyPattern)) return false;

        // The request constructs [vtable, weak(8), FString(16)]. Its functor
        // accessor must return this+8, so the apply callback sees Capture.
        const auto vtable = image.relative(request + 0xD1);
        std::uintptr_t get_capture{};
        if (!vtable || !image.read(vtable + 8, get_capture)
            || get_capture < reinterpret_cast<std::uintptr_t>(image.base)) return false;
        const auto accessor = get_capture - reinterpret_cast<std::uintptr_t>(image.base);
        if (!image.matches(accessor, pattern("48 8D 41 08 C3 "))) return false;

        const auto valid = image.relative(apply + 0x53);
        const auto get = image.relative(apply + 0x63);
        const auto stringify = image.relative(request + 0x36);
        const auto free = image.relative(request + 0x15C);
        if (!image.matches(valid, pattern("44 8B 41 04 45 85 C0 74 5B 8B 09 85 C9 "))
            || !image.matches(get, pattern("44 8B 41 04 45 85 C0 74 5C 8B 09 85 C9 "))
            || !image.matches(stringify, kPathStringPattern)
            || !image.matches(free, pattern("48 85 C9 74 2E 53 48 83 EC 20 48 8B D9 "))
            || image.relative(request + 0x16B) != free
            || image.relative(stringify + 0x7D) != free
            || image.relative(stringify + 0x92) != free) return false;
        std::int32_t soft_class_offset{};
        std::int8_t path_within_soft_class{};
        if (!image.read(request + 0x29, soft_class_offset)
            || !image.read(request + 0x30, path_within_soft_class)
            || soft_class_offset < 0x10 || soft_class_offset > 0x4000
            || path_within_soft_class < 0 || path_within_soft_class > 0x40) return false;
        const auto path_offset = static_cast<std::size_t>(soft_class_offset + path_within_soft_class);
        if (path_offset % 8 != 0) return false;
        binding = {request, apply, path_offset,
            reinterpret_cast<WeakValid>(image.base + valid),
            reinterpret_cast<WeakGet>(image.base + get),
            reinterpret_cast<PathString>(image.base + stringify),
            reinterpret_cast<EngineFree>(image.base + free)};
        return true;
    }

    constexpr std::size_t kMaxPath = 512;
    struct Snapshot
    {
        wchar_t requested[kMaxPath]{}, current[kMaxPath]{};
        void* component{};
        std::int32_t index{}, serial{};
    };
    enum class Decision { Current, Stale, Expired, Unavailable };
    bool safe_copy(void* destination, const void* source, std::size_t length, Readable readable)
    {
        if (!readable(source, length)) return false;
        __try { std::memcpy(destination, source, length); return true; }
        __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
    }
    bool copy_path(const EngineString& source, wchar_t (&target)[kMaxPath], Readable readable)
    {
        if (source.num < 0 || source.num > static_cast<std::int32_t>(kMaxPath)
            || source.capacity < source.num) return false;
        if (source.num == 0) { target[0] = 0; return true; }
        if (!safe_copy(target, source.data, source.num * sizeof(wchar_t), readable)
            || target[source.num - 1] != 0) return false;
        // Reject torn/truncated/foreign layouts instead of comparing partial paths.
        return std::wcslen(target) == static_cast<std::size_t>(source.num - 1)
            && (source.num == 1 || target[0] == L'/');
    }
    bool resolve_component(const Binding& binding, const Capture& capture, void*& component)
    {
        __try
        {
            if (!binding.weak_valid(&capture)) { component = nullptr; return true; }
            component = binding.weak_get(&capture);
            return true;
        }
        __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
    }
    bool stringify_current(const Binding& binding, const void* path, EngineString& out)
    {
        __try { return binding.path_string(path, &out) == &out; }
        __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
    }
    bool free_current(const Binding& binding, EngineString& out)
    {
        __try { if (out.data) binding.free_string(out.data); out = {}; return true; }
        __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
    }
    Decision decide(const Binding& binding, const void* opaque_capture,
        Readable readable, Snapshot& snapshot)
    {
        if (!binding.weak_valid || !binding.weak_get || !binding.path_string
            || !binding.free_string || !readable) return Decision::Unavailable;
        Capture capture{};
        if (!safe_copy(&capture, opaque_capture, sizeof(capture), readable)) return Decision::Unavailable;
        snapshot.index = capture.index; snapshot.serial = capture.serial;
        if (!copy_path(capture.requested, snapshot.requested, readable)
            || !snapshot.requested[0]) return Decision::Unavailable;
        if (!resolve_component(binding, capture, snapshot.component)) return Decision::Unavailable;
        if (!snapshot.component) return Decision::Expired; // original callback rejects this weak handle too
        if (binding.path_offset < 0x10 || binding.path_offset > 0x4040
            || !readable(snapshot.component, binding.path_offset + 8)) return Decision::Unavailable;
        std::uint32_t flags{};
        if (!safe_copy(&flags, static_cast<const unsigned char*>(snapshot.component) + 8,
                sizeof(flags), readable)) return Decision::Unavailable;
        if ((flags & 0x60000000U) != 0) return Decision::Expired;
        EngineString current{};
        const auto* path = static_cast<const unsigned char*>(snapshot.component) + binding.path_offset;
        // Use the SAME game formatter and allocator as the request capture.
        // Comparing the loaded UClass name would incorrectly reject redirects.
        // A formatter fault may have partially allocated: do not guess ownership
        // or free arbitrary bytes. The caller disables this guard after one fault.
        if (!stringify_current(binding, path, current)) return Decision::Unavailable;
        const bool copied = copy_path(current, snapshot.current, readable);
        const bool freed = free_current(binding, current);
        if (!copied || !freed) return Decision::Unavailable;
        return std::wcscmp(snapshot.requested, snapshot.current) == 0
            ? Decision::Current : Decision::Stale;
    }
}
