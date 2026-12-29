// Load the actual EFX DLL without registration. All COM inputs are local fakes.
#include "test_host.hpp"
#include <atomic>
#include "efx.hpp"

template<class T> struct Fake : T {
    ULONG refs{1};
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override { CHECK(refs > 1); return --refs; }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID, void **) override { return E_NOINTERFACE; }
};

struct Store : Fake<IPropertyStore> {
    oma::Packet packet{0x31414d4f, 1, {}};
    DWORD length = sizeof packet;
    ULONG disabled{};
    Store() {
        for (unsigned i = 0; i < 3; ++i) {
            packet.plans[i].rate = oma_preset::plans[i].rate;
            packet.plans[i].gain = (i+1) * .25;
        }
    }
    HRESULT STDMETHODCALLTYPE GetValue(REFPROPERTYKEY k, PROPVARIANT *v) override {
        if (k.fmtid == oma::disableFx.fmtid && k.pid == 5) {
            v->vt = VT_UI4;
            v->ulVal = disabled;
            return S_OK;
        }
        CHECK(k.fmtid == oma::context && k.pid == 2);
        if (!length)
            return S_OK;
        v->vt = VT_BLOB;
        v->blob = {length, static_cast<BYTE *>(CoTaskMemAlloc(length))};
        CHECK(v->blob.pBlobData && length <= sizeof packet);
        std::memcpy(v->blob.pBlobData, &packet, length);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetCount(DWORD *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE GetAt(DWORD, PROPERTYKEY *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE SetValue(REFPROPERTYKEY, REFPROPVARIANT) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE Commit() override { std::abort(); }
};

using Listener = IAudioSystemEffectsPropertyChangeNotificationClient;
struct Effects : Fake<IAudioSystemEffectsPropertyStore> {
    Store store;
    HRESULT STDMETHODCALLTYPE OpenUserPropertyStore(DWORD mode, IPropertyStore **out) override {
        CHECK(mode == STGM_READ);
        store.AddRef();
        *out = &store;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE OpenDefaultPropertyStore(DWORD, IPropertyStore **) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE OpenVolatilePropertyStore(DWORD, IPropertyStore **) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE ResetUserPropertyStore() override { std::abort(); }
    HRESULT STDMETHODCALLTYPE ResetVolatilePropertyStore() override { std::abort(); }
    HRESULT STDMETHODCALLTYPE RegisterPropertyChangeNotification(Listener *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE UnregisterPropertyChangeNotification(Listener *) override { std::abort(); }
};

struct Device : Fake<IMMDevice> {
    Effects effects;
    HRESULT STDMETHODCALLTYPE Activate(REFIID id, DWORD, PROPVARIANT *v, void **out) override {
        CHECK(id == __uuidof(IAudioSystemEffectsPropertyStore) && v->vt == VT_CLSID && *v->puuid == oma::context);
        effects.AddRef();
        *out = &effects;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetId(LPWSTR *) override { return E_FAIL; }
    HRESULT STDMETHODCALLTYPE GetState(DWORD *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE OpenPropertyStore(DWORD mode, IPropertyStore **out) override {
        return effects.OpenUserPropertyStore(mode, out);
    }
};

struct Collection : Fake<IMMDeviceCollection> {
    Device device;
    HRESULT STDMETHODCALLTYPE GetCount(UINT *n) override { *n = 2; return S_OK; }
    HRESULT STDMETHODCALLTYPE Item(UINT index, IMMDevice **out) override {
        CHECK(index == 1);
        device.AddRef();
        *out = &device;
        return S_OK;
    }
};

int main() {
    HMODULE dll = LoadLibraryExW(L"OmaDSP-EFX.dll", nullptr, LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    CHECK(dll);
    auto factoryFn = reinterpret_cast<decltype(&DllGetClassObject)>(GetProcAddress(dll,"DllGetClassObject"));
    auto unload = reinterpret_cast<decltype(&DllCanUnloadNow)>(GetProcAddress(dll,"DllCanUnloadNow"));
    CHECK(factoryFn && unload);
    IClassFactory *factory{};
    OK(factoryFn(clsidOma, IID_IClassFactory, reinterpret_cast<void **>(&factory)));
    for (unsigned i = 0; i < 3; ++i) {
        Collection devices;
        auto &device = devices.device;
        auto &store = device.effects.store;
        auto &plan = store.packet.plans[i];
        auto *apo = create(factory);
        auto *cfg = get<IAudioProcessingObjectConfiguration>(apo);
        auto *rt = get<IAudioProcessingObjectRT>(apo);
        auto *fx = get<IAudioSystemEffects3>(apo);
        auto *events = get<IAudioProcessingObjectNotifications>(apo);
        APOInitSystemEffects3 init{};
        init.APOInit = {sizeof init, clsidOma};
        init.pDeviceCollection = &devices;
        OK(apo->Initialize(sizeof init, reinterpret_cast<BYTE *>(&init)));
        APO_NOTIFICATION_DESCRIPTOR *desc{};
        DWORD count{};
        OK(events->GetApoNotificationRegistrationInfo(&desc, &count));
        CHECK(count == 2 && desc->type == APO_NOTIFICATION_TYPE_SYSTEM_EFFECTS_PROPERTY_CHANGE);
        CHECK(desc[1].type == APO_NOTIFICATION_TYPE_ENDPOINT_PROPERTY_CHANGE);
        desc[1].audioEndpointPropertyChange.device->Release();
        CHECK(desc->audioSystemEffectsPropertyChange.device == &device);
        desc->audioSystemEffectsPropertyChange.device->Release();
        CoTaskMemFree(desc);
        Media m;
        m.f.fFramesPerSecond = plan.rate;
        alignas(8) float data[2]{};
        APO_CONNECTION_DESCRIPTOR d{APO_CONNECTION_BUFFER_TYPE_EXTERNAL, reinterpret_cast<UINT_PTR>(data),
                                    1, &m, APO_CONNECTION_DESCRIPTOR_SIGNATURE};
        auto *pd = &d;
        OK(cfg->LockForProcess(1,&pd,1,&pd));
        auto check = [&](double gain) {
            data[0] = .5f;
            data[1] = -.25f;
            APO_CONNECTION_PROPERTY p{d.pBuffer, 1, BUFFER_VALID, APO_CONNECTION_PROPERTY_SIGNATURE};
            auto *pp = &p;
            rt->APOProcess(1,&pp,1,&pp);
            CHECK(data[0] == .5 * gain && data[1] == -.25 * gain && p.u32BufferFlags == BUFFER_VALID);
        };
        check(plan.gain);
        APO_NOTIFICATION n{};
        n.type = APO_NOTIFICATION_TYPE_SYSTEM_EFFECTS_PROPERTY_CHANGE;
        auto &change = n.audioSystemEffectsPropertyChange;
        Device other;
        change = {&other, oma::context, AUDIO_SYSTEMEFFECTS_PROPERTYSTORE_TYPE_USER, &store, oma::key};
        auto notify = [&] { events->HandleNotification(&n); };
        double old = plan.gain;
        plan.gain = .125;
        notify();
        check(old);
        change.endpoint = &device;
        ++change.propertyKey.pid;
        notify();
        check(old);
        --change.propertyKey.pid;
        notify();
        check(.125);
        APO_NOTIFICATION master{};
        master.type = APO_NOTIFICATION_TYPE_ENDPOINT_PROPERTY_CHANGE;
        master.audioEndpointPropertyChange = {&device, &store, oma::disableFx};
        store.disabled = 1;
        events->HandleNotification(&master);
        notify();
        check(1);
        store.disabled = 0;
        events->HandleNotification(&master);
        check(.125);
        OK(fx->SetAudioSystemEffectState(effectOma, AUDIO_SYSTEMEFFECT_STATE_OFF));
        plan.gain = .375;
        notify();
        check(1);
        OK(fx->SetAudioSystemEffectState(effectOma, AUDIO_SYSTEMEFFECT_STATE_ON));
        check(.375);
        store.length--;
        notify();
        check(1);
        store.length = sizeof store.packet;
        plan.left_count = 35;
        notify();
        check(1);
        plan.left_count = 1;
        plan.left[0].a2 = 1;
        notify();
        check(1);
        plan.left_count = 0;
        plan.gain = NAN;
        notify();
        check(1);
        plan.gain = .625;
        notify();
        plan.gain = .875;
        notify();
        check(.875);
        OK(cfg->UnlockForProcess());
        plan.gain = .625; // No notifications while unlocked.
        OK(cfg->LockForProcess(1,&pd,1,&pd));
        check(.625);
        OK(cfg->UnlockForProcess());
        store.length = 0;
        OK(cfg->LockForProcess(1,&pd,1,&pd));
        check(1);
        store.length = sizeof store.packet;
        notify();
        check(.625);
        store.length = 0;
        notify();
        check(1);
        OK(cfg->UnlockForProcess());
        events->Release();
        fx->Release();
        rt->Release();
        cfg->Release();
        CHECK(!apo->Release());
        CHECK(device.refs == 1 && device.effects.refs == 1 && store.refs == 1);
        std::printf("PASS EFX %u Hz: store, notifications, isolation, bypass, malformed profiles, relock\n",plan.rate);
    }
    factory->Release();
    OK(unload());
    CHECK(FreeLibrary(dll));
}
