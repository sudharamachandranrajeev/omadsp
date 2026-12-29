#include "identity.hpp"
#include "coefficients/preset.hpp"
#include <atomic>
#include <cmath>
#include <cstring>
#include <new>
#include <cfloat>
#ifdef OMADSP_EFX
#include "efx.hpp"
#endif

namespace {
std::atomic<long> objects{}, locks{};
static_assert(std::atomic<bool>::is_always_lock_free);
using oma_preset::Plan;

const Plan *lookup(IAudioMediaType *format) {
    UNCOMPRESSEDAUDIOFORMAT f{};
    if (!format || FAILED(format->GetUncompressedAudioFormat(&f)) || f.guidFormatType != floatAudio ||
        f.dwBytesPerSampleContainer != 4 || f.dwValidBitsPerSample != 32 || f.dwSamplesPerFrame != 2 ||
        f.dwChannelMask != 3)
        return nullptr;
    for (auto &p : oma_preset::plans)
        if (f.fFramesPerSecond == p.rate)
            return &p;
    return nullptr;
}

struct Delay {
    double a, b;
};
struct Engine {
    Plan plan{};
    Delay delay[2][34]{};

    void reset() { std::memset(delay, 0, sizeof delay); }

    float process(unsigned side, float sample) {
        if (!std::isfinite(sample))
            sample = 0;
        double y = sample * plan.gain;
        const auto *chain = side ? plan.right : plan.left;
        const auto n = side ? plan.right_count : plan.left_count;
        for (unsigned i = 0; i < n; ++i) {
            auto &d = delay[side][i];
            const auto &c = chain[i];
            double x = y;
            y = c.b0 * x + d.a;
            d.a = c.b1 * x - c.a1 * y + d.b;
            d.b = c.b2 * x - c.a2 * y;
            if (std::abs(d.a) < DBL_MIN)
                d.a = 0;
            if (std::abs(d.b) < DBL_MIN)
                d.b = 0;
        }
        if (!std::isfinite(y)) {
            reset();
            return 0;
        }
        return static_cast<float>(y > 1 ? 1 : y < -1 ? -1 : y);
    }
};

// Event handles are duplicated and signaled solely on the non-RT control path.
struct Subscription {
    HANDLE event{};
    ~Subscription() {
        if (event)
            CloseHandle(event);
    }
    HRESULT replace(HANDLE input) {
        HANDLE next{};
        if (input &&
            !DuplicateHandle(GetCurrentProcess(), input, GetCurrentProcess(), &next, EVENT_MODIFY_STATE, FALSE, 0))
            return HRESULT_FROM_WIN32(GetLastError());
        if (event)
            CloseHandle(event);
        event = next;
        return S_OK;
    }
};

class Endpoint final : public IAudioProcessingObject,
#ifdef OMADSP_EFX
                       public IAudioProcessingObjectNotifications,
#endif
                       public IAudioProcessingObjectConfiguration,
                       public IAudioProcessingObjectRT,
                       public IAudioSystemEffects3 {
    std::atomic<ULONG> refs{1};
    std::atomic<bool> enabled{false};
    std::atomic<bool> resetPending{false};
    SRWLOCK control = SRWLOCK_INIT;
    Subscription legacy, modern;
    bool initialized{}, discovery{}, locked{}, lastOn{};
    UINT32 capacity{};
    Engine engine{};
#ifdef OMADSP_EFX
    oma::Settings settings;
    bool configured{};
    bool systemOn{true};
    bool enhancements{};

    void updateState() {
        const bool next = configured && systemOn && enhancements;
        if (enabled.exchange(next) != next) {
            if (legacy.event)
                SetEvent(legacy.event);
            if (modern.event)
                SetEvent(modern.event);
        }
    }
#endif

    HRESULT supports(IAudioMediaType *other, IAudioMediaType *request, IAudioMediaType **result) {
        if (!result)
            return E_POINTER;
        *result = nullptr;
        if (!request)
            return E_POINTER;
        if (!initialized)
            return APOERR_NOT_INITIALIZED;
        const auto *plan = lookup(request);
        if (!plan || (other && lookup(other) != plan))
            return APOERR_FORMAT_NOT_SUPPORTED;
        request->AddRef();
        *result = request;
        return S_OK;
    }
    void unlock() {
        if (locked) {
            locked = false;
            capacity = 0;
            engine.reset();
            VirtualUnlock(this, sizeof *this);
        }
    }

  public:
    Endpoint() { ++objects; }
#ifdef OMADSP_EFX
    HRESULT STDMETHODCALLTYPE GetApoNotificationRegistrationInfo(APO_NOTIFICATION_DESCRIPTOR **out,
                                                                 DWORD *count) override {
        return settings.subscribe(out, count);
    }
    void STDMETHODCALLTYPE HandleNotification(APO_NOTIFICATION *notice) override {
        if (!notice)
            return;
        if (notice->type == APO_NOTIFICATION_TYPE_ENDPOINT_PROPERTY_CHANGE) {
            const auto &p = notice->audioEndpointPropertyChange;
            if (p.propertyKey.fmtid == oma::disableFx.fmtid && p.propertyKey.pid == oma::disableFx.pid &&
                settings.sameEndpoint(p.endpoint)) {
                AcquireSRWLockExclusive(&control);
                enhancements = oma::Settings::allowed(p.propertyStore);
                updateState();
                ReleaseSRWLockExclusive(&control);
            }
            return;
        }
        if (notice->type != APO_NOTIFICATION_TYPE_SYSTEM_EFFECTS_PROPERTY_CHANGE)
            return;
        const auto &change = notice->audioSystemEffectsPropertyChange;
        if (!settings.matches(change))
            return;
        AcquireSRWLockExclusive(&control);
        configured = settings.refresh(change.propertyStore);
        updateState();
        ReleaseSRWLockExclusive(&control);
    }
#endif
#ifdef OMADSP_PREVIEW
    // Only the private, synchronous meter harness can replace its plan.
    // The W1 COM DLL has no runtime coefficient API.
    bool setPreviewPlan(const Plan &plan) {
        if (!locked || plan.rate != engine.plan.rate || plan.left_count > 34 || plan.right_count > 34)
            return false;
        engine.plan = plan;
        engine.reset();
        return true;
    }
#endif
    // Keep a different instance's locked pages out of our unlock range.
    static void *operator new(size_t size) noexcept {
        return VirtualAlloc(nullptr, size, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    }
    static void operator delete(void *ptr) noexcept { VirtualFree(ptr, 0, MEM_RELEASE); }
    ~Endpoint() { unlock(); }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        const auto n = --refs;
        if (!n) {
            delete this;
            --objects;
        }
        return n;
    }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **ptr) override {
        if (!ptr)
            return E_POINTER;
        *ptr = nullptr;
        if (id == IID_IUnknown || id == __uuidof(IAudioProcessingObject))
            *ptr = static_cast<IAudioProcessingObject *>(this);
#ifdef OMADSP_EFX
        else if (id == __uuidof(IAudioProcessingObjectNotifications))
            *ptr = static_cast<IAudioProcessingObjectNotifications *>(this);
#endif
        else if (id == __uuidof(IAudioProcessingObjectRT))
            *ptr = static_cast<IAudioProcessingObjectRT *>(this);
        else if (id == __uuidof(IAudioProcessingObjectConfiguration))
            *ptr = static_cast<IAudioProcessingObjectConfiguration *>(this);
        else if (id == __uuidof(IAudioSystemEffects) || id == __uuidof(IAudioSystemEffects2) ||
                 id == __uuidof(IAudioSystemEffects3))
            *ptr = static_cast<IAudioSystemEffects3 *>(this);
        else
            return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Initialize(UINT32 size, BYTE *data) override {
        if (initialized)
            return APOERR_ALREADY_INITIALIZED;
        if (size || data) {
            if (!data || (size != sizeof(APOInitSystemEffects) && size != sizeof(APOInitSystemEffects2) &&
                          size != sizeof(APOInitSystemEffects3)))
                return E_INVALIDARG;
            APOInitBaseStruct base{};
            std::memcpy(&base, data, sizeof base);
            if (base.cbSize != size)
                return E_INVALIDARG;
            if (base.clsid != clsidOma)
                return APOERR_INVALID_APO_CLSID;
            BOOL only = FALSE;
            if (size == sizeof(APOInitSystemEffects2))
                std::memcpy(&only, data + offsetof(APOInitSystemEffects2, InitializeForDiscoveryOnly),
                            sizeof only);
            if (size == sizeof(APOInitSystemEffects3))
                std::memcpy(&only, data + offsetof(APOInitSystemEffects3, InitializeForDiscoveryOnly),
                            sizeof only);
            discovery = only != FALSE;
#ifdef OMADSP_EFX
            if (!discovery && size == sizeof(APOInitSystemEffects3)) {
                APOInitSystemEffects3 init{};
                std::memcpy(&init, data, sizeof init);
                configured = settings.open(init.pDeviceCollection);
                enhancements = settings.enhancements();
                updateState();
            }
#endif
        }
        initialized = true;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetRegistrationProperties(APO_REG_PROPERTIES **out) override {
        if (!out)
            return E_POINTER;
        auto *p = static_cast<APO_REG_PROPERTIES *>(CoTaskMemAlloc(sizeof(APO_REG_PROPERTIES)));
        *out = p;
        if (!p)
            return E_OUTOFMEMORY;
        *p = {};
        p->clsid = clsidOma;
        p->Flags = static_cast<APO_FLAG>(APO_FLAG_DEFAULT | APO_FLAG_INPLACE);
#ifdef OMADSP_EFX
        lstrcpyW(p->szFriendlyName, L"OmaDSP EFX");
#else
        lstrcpyW(p->szFriendlyName, L"OmaDSP W1 endpoint prototype");
#endif
        p->u32MajorVersion = 1;
        p->u32MinInputConnections = p->u32MaxInputConnections = 1;
        p->u32MinOutputConnections = p->u32MaxOutputConnections = 1;
        p->u32MaxInstances = 0xffffffffu;
        p->u32NumAPOInterfaces = 1;
        p->iidAPOInterfaceList[0] = __uuidof(IAudioProcessingObject);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Reset() override {
        if (!initialized)
            return APOERR_NOT_INITIALIZED;
        // The real-time thread owns the filter history while locked.
        resetPending.store(true);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetLatency(HNSTIME *t) override {
        if (!t)
            return E_POINTER;
        *t = 0;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetInputChannelCount(UINT32 *n) override {
        if (!n)
            return E_POINTER;
        *n = 2;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE IsInputFormatSupported(IAudioMediaType *a, IAudioMediaType *b,
                                                     IAudioMediaType **c) override {
        return supports(a, b, c);
    }
    HRESULT STDMETHODCALLTYPE IsOutputFormatSupported(IAudioMediaType *a, IAudioMediaType *b,
                                                      IAudioMediaType **c) override {
        return supports(a, b, c);
    }
    HRESULT STDMETHODCALLTYPE LockForProcess(UINT32 ni, APO_CONNECTION_DESCRIPTOR **in, UINT32 no,
                                             APO_CONNECTION_DESCRIPTOR **out) override {
        if (!initialized)
            return APOERR_NOT_INITIALIZED;
        if (discovery)
            return E_UNEXPECTED;
        if (locked)
            return APOERR_APO_LOCKED;
        if (ni != 1 || no != 1)
            return APOERR_NUM_CONNECTIONS_INVALID;
        if (!in || !out || !*in || !*out)
            return E_POINTER;
        const auto &a = **in;
        const auto &b = **out;
        if (a.u32Signature != APO_CONNECTION_DESCRIPTOR_SIGNATURE ||
            b.u32Signature != APO_CONNECTION_DESCRIPTOR_SIGNATURE)
            return E_INVALIDARG;
        auto *plan = lookup(a.pFormat);
        if (!plan || plan != lookup(b.pFormat))
            return APOERR_INVALID_CONNECTION_FORMAT;
        if (!a.u32MaxFrameCount || a.u32MaxFrameCount > 65536 || b.u32MaxFrameCount < a.u32MaxFrameCount)
            return APOERR_INVALID_OUTPUT_MAXFRAMECOUNT;
        if (plan->left_count > 34 || plan->right_count > 34)
            return APOERR_INVALID_COEFFCOUNT;
        if (!VirtualLock(this, sizeof *this))
            return HRESULT_FROM_WIN32(GetLastError());
#ifdef OMADSP_EFX
        // The engine suspends notifications between unlock and relock.
        AcquireSRWLockExclusive(&control);
        configured = settings.reload();
        enhancements = settings.enhancements();
        updateState();
        engine.plan.rate = plan->rate;
        settings.consume(engine.plan, true);
        ReleaseSRWLockExclusive(&control);
#else
        engine.plan = *plan;
#endif
        engine.reset();
        capacity = a.u32MaxFrameCount;
        locked = true;
        lastOn = false;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE UnlockForProcess() override {
        if (!locked)
            return APOERR_ALREADY_UNLOCKED;
        unlock();
        return S_OK;
    }
    UINT32 STDMETHODCALLTYPE CalcInputFrames(UINT32 n) override { return n; }
    UINT32 STDMETHODCALLTYPE CalcOutputFrames(UINT32 n) override { return n; }

    void STDMETHODCALLTYPE APOProcess(UINT32 ni, APO_CONNECTION_PROPERTY **in, UINT32 no,
                                      APO_CONNECTION_PROPERTY **out) override {
        if (no != 1 || !out || !*out)
            return;
        auto &dst = **out;
        if (dst.u32Signature != APO_CONNECTION_PROPERTY_SIGNATURE)
            return;
        const auto src = ni == 1 && in && *in ? **in : APO_CONNECTION_PROPERTY{};
        dst.u32BufferFlags = BUFFER_INVALID;
        dst.u32ValidFrameCount = 0;
        const auto frames = src.u32ValidFrameCount;
        if (!locked || src.u32Signature != APO_CONNECTION_PROPERTY_SIGNATURE || frames > capacity ||
            (src.u32BufferFlags != BUFFER_VALID && src.u32BufferFlags != BUFFER_SILENT))
            return;
        const bool silent = src.u32BufferFlags == BUFFER_SILENT;
        const auto bytes = size_t(frames) * 2 * sizeof(float);
        if (frames && (!dst.pBuffer || (!silent && !src.pBuffer)))
            return;
        constexpr size_t frameSize = 2 * sizeof(float);
        if (frames && (dst.pBuffer % frameSize || (!silent && src.pBuffer % frameSize)))
            return;
        if (!silent && src.pBuffer != dst.pBuffer) {
            const auto distance =
                src.pBuffer > dst.pBuffer ? src.pBuffer - dst.pBuffer : dst.pBuffer - src.pBuffer;
            if (distance < bytes)
                return;
        }
        const auto *x = reinterpret_cast<const float *>(src.pBuffer);
        auto *y = reinterpret_cast<float *>(dst.pBuffer);
#ifdef OMADSP_EFX
        const bool on = enabled.load();
        if (settings.consume(engine.plan))
            engine.reset();
        const bool active = on && engine.plan.gain >= 0;
#else
        const bool active = enabled.load(std::memory_order_relaxed);
#endif
        if (resetPending.exchange(false) || active != lastOn) {
            engine.reset();
            lastOn = active;
        }
        bool audible = false;
        if (!active && !silent) {
            if (bytes && x != y)
                std::memcpy(y, x, bytes);
            audible = frames != 0;
        } else {
            for (UINT32 i = 0; i < frames * 2; ++i) {
                y[i] = active ? engine.process(i % 2, silent ? 0.f : x[i]) : 0.f;
                audible |= y[i] != 0;
            }
        }
        dst.u32ValidFrameCount = frames;
        dst.u32BufferFlags = audible ? BUFFER_VALID : BUFFER_SILENT;
    }

    HRESULT STDMETHODCALLTYPE GetEffectsList(GUID **ids, UINT *n, HANDLE event) override {
        if (!ids || !n)
            return E_POINTER;
        *ids = nullptr;
        *n = 0;
        AcquireSRWLockExclusive(&control);
        HRESULT hr = legacy.replace(event);
        if (SUCCEEDED(hr) && enabled.load()) {
            *ids = static_cast<GUID *>(CoTaskMemAlloc(sizeof(GUID)));
            if (*ids) {
                **ids = effectOma;
                *n = 1;
            } else
                hr = E_OUTOFMEMORY;
        }
        ReleaseSRWLockExclusive(&control);
        return hr;
    }
    HRESULT STDMETHODCALLTYPE GetControllableSystemEffectsList(AUDIO_SYSTEMEFFECT **list, UINT *n,
                                                               HANDLE event) override {
        if (!list || !n)
            return E_POINTER;
        *n = 0;
        *list = static_cast<AUDIO_SYSTEMEFFECT *>(CoTaskMemAlloc(sizeof(AUDIO_SYSTEMEFFECT)));
        if (!*list)
            return E_OUTOFMEMORY;
        AcquireSRWLockExclusive(&control);
        HRESULT hr = modern.replace(event);
        if (SUCCEEDED(hr)) {
            **list = {effectOma, TRUE,
                      enabled.load() ? AUDIO_SYSTEMEFFECT_STATE_ON : AUDIO_SYSTEMEFFECT_STATE_OFF};
            *n = 1;
        } else {
            CoTaskMemFree(*list);
            *list = nullptr;
        }
        ReleaseSRWLockExclusive(&control);
        return hr;
    }
    HRESULT STDMETHODCALLTYPE SetAudioSystemEffectState(GUID id, AUDIO_SYSTEMEFFECT_STATE state) override {
        if (id != effectOma || (state != AUDIO_SYSTEMEFFECT_STATE_ON && state != AUDIO_SYSTEMEFFECT_STATE_OFF))
            return E_INVALIDARG;
        AcquireSRWLockExclusive(&control);
        const bool on = state == AUDIO_SYSTEMEFFECT_STATE_ON;
#ifdef OMADSP_EFX
        systemOn = on;
        updateState();
#else
        if (enabled.exchange(on) != on) {
            if (legacy.event)
                SetEvent(legacy.event);
            if (modern.event)
                SetEvent(modern.event);
        }
#endif
        ReleaseSRWLockExclusive(&control);
        return S_OK;
    }
};

class Factory final : public IClassFactory {
    std::atomic<ULONG> refs{1};

  public:
    Factory() { ++objects; }
    static void *operator new(size_t size) noexcept { return CoTaskMemAlloc(size); }
    static void operator delete(void *ptr) noexcept { CoTaskMemFree(ptr); }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        auto n = --refs;
        if (!n) {
            delete this;
            --objects;
        }
        return n;
    }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **out) override {
        if (!out)
            return E_POINTER;
        *out = nullptr;
        if (id != IID_IUnknown && id != IID_IClassFactory)
            return E_NOINTERFACE;
        *out = static_cast<IClassFactory *>(this);
        AddRef();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown *outer, REFIID id, void **out) override {
        if (!out)
            return E_POINTER;
        *out = nullptr;
        if (outer)
            return CLASS_E_NOAGGREGATION;
        auto *instance = new Endpoint;
        if (!instance)
            return E_OUTOFMEMORY;
        auto hr = instance->QueryInterface(id, out);
        instance->Release();
        return hr;
    }
    HRESULT STDMETHODCALLTYPE LockServer(BOOL on) override {
        if (on) {
            ++locks;
            return S_OK;
        }
        auto n = locks.load();
        while (n && !locks.compare_exchange_weak(n, n - 1)) {
        }
        return n ? S_OK : E_UNEXPECTED;
    }
};
} // namespace

STDAPI DllGetClassObject(REFCLSID clsid, REFIID iid, void **out) {
    if (!out)
        return E_POINTER;
    *out = nullptr;
    if (clsid != clsidOma)
        return CLASS_E_CLASSNOTAVAILABLE;
    auto *factory = new Factory;
    if (!factory)
        return E_OUTOFMEMORY;
    auto hr = factory->QueryInterface(iid, out);
    factory->Release();
    return hr;
}
STDAPI DllCanUnloadNow() { return objects.load() || locks.load() ? S_FALSE : S_OK; }
