#pragma once
#include <windows.h>
#include <propsys.h>
#include <cmath>
#include "coefficients/preset.hpp"

namespace oma {
inline constexpr GUID context{0x368fff89,0x79fe,0x41d5,{0x98,0xb5,0x35,0x93,0x8d,0xc9,0xab,0xdd}};
inline constexpr PROPERTYKEY key{context, 2};

// Little-endian x64 wire format. No pointers or process-local handles.
struct Packet {
    unsigned magic, version;
    oma_preset::Plan plans[3];
};
static_assert(sizeof(Packet) == 8240 && offsetof(oma_preset::Plan, gain) == 8 &&
              offsetof(oma_preset::Plan, left) == 24);

inline bool valid(const Packet &packet) {
    if (packet.magic != 0x31414d4f || packet.version != 1)
        return false;
    for (unsigned i = 0; i < 3; ++i) {
        const auto &p = packet.plans[i];
        if (p.rate != oma_preset::plans[i].rate || !std::isfinite(p.gain) || p.gain < 0 ||
            p.gain > 64 || p.left_count > 34 || p.right_count > 34)
            return false;
        for (unsigned side = 0; side < 2; ++side) {
            const auto *chain = side ? p.right : p.left;
            for (unsigned j = 0; j < (side ? p.right_count : p.left_count); ++j) {
                const auto &c = chain[j];
                // Strict second-order stability conditions. Comparisons reject NaNs.
                if (!(std::abs(c.b0) <= 64 && std::abs(c.b1) <= 64 && std::abs(c.b2) <= 64 &&
                      std::abs(c.a2) < 1 && std::abs(c.a1) < 1 + c.a2))
                    return false;
            }
        }
    }
    return true;
}
} // namespace oma
