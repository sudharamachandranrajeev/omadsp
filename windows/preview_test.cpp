// Run with oma_preview.dll beside this executable. The DLL is not registered.
#include "coefficients/reference.hpp"
#include <windows.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>

#define CHECK(test)                                                                                               \
    do {                                                                                                          \
        if (!(test)) {                                                                                            \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #test);                                          \
            std::exit(1);                                                                                         \
        }                                                                                                         \
    } while (0)
using Render = int (*)(int, int, double *, int, int, double, float *);

int main() {
    wchar_t path[MAX_PATH]{};
    const auto length = GetModuleFileNameW(nullptr, path, MAX_PATH);
    CHECK(length > 0 && length < MAX_PATH - 20);
    auto *slash = wcsrchr(path, L'\\');
    CHECK(slash);
    lstrcpyW(slash + 1, L"oma_preview.dll");
    const auto dll =
        LoadLibraryExW(path, nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    CHECK(dll);
    const auto render = reinterpret_cast<Render>(GetProcAddress(dll, "oma_render"));
    CHECK(render && !GetProcAddress(dll, "DllRegisterServer") && !GetProcAddress(dll, "DllGetClassObject"));
    float meters[6]{73, 0, 0, 0, 0, 42};
    auto *p = meters + 1;
    for (const auto &reference : oma_fixture::cases) {
        const int rate = reference.rate;
        double chain[10] = {reference.b0, reference.b1, reference.b2, reference.a1, reference.a2, 0.5, 0, 0, 0, 0};
        CHECK(render(rate, 0, chain, 1, 1, 0.0, p) == 0);
        CHECK(p[0] == p[2] && p[1] == p[3]);
        const float previous = p[2];
        CHECK(render(rate, 1, chain, 1, 1, reference.gain, p) == 0);
        CHECK(p[2] != previous);
        CHECK(std::abs((p[0] - p[2]) - reference.db1000) < 0.001);
        CHECK(std::abs((p[1] - p[3]) - 20 * std::log10(.5 * reference.gain)) < 0.001);
        CHECK(render(rate, 1, nullptr, 0, 0, 1, p) == 0 && p[0] == p[2] && p[1] == p[3]);
        CHECK(render(rate, 1, nullptr, 0, 0, 0, p) == 0 && p[0] == -96 && p[1] == -96);
        CHECK(render(rate, 1, nullptr, 0, 0, 64, p) == 0 && p[0] == 0 && p[1] == 0);
        CHECK(render(rate, 1, chain + 5, 0, 1, 1, p) == 0 && p[0] == p[2] && p[3] - p[1] > 6);
        CHECK(render(rate, 1, chain + 5, 1, 0, 1, p) == 0 && p[1] == p[3] && p[2] - p[0] > 6);
        CHECK(meters[0] == 73 && meters[5] == 42);
        std::printf("PASS %d Hz: W1 peak, bypass, independent channels, gain, clipping and meter bounds\n", rate);
    }
    double identity[68 * 5]{};
    for (int i = 0; i < 68; ++i)
        identity[5 * i] = 1;
    CHECK(render(48000, 1, identity, 34, 34, 1, p) == 0 && p[0] == p[2] && p[1] == p[3]);
    CHECK(render(48000, 1, identity, 35, 0, 1, p) == -1);
    CHECK(render(48000, 1, identity, 0, -1, 1, p) == -1);
    CHECK(render(32000, 1, identity, 1, 1, 1, p) == -1);
    CHECK(render(48000, 2, identity, 1, 1, 1, p) == -1);
    CHECK(render(48000, 1, nullptr, 1, 1, 1, p) == -1);
    CHECK(render(48000, 1, nullptr, 0, 0, 1, nullptr) == -1);
    CHECK(render(48000, 1, identity, 1, 1, -1, p) == -1);
    CHECK(render(48000, 1, identity, 1, 1, 65, p) == -1);
    CHECK(render(48000, 1, identity, 1, 1, std::numeric_limits<double>::quiet_NaN(), p) == -1);
    identity[9] = 1;
    CHECK(render(48000, 1, identity, 1, 1, 1, p) == -2);
    identity[9] = 0;
    identity[8] = -1;
    CHECK(render(48000, 1, identity, 1, 1, 1, p) == -2);
    identity[8] = std::numeric_limits<double>::infinity();
    CHECK(render(48000, 1, identity, 1, 1, 1, p) == -2);
    identity[8] = std::numeric_limits<double>::quiet_NaN();
    CHECK(render(48000, 1, identity, 1, 1, 1, p) == -2);
    identity[8] = 0;
    identity[1] = 100;
    CHECK(render(48000, 1, identity, 1, 1, 1, p) == -2);
    for (int i = 0; i < 4; ++i)
        CHECK(p[i] == -96);
    CHECK(render(48000, 1, nullptr, 0, 0, 1, p) == 0 && p[0] == p[2] && p[1] == p[3]);
    CHECK(FreeLibrary(dll));
    CHECK(!GetModuleHandleW(L"oma_preview.dll"));
    std::puts("PASS maximum chain, invalid rate, counts, gain, unstable filters, recovery, unload");
}
