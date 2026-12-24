#pragma once
#include <atomic>
#include <cstdint>
#include <limits>

namespace zsf_sp
{
    // Mutations are serialized by the bridge's Lua lifetime lock. Readers may
    // reject foreign parameters using atomics before taking that lock. Tokens
    // never repeat across Lua restarts, so delayed cleanup cannot revoke a new
    // mount even when the engine reuses an object's address.
    class Lease
    {
        std::atomic<std::uintptr_t> parameter_{};
        std::atomic<std::uint64_t> id_{};
        std::uint64_t sequence_{};
      public:
        std::uintptr_t parameter() const { return parameter_.load(std::memory_order_acquire); }
        std::uint64_t id() const { return id_.load(std::memory_order_acquire); }
        bool matches(std::uintptr_t parameter, std::uint64_t token) const
        {
            return parameter != 0 && token != 0 && id() == token
                && this->parameter() == parameter && id() == token;
        }
        void clear()
        {
            id_.store(0, std::memory_order_release);
            parameter_.store(0, std::memory_order_release);
        }
        std::uint64_t acquire(std::uintptr_t parameter)
        {
            if (parameter == 0 || sequence_ >= static_cast<std::uint64_t>(
                    (std::numeric_limits<std::int64_t>::max)())) return 0;
            clear();
            parameter_.store(parameter, std::memory_order_release);
            id_.store(++sequence_, std::memory_order_release);
            return sequence_;
        }
        bool release(std::uint64_t token)
        {
            if (token == 0 || id() != token) return false;
            clear();
            return true;
        }
    };
}
