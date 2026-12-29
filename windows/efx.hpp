#pragma once
#include "settings.hpp"
#ifdef __MINGW32__
__CRT_UUID_DECL(IAudioProcessingObjectNotifications,0x56b0c76f,0x02fd,0x4b21,0xa5,0x2e,0x9f,0x82,0x19,0xfc,0x86,0xe4)
__CRT_UUID_DECL(IAudioSystemEffectsPropertyStore,0x302ae7f9,0xd7e0,0x43e4,0x97,0x1b,0x1f,0x82,0x93,0x61,0x3d,0x2a)
#endif

namespace oma {
inline constexpr PROPERTYKEY disableFx{
    {0x1da5d803,0xd492,0x4edd,{0x8c,0x23,0xe0,0xc0,0xff,0xee,0x7f,0x0e}},5};
// Serialized control writers own back. One audio reader owns front. The
// exchange transfers exclusive ownership of a third slot, even across relocks.
class Settings {
    static_assert(std::atomic<unsigned>::is_always_lock_free);
    static constexpr unsigned dirty = 4;
    Packet slots[3]{};
    unsigned front = 0, back = 2;
    std::atomic<unsigned> middle{1};
    IMMDevice *endpoint{};

  public:
    ~Settings() {
        if (endpoint)
            endpoint->Release();
    }

    bool refresh(IPropertyStore *store) {
        PROPVARIANT value{};
        Packet &next = slots[back];
        bool ok = false;
        if (store && SUCCEEDED(store->GetValue(key, &value)) && value.vt == VT_BLOB &&
            value.blob.cbSize == sizeof next && value.blob.pBlobData) {
            std::memcpy(&next, value.blob.pBlobData, sizeof next);
            ok = valid(next);
        }
        PropVariantClear(&value);
        if (!ok)
            next = {};
        back = middle.exchange(back | dirty) & ~dirty;
        return ok;
    }

    bool open(IMMDeviceCollection *devices) {
        UINT n{};
        if (!devices || FAILED(devices->GetCount(&n)) || !n ||
            FAILED(devices->Item(n - 1, &endpoint)) || !endpoint)
            return false;
        return reload();
    }

    bool reload() {
        if (!endpoint)
            return refresh(nullptr);
        GUID id = context;
        PROPVARIANT activation{};
        activation.vt = VT_CLSID;
        activation.puuid = &id; // borrowed for the synchronous Activate call
        IAudioSystemEffectsPropertyStore *fx{};
        if (FAILED(endpoint->Activate(__uuidof(IAudioSystemEffectsPropertyStore), CLSCTX_INPROC_SERVER,
                                      &activation, reinterpret_cast<void **>(&fx))) || !fx)
            return refresh(nullptr);
        IPropertyStore *store{};
        HRESULT hr = fx->OpenUserPropertyStore(STGM_READ, &store);
        fx->Release();
        if (FAILED(hr) || !store)
            return refresh(nullptr);
        bool ok = refresh(store);
        store->Release();
        return ok;
    }

    static bool allowed(IPropertyStore *store) {
        PROPVARIANT v{};
        const bool ok = store && SUCCEEDED(store->GetValue(disableFx, &v)) &&
                        (v.vt == VT_EMPTY || (v.vt == VT_UI4 && !v.ulVal));
        PropVariantClear(&v);
        return ok;
    }

    bool enhancements() const {
        IPropertyStore *store{};
        if (!endpoint || FAILED(endpoint->OpenPropertyStore(STGM_READ, &store)) || !store)
            return false;
        bool ok = allowed(store);
        store->Release();
        return ok;
    }

    HRESULT subscribe(APO_NOTIFICATION_DESCRIPTOR **out, DWORD *count) {
        if (!out || !count)
            return E_POINTER;
        *count = 0;
        *out = nullptr;
        if (!endpoint)
            return S_OK;
        auto *d = static_cast<APO_NOTIFICATION_DESCRIPTOR *>(CoTaskMemAlloc(2 * sizeof(APO_NOTIFICATION_DESCRIPTOR)));
        if (!d)
            return E_OUTOFMEMORY;
        *d = {};
        d->type = APO_NOTIFICATION_TYPE_SYSTEM_EFFECTS_PROPERTY_CHANGE;
        endpoint->AddRef();
        d->audioSystemEffectsPropertyChange = {endpoint, context};
        d[1] = {};
        d[1].type = APO_NOTIFICATION_TYPE_ENDPOINT_PROPERTY_CHANGE;
        endpoint->AddRef();
        d[1].audioEndpointPropertyChange.device = endpoint;
        *out = d;
        *count = 2;
        return S_OK;
    }

    bool matches(const AUDIO_SYSTEMEFFECTS_PROPERTY_CHANGE_NOTIFICATION &n) const {
        if (!endpoint || !n.endpoint || n.propertyStoreContext != context ||
            n.propertyStoreType != AUDIO_SYSTEMEFFECTS_PROPERTYSTORE_TYPE_USER ||
            n.propertyKey.fmtid != key.fmtid || n.propertyKey.pid != key.pid)
            return false;
        return sameEndpoint(n.endpoint);
    }

    bool sameEndpoint(IMMDevice *device) const {
        if (!endpoint || !device)
            return false;
        if (endpoint == device)
            return true;
        LPWSTR a{}, b{};
        bool same = SUCCEEDED(endpoint->GetId(&a)) && SUCCEEDED(device->GetId(&b)) &&
                    a && b && lstrcmpW(a, b) == 0;
        CoTaskMemFree(a);
        CoTaskMemFree(b);
        return same;
    }

    // No waits, property reads, allocations or COM calls on the render thread.
    bool consume(oma_preset::Plan &plan, bool force = false) {
        if (middle.load() & dirty)
            front = middle.exchange(front) & ~dirty;
        else if (!force)
            return false;
        const unsigned rate = plan.rate;
        plan = {};
        plan.rate = rate;
        plan.gain = -1; // Empty slot always bypasses, including during a concurrent clear.
        for (const auto &p : slots[front].plans)
            if (p.rate == rate)
                plan = p;
        return true;
    }
};
} // namespace oma
