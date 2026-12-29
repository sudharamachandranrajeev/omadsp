#include "identity.hpp"
#include "coefficients/reference.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>

#define CHECK(test)                                                                                               \
    do {                                                                                                          \
        if (!(test)) {                                                                                            \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #test);                                          \
            std::exit(1);                                                                                         \
        }                                                                                                         \
    } while (0)
#define OK(call)                                                                                                  \
    do {                                                                                                          \
        HRESULT status_ = (call);                                                                                 \
        if (status_ != S_OK) {                                                                                    \
            std::fprintf(stderr, "HRESULT 0x%08lx\n", status_);                                                   \
            CHECK(status_ == S_OK);                                                                               \
        }                                                                                                         \
    } while (0)

struct Media final : IAudioMediaType {
    ULONG refs{1};
    UNCOMPRESSEDAUDIOFORMAT f{floatAudio, 2, 4, 32, 48000, 3};
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override { return --refs; }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **p) override {
        if (!p)
            return E_POINTER;
        *p = nullptr;
        if (id != IID_IUnknown && id != __uuidof(IAudioMediaType))
            return E_NOINTERFACE;
        *p = this;
        AddRef();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE IsCompressedFormat(BOOL *b) override {
        *b = FALSE;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE IsEqual(IAudioMediaType *, DWORD *) override { return E_NOTIMPL; }
    const WAVEFORMATEX *STDMETHODCALLTYPE GetAudioFormat() override { return nullptr; }
    HRESULT STDMETHODCALLTYPE GetUncompressedAudioFormat(UNCOMPRESSEDAUDIOFORMAT *out) override {
        *out = f;
        return S_OK;
    }
};

template <class T> T *get(IUnknown *obj) {
    T *result = nullptr;
    OK(obj->QueryInterface(__uuidof(T), reinterpret_cast<void **>(&result)));
    CHECK(result);
    return result;
}

IAudioProcessingObject *create(IClassFactory *factory) {
    IAudioProcessingObject *p{};
    OK(factory->CreateInstance(nullptr, __uuidof(IAudioProcessingObject), reinterpret_cast<void **>(&p)));
    return p;
}

void exercise(IClassFactory *factory, const oma_fixture::Case &ref) {
    auto *apo = create(factory);
    auto *config = get<IAudioProcessingObjectConfiguration>(apo);
    auto *rt = get<IAudioProcessingObjectRT>(apo);
    auto *fx = get<IAudioSystemEffects3>(apo);
    IUnknown *identity{};
    OK(rt->QueryInterface(IID_IUnknown, reinterpret_cast<void **>(&identity)));
    CHECK(identity == static_cast<IUnknown *>(apo));
    identity->Release();
    APO_REG_PROPERTIES *reg{};
    OK(apo->GetRegistrationProperties(&reg));
    CHECK(reg->clsid == clsidOma && reg->u32MinInputConnections == 1 && reg->u32MaxOutputConnections == 1);
    CHECK(reg->Flags & APO_FLAG_INPLACE);
    CoTaskMemFree(reg);
    CHECK(apo->Reset() == APOERR_NOT_INITIALIZED);
    CHECK(apo->Initialize(1, nullptr) == E_INVALIDARG);
    APOInitSystemEffects3 init{};
    init.APOInit.cbSize = sizeof init;
    CHECK(apo->Initialize(sizeof init, reinterpret_cast<BYTE *>(&init)) == APOERR_INVALID_APO_CLSID);
    init.APOInit.clsid = clsidOma;
    OK(apo->Initialize(sizeof init, reinterpret_cast<BYTE *>(&init)));
    CHECK(apo->Initialize(0, nullptr) == APOERR_ALREADY_INITIALIZED);
    HNSTIME latency = -1;
    OK(apo->GetLatency(&latency));
    CHECK(latency == 0);
    UINT32 channels{};
    OK(apo->GetInputChannelCount(&channels));
    CHECK(channels == 2);
    Media m;
    m.f.fFramesPerSecond = float(ref.rate);
    IAudioMediaType *match{};
    OK(apo->IsInputFormatSupported(nullptr, &m, &match));
    CHECK(match == &m && match->Release() == 1);
    OK(apo->IsOutputFormatSupported(&m, &m, &match));
    match->Release();
    for (unsigned i = 0; i < 6; ++i) {
        Media bad;
        bad.f = m.f;
        switch (i) {
        case 0:
            bad.f.dwSamplesPerFrame = 6;
            break;
        case 1:
            bad.f.dwValidBitsPerSample = 16;
            break;
        case 2:
            bad.f.guidFormatType = GUID_NULL;
            break;
        case 3:
            bad.f.fFramesPerSecond = 192000;
            break;
        case 4:
            bad.f.dwChannelMask = 0;
            break;
        default:
            bad.f.dwBytesPerSampleContainer = 2;
        }
        CHECK(apo->IsInputFormatSupported(nullptr, &bad, &match) == APOERR_FORMAT_NOT_SUPPORTED && !match);
        CHECK(apo->IsOutputFormatSupported(&bad, &m, &match) == APOERR_FORMAT_NOT_SUPPORTED && !match);
    }
    constexpr unsigned block = 1024;
    alignas(16) std::array<float, block * 2 + 2> input{}, output{};
    input[0] = .25f;
    input[1] = -.125f;
    output[block * 2] = 42;
    APO_CONNECTION_DESCRIPTOR a{APO_CONNECTION_BUFFER_TYPE_EXTERNAL, reinterpret_cast<UINT_PTR>(input.data()),
                                block, &m, APO_CONNECTION_DESCRIPTOR_SIGNATURE};
    auto b = a;
    b.pBuffer = reinterpret_cast<UINT_PTR>(output.data());
    auto *pa = &a;
    auto *pb = &b;
    CHECK(config->LockForProcess(0, &pa, 1, &pb) == APOERR_NUM_CONNECTIONS_INVALID);
    b.u32MaxFrameCount = 8;
    CHECK(config->LockForProcess(1, &pa, 1, &pb) == APOERR_INVALID_OUTPUT_MAXFRAMECOUNT);
    b.u32MaxFrameCount = block;
    Media mismatch;
    mismatch.f.fFramesPerSecond = ref.rate == 48000 ? 44100 : 48000;
    b.pFormat = &mismatch;
    CHECK(config->LockForProcess(1, &pa, 1, &pb) == APOERR_INVALID_CONNECTION_FORMAT);
    b.pFormat = &m;
    OK(config->LockForProcess(1, &pa, 1, &pb));
    CHECK(config->LockForProcess(1, &pa, 1, &pb) == APOERR_APO_LOCKED);
    CHECK(rt->CalcInputFrames(block) == block && rt->CalcOutputFrames(17) == 17);
    APO_CONNECTION_PROPERTY src{a.pBuffer, block, BUFFER_VALID, APO_CONNECTION_PROPERTY_SIGNATURE};
    APO_CONNECTION_PROPERTY dst{b.pBuffer, 0, BUFFER_INVALID, APO_CONNECTION_PROPERTY_SIGNATURE};
    auto *pin = &src;
    auto *pout = &dst;
    auto render = [&]() { rt->APOProcess(1, &pin, 1, &pout); };
    render();
    CHECK(dst.u32ValidFrameCount == block && dst.u32BufferFlags == BUFFER_VALID);
    CHECK(!std::memcmp(input.data(), output.data(), block * 2 * sizeof(float)));
    CHECK(output[block * 2] == 42);
    src.u32ValidFrameCount = block + 1;
    render();
    CHECK(dst.u32BufferFlags == BUFFER_INVALID && !dst.u32ValidFrameCount);
    src.u32ValidFrameCount = block;
    src.u32BufferFlags = BUFFER_SILENT;
    render();
    CHECK(dst.u32BufferFlags == BUFFER_SILENT && output[0] == 0 && output[1] == 0);
    src.u32BufferFlags = BUFFER_VALID;
    dst.pBuffer = a.pBuffer + 2 * sizeof(float);
    render();
    CHECK(dst.u32BufferFlags == BUFFER_INVALID && input[1] == -.125f);
    dst.pBuffer = b.pBuffer + 1;
    render();
    CHECK(dst.u32BufferFlags == BUFFER_INVALID && !dst.u32ValidFrameCount);
    dst.pBuffer = b.pBuffer;
    src.pBuffer = a.pBuffer + 1;
    render();
    CHECK(dst.u32BufferFlags == BUFFER_INVALID && !dst.u32ValidFrameCount);
    src.pBuffer = a.pBuffer;
    UINT count{};
    HANDLE event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    CHECK(event);
    AUDIO_SYSTEMEFFECT *list{};
    OK(fx->GetControllableSystemEffectsList(&list, &count, event));
    CHECK(count == 1 && list->id == effectOma && list->canSetState && list->state == AUDIO_SYSTEMEFFECT_STATE_OFF);
    CoTaskMemFree(list);
    CHECK(FAILED(fx->SetAudioSystemEffectState(GUID_NULL, AUDIO_SYSTEMEFFECT_STATE_ON)));
    OK(fx->SetAudioSystemEffectState(effectOma, AUDIO_SYSTEMEFFECT_STATE_ON));
    CHECK(WaitForSingleObject(event, 0) == WAIT_OBJECT_0);
    CloseHandle(event);
    GUID *effects{};
    OK(fx->GetEffectsList(&effects, &count, nullptr));
    CHECK(count == 1 && *effects == effectOma);
    CoTaskMemFree(effects);
    fx->Release(); // No settings client or control interface held during the measurement.
    input[1] = 0;
    src.u32ValidFrameCount = 1;
    render();
    CHECK(std::abs(output[0] - .25 * ref.gain * ref.b0) < 1e-7 && output[1] == 0);
    auto *other = create(factory);
    OK(other->Initialize(0, nullptr));
    auto *otherConfig = get<IAudioProcessingObjectConfiguration>(other);
    auto *otherRT = get<IAudioProcessingObjectRT>(other);
    auto *otherFX = get<IAudioSystemEffects3>(other);
    OK(otherConfig->LockForProcess(1, &pa, 1, &pb));
    OK(otherFX->SetAudioSystemEffectState(effectOma, AUDIO_SYSTEMEFFECT_STATE_ON));
    input[0] = 0;
    otherRT->APOProcess(1, &pin, 1, &pout);
    CHECK(output[0] == 0 && output[1] == 0);
    input[1] = .25f;
    otherRT->APOProcess(1, &pin, 1, &pout);
    CHECK(output[0] == 0 && std::abs(output[1] - .25 * ref.gain * ref.b0) < 1e-7);
    OK(other->Reset());
    input[1] = 0;
    otherRT->APOProcess(1, &pin, 1, &pout);
    CHECK(output[0] == 0 && output[1] == 0);
    OK(otherConfig->UnlockForProcess());
    otherConfig->Release();
    otherRT->Release();
    otherFX->Release();
    CHECK(!other->Release());
    src.u32BufferFlags = BUFFER_SILENT;
    src.pBuffer = 0;
    render();
    CHECK(dst.u32BufferFlags == BUFFER_VALID && std::abs(output[0]) > 1e-6 && output[1] == 0);
    OK(apo->Reset());
    render();
    CHECK(dst.u32BufferFlags == BUFFER_SILENT && output[0] == 0);
    src.u32BufferFlags = BUFFER_VALID;
    src.pBuffer = a.pBuffer;
    input[0] = 1e-33f;
    render();
    input[0] = 0;
    render();
    const double tail = 1e-33 * ref.gain * (ref.b1 - ref.a1 * ref.b0);
    CHECK(std::abs(output[0] / tail - 1) < 1e-5);
    std::printf("PASS %u Hz: independent instances, right impulse, small tails and alignment\n", ref.rate);
    double worst = 0;
    for (double hz : {20., 60., 125., 250., 500., 1000., 2000., 4000., 8000., 16000., 20000.}) {
        OK(apo->Reset());
        const auto theta = 6.283185307179586 * hz / ref.rate;
        const auto power = [&](double b0, double b1, double b2) {
            double re = b0 + b1 * std::cos(theta) + b2 * std::cos(2 * theta);
            double im = b1 * std::sin(theta) + b2 * std::sin(2 * theta);
            return re * re + im * im;
        };
        const auto expected =
            10 * std::log10(ref.gain * ref.gain * power(ref.b0, ref.b1, ref.b2) / power(1, ref.a1, ref.a2));
        if (hz == 1000)
            CHECK(std::abs(expected - ref.db1000) < 1e-9);
        // 100 ms warm-up, 200 ms of whole cycles. Alternate callback sizes.
        const unsigned start = ref.rate / 10, end = 3 * start;
        double xx = 0, yy = 0;
        for (unsigned pos = 0, j = 0; pos < end; ++j) {
            unsigned n = std::min(end - pos, j % 3 == 0 ? 17u : j % 3 == 1 ? 256u : block);
            for (unsigned i = 0; i < n; ++i) {
                input[2 * i] = float(.125 * std::sin(theta * (pos + i)));
                input[2 * i + 1] = 0;
            }
            src.u32ValidFrameCount = n;
            render();
            CHECK(dst.u32ValidFrameCount == n);
            for (unsigned i = 0; i < n; ++i) {
                CHECK(output[2 * i + 1] == 0);
                if (pos + i >= start) {
                    xx += double(input[2 * i]) * input[2 * i];
                    yy += double(output[2 * i]) * output[2 * i];
                }
            }
            pos += n;
        }
        const auto error = std::abs(10 * std::log10(yy / xx) - expected);
        CHECK(error < 0.001);
        worst = std::max(error, worst);
    }
    OK(apo->Reset());
    input[0] = std::numeric_limits<float>::quiet_NaN();
    input[1] = std::numeric_limits<float>::infinity();
    input[2] = 100;
    dst.pBuffer = a.pBuffer;
    src.u32ValidFrameCount = 2;
    render();
    CHECK(input[0] == 0 && input[1] == 0 && input[2] == 1);
    fx = get<IAudioSystemEffects3>(apo);
    OK(fx->SetAudioSystemEffectState(effectOma, AUDIO_SYSTEMEFFECT_STATE_OFF));
    fx->Release();
    input[0] = -.5f;
    input[1] = .25f;
    render();
    CHECK(input[0] == -.5f && input[1] == .25f);
    OK(config->UnlockForProcess());
    render();
    CHECK(dst.u32BufferFlags == BUFFER_INVALID);
    CHECK(config->UnlockForProcess() == APOERR_ALREADY_UNLOCKED);
    rt->Release();
    config->Release();
    CHECK(!apo->Release());
    std::printf(
        "PASS %u Hz: 11 tones, max deviation %.9f dB, bypass, reset, bounds, silence, in-place, control release\n",
        ref.rate, worst);
}

int main() {
    CHECK(clsidOma != effectOma && clsidOma != GUID_NULL && effectOma != GUID_NULL);
    wchar_t path[MAX_PATH]{};
    auto len = GetModuleFileNameW(nullptr, path, MAX_PATH);
    CHECK(len && len < MAX_PATH - 20);
    auto slash = wcsrchr(path, L'\\');
    CHECK(slash);
    lstrcpyW(slash + 1, L"OmaDSP-W1.dll");
    HMODULE dll = LoadLibraryExW(path, nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    CHECK(dll);
    auto factoryFn = reinterpret_cast<decltype(&DllGetClassObject)>(GetProcAddress(dll, "DllGetClassObject"));
    auto unload = reinterpret_cast<decltype(&DllCanUnloadNow)>(GetProcAddress(dll, "DllCanUnloadNow"));
    CHECK(factoryFn && unload && unload() == S_OK);
    CHECK(!GetProcAddress(dll, "DllRegisterServer") && !GetProcAddress(dll, "DllUnregisterServer"));
    IClassFactory *factory{};
    CHECK(factoryFn(GUID_NULL, IID_IClassFactory, reinterpret_cast<void **>(&factory)) ==
          CLASS_E_CLASSNOTAVAILABLE);
    OK(factoryFn(clsidOma, IID_IClassFactory, reinterpret_cast<void **>(&factory)));
    CHECK(unload() == S_FALSE);
    OK(factory->LockServer(TRUE));
    auto *probe = create(factory);
    APOInitSystemEffects2 setup{};
    setup.APOInit = {sizeof setup, clsidOma};
    setup.InitializeForDiscoveryOnly = TRUE;
    OK(probe->Initialize(sizeof setup, reinterpret_cast<BYTE *>(&setup)));
    auto *cfg = get<IAudioProcessingObjectConfiguration>(probe);
    CHECK(cfg->LockForProcess(0, nullptr, 0, nullptr) == E_UNEXPECTED);
    cfg->Release();
    probe->Release();
    for (const auto &test : oma_fixture::cases)
        exercise(factory, test);
    OK(factory->LockServer(FALSE));
    CHECK(factory->Release() == 0 && unload() == S_OK);
    CHECK(FreeLibrary(dll));
    CHECK(!GetModuleHandleW(L"OmaDSP-W1.dll"));
    std::puts("PASS class factory, discovery, lifetime and unload");

    ACTCTX_SECTION_KEYED_DATA entry{};
    entry.cbSize = sizeof entry;
    CHECK(FindActCtxSectionGuid(0, nullptr, ACTIVATION_CONTEXT_SECTION_COM_SERVER_REDIRECTION, &clsidOma, &entry));
    OK(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
    IAudioProcessingObject *instance{};
    OK(CoCreateInstance(clsidOma, nullptr, CLSCTX_INPROC_SERVER, __uuidof(IAudioProcessingObject),
                        reinterpret_cast<void **>(&instance)));
    OK(instance->Initialize(0, nullptr));
    CHECK(instance->Release() == 0);
    CoFreeUnusedLibrariesEx(0, 0);
    CoUninitialize();
    CHECK(!GetModuleHandleW(L"OmaDSP-W1.dll"));
    std::puts("PASS manifest-only COM activation and unload without global registration");
}
