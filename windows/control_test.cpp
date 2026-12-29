// No COM activation or device access. All interfaces below are in-memory fakes.
#ifdef NDEBUG
#error Build the controller tests with assertions enabled
#endif
#define OMADSP_CONTROL_TEST
#include "control.cpp"
#include <cassert>
#include <cstdlib>
#include <cstring>
#include <sstream>

template <class T> struct Fake : T {
    ULONG refs{1};
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        assert(refs > 1);
        return --refs;
    }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID, void **) override { std::abort(); }
    T *retain() {
        AddRef();
        return this;
    }
};

struct Store final : Fake<IPropertyStore> {
    int writes{}, commits{};
    oma::Packet last{};
    bool cleared{};
    HRESULT writeResult{S_OK}, commitResult{S_OK};
    HRESULT STDMETHODCALLTYPE GetCount(DWORD *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE GetAt(DWORD, PROPERTYKEY *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE GetValue(REFPROPERTYKEY, PROPVARIANT *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE SetValue(REFPROPERTYKEY key, REFPROPVARIANT value) override {
        assert(key.fmtid == oma::context && key.pid == oma::key.pid);
        ++writes;
        cleared = value.vt == VT_EMPTY;
        if (!cleared) {
            assert(value.vt == VT_BLOB && value.blob.cbSize == sizeof last && value.blob.pBlobData);
            std::memcpy(&last, value.blob.pBlobData, sizeof last);
        }
        return writeResult;
    }
    HRESULT STDMETHODCALLTYPE Commit() override {
        ++commits;
        return commitResult;
    }
};

struct Effects final : Fake<IAudioSystemEffectsPropertyStore> {
    Store store;
    HRESULT access{S_OK};
    HRESULT STDMETHODCALLTYPE OpenUserPropertyStore(DWORD mode, IPropertyStore **out) override {
        assert(mode == STGM_READWRITE);
        if (SUCCEEDED(access))
            *out = store.retain();
        return access;
    }
    HRESULT STDMETHODCALLTYPE OpenDefaultPropertyStore(DWORD, IPropertyStore **) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE OpenVolatilePropertyStore(DWORD, IPropertyStore **) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE ResetUserPropertyStore() override { std::abort(); }
    HRESULT STDMETHODCALLTYPE ResetVolatilePropertyStore() override { std::abort(); }
    using Client = IAudioSystemEffectsPropertyChangeNotificationClient;
    HRESULT STDMETHODCALLTYPE RegisterPropertyChangeNotification(Client *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE UnregisterPropertyChangeNotification(Client *) override { std::abort(); }
};

struct Render final : Fake<IMMDevice> {
    const wchar_t *id;
    Effects effects;
    DWORD state{DEVICE_STATE_ACTIVE};
    HRESULT activation{S_OK};
    int calls{};
    explicit Render(const wchar_t *id) : id(id) {}
    HRESULT STDMETHODCALLTYPE GetId(LPWSTR *out) override {
        auto size = (std::wcslen(id) + 1) * sizeof(wchar_t);
        *out = static_cast<LPWSTR>(CoTaskMemAlloc(size));
        assert(*out);
        std::memcpy(*out, id, size);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetState(DWORD *out) override {
        *out = state;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Activate(REFIID iid, DWORD cls, PROPVARIANT *param, void **out) override {
        ++calls;
        assert(iid == effectsStoreId && cls == CLSCTX_INPROC_SERVER && param &&
               param->vt == VT_CLSID && param->puuid && *param->puuid == oma::context);
        if (SUCCEEDED(activation))
            *out = effects.retain();
        return activation;
    }
    HRESULT STDMETHODCALLTYPE OpenPropertyStore(DWORD, IPropertyStore **) override { std::abort(); }
};

struct Outputs final : Fake<IMMDeviceCollection> {
    Render first{L"first"}, second{L"test-\u03a9"};
    HRESULT STDMETHODCALLTYPE GetCount(UINT *out) override {
        *out = 2;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Item(UINT i, IMMDevice **out) override {
        assert(i < 2);
        *out = (i ? second : first).retain();
        return S_OK;
    }
};

struct Source final : Fake<IMMDeviceEnumerator> {
    Outputs outputs;
    HRESULT result{S_OK};
    HRESULT STDMETHODCALLTYPE EnumAudioEndpoints(EDataFlow flow, DWORD mask, IMMDeviceCollection **out) override {
        assert(flow == eRender && mask == DEVICE_STATE_ACTIVE);
        if (SUCCEEDED(result))
            *out = outputs.retain();
        return result;
    }
    HRESULT STDMETHODCALLTYPE GetDefaultAudioEndpoint(EDataFlow, ERole, IMMDevice **) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE GetDevice(LPCWSTR, IMMDevice **) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE RegisterEndpointNotificationCallback(IMMNotificationClient *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE UnregisterEndpointNotificationCallback(IMMNotificationClient *) override { std::abort(); }
};

int main() {
    const oma::Packet fixture{0x31414d4f, 1, {oma_preset::plans[0], oma_preset::plans[1], oma_preset::plans[2]}};
    std::string bytes(reinterpret_cast<const char *>(&fixture), sizeof fixture);
    std::istringstream exact(bytes), shortInput(bytes.substr(1)), extra(bytes + 'x');
    oma::Packet packet{};
    assert(!readPacket(shortInput, packet) && !readPacket(extra, packet) && readPacket(exact, packet));
    Source source;
    auto &outputs = source.outputs;
    auto &render = outputs.second;
    auto &store = render.effects.store;
    std::ostringstream ids;
    assert(run(source, nullptr, nullptr, ids) == ok && ids.str() == "first\ntest-\xce\xa9\n");
    assert(run(source, L"gone", &packet, ids) == inactive);
    render.state = DEVICE_STATE_UNPLUGGED;
    assert(run(source, render.id, &packet, ids) == inactive);
    render.state = DEVICE_STATE_ACTIVE;
    packet.plans[1].left_count = 35;
    assert(run(source, render.id, &packet, ids) == invalid);
    assert(run(source, L"bad\nid", nullptr, ids) == invalid && !render.calls);
    packet.plans[1].left_count = fixture.plans[1].left_count;
    assert(run(source, render.id, &packet, ids) == ok);
    assert(!store.cleared && !std::memcmp(&packet, &store.last, sizeof packet));
    assert(run(source, render.id, nullptr, ids) == ok && store.cleared);
    assert(store.writes == 2 && store.commits == 2);
    std::puts("PASS controller packet framing, UTF-8, render selection, per-user apply and bypass");

    store.writeResult = E_ACCESSDENIED;
    assert(run(source, render.id, &packet, ids) == denied && store.commits == 2);
    store.writeResult = S_OK;
    store.commitResult = E_FAIL;
    assert(run(source, render.id, &packet, ids) == writeFailed && store.commits == 3);
    render.effects.access = E_ACCESSDENIED;
    assert(run(source, render.id, nullptr, ids) == denied);
    render.activation = E_NOINTERFACE;
    assert(run(source, render.id, &packet, ids) == missingStore);
    source.result = E_FAIL;
    assert(run(source, render.id, nullptr, ids) == unavailable);
    assert(!outputs.first.calls && store.writes == 4);
    assert(outputs.refs == 1 && outputs.first.refs == 1 && render.refs == 1 &&
           render.effects.refs == 1 && store.refs == 1);
    std::puts("PASS stale IDs, access denial, commit failure, missing effects, no leaked COM refs");
}
