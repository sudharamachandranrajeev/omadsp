// Only in-memory COM stand-ins are passed to the adapter. No device discovery.
#include "discovery.hpp"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>

#define CHECK(test)                                                                                               \
    do {                                                                                                          \
        if (!(test)) {                                                                                            \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #test);                                          \
            std::exit(1);                                                                                         \
        }                                                                                                         \
    } while (0)
using oma_discovery::activeRenderOutputs;
using oma_discovery::Output;

template <class T> struct Stub : T {
    ULONG references{1};
    ULONG STDMETHODCALLTYPE AddRef() override { return ++references; }
    ULONG STDMETHODCALLTYPE Release() override {
        CHECK(references > 1);
        return --references;
    }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID, void **) override { std::abort(); }
    T *borrow() {
        AddRef();
        return this;
    }
};

LPWSTR copyWide(LPCWSTR text) {
    const size_t bytes = (std::wcslen(text) + 1) * sizeof(wchar_t);
    auto *copy = static_cast<LPWSTR>(CoTaskMemAlloc(bytes));
    CHECK(copy);
    std::memcpy(copy, text, bytes);
    return copy;
}

struct Properties final : Stub<IPropertyStore> {
    LPCWSTR name{};
    HRESULT STDMETHODCALLTYPE GetCount(DWORD *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE GetAt(DWORD, PROPERTYKEY *) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE GetValue(REFPROPERTYKEY key, PROPVARIANT *v) override {
        CHECK(key.pid == 14 && key.fmtid.Data1 == 0xa45c254e);
        if (name) {
            v->vt = VT_LPWSTR;
            v->pwszVal = copyWide(name);
        } else {
            v->vt = VT_UI4;
            v->ulVal = 7;
        }
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE SetValue(REFPROPERTYKEY, REFPROPVARIANT) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE Commit() override { std::abort(); }
};

struct Device final : Stub<IMMDevice> {
    LPCWSTR id;
    Properties properties;
    DWORD state = DEVICE_STATE_ACTIVE;
    bool denyProperties = false;
    Device(LPCWSTR key, LPCWSTR label) : id(key) { properties.name = label; }
    HRESULT STDMETHODCALLTYPE Activate(REFIID, DWORD, PROPVARIANT *, void **) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE OpenPropertyStore(DWORD mode, IPropertyStore **out) override {
        CHECK(mode == STGM_READ);
        if (denyProperties)
            return E_ACCESSDENIED;
        *out = properties.borrow();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetId(LPWSTR *out) override {
        if (!id)
            return E_FAIL;
        *out = copyWide(id);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetState(DWORD *out) override {
        *out = state;
        return S_OK;
    }
};

struct Collection final : Stub<IMMDeviceCollection> {
    std::vector<Device *> rows;
    HRESULT countResult = S_OK;
    HRESULT STDMETHODCALLTYPE GetCount(UINT *out) override {
        *out = static_cast<UINT>(rows.size());
        return countResult;
    }
    HRESULT STDMETHODCALLTYPE Item(UINT index, IMMDevice **out) override {
        CHECK(index < rows.size());
        if (!rows[index])
            return E_FAIL;
        *out = rows[index]->borrow();
        return S_OK;
    }
};

struct Source final : Stub<IMMDeviceEnumerator> {
    Collection devices;
    Device *selected = nullptr;
    HRESULT enumerateResult = S_OK;
    HRESULT missing = HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
    HRESULT STDMETHODCALLTYPE EnumAudioEndpoints(EDataFlow flow, DWORD mask, IMMDeviceCollection **out) override {
        CHECK(flow == eRender && mask == DEVICE_STATE_ACTIVE);
        if (FAILED(enumerateResult))
            return enumerateResult;
        *out = devices.borrow();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetDefaultAudioEndpoint(EDataFlow flow, ERole role, IMMDevice **out) override {
        CHECK(flow == eRender && role == eMultimedia);
        if (!selected)
            return missing;
        *out = selected->borrow();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetDevice(LPCWSTR, IMMDevice **) override { std::abort(); }
    HRESULT STDMETHODCALLTYPE RegisterEndpointNotificationCallback(IMMNotificationClient *) override {
        std::abort();
    }
    HRESULT STDMETHODCALLTYPE UnregisterEndpointNotificationCallback(IMMNotificationClient *) override {
        std::abort();
    }
};

int main() {
    Device a(L"test-a", L"Test headphones"), b(L"test-b", L"USB \u03a9"), unknown(L"test-c", nullptr),
        invalid(nullptr, L"Missing ID"), removed(L"gone", L"Unplugged"), alias(L"test-b", L"Duplicate");
    Source source;
    std::vector<Output> outputs;
    CHECK(activeRenderOutputs(&source, outputs) == S_OK && outputs.empty());
    source.devices.rows = {&a, &b};
    source.selected = &alias;
    CHECK(activeRenderOutputs(&source, outputs) == S_OK && outputs.size() == 2);
    CHECK(outputs[0].id == L"test-a" && outputs[0].friendlyName == L"Test headphones");
    CHECK(!outputs[0].multimediaDefault && outputs[1].multimediaDefault &&
          outputs[1].friendlyName == L"USB \u03a9");
    CHECK(!outputs[0].processingEligible && !outputs[1].processingEligible);
    source.selected = nullptr;
    CHECK(activeRenderOutputs(&source, outputs) == S_OK && !outputs[0].multimediaDefault &&
          !outputs[1].multimediaDefault);
    source.missing = E_ACCESSDENIED;
    CHECK(activeRenderOutputs(&source, outputs) == S_FALSE && outputs.size() == 2 &&
          !outputs[1].multimediaDefault);
    std::puts(
        "PASS fake render enumerator, default by ID, missing default, UTF-16 names, no processing eligibility");
    a.denyProperties = true;
    removed.state = DEVICE_STATE_UNPLUGGED;
    source.devices.rows = {&a, nullptr, &unknown, &invalid, &removed, &alias, &b};
    source.selected = &removed;
    CHECK(activeRenderOutputs(&source, outputs) == S_FALSE && outputs.size() == 3);
    CHECK(outputs[0].friendlyName == L"Unnamed output" && outputs[1].friendlyName == L"Unnamed output");
    for (const auto &row : outputs)
        CHECK(!row.multimediaDefault && !row.processingEligible);
    source.devices.countResult = E_FAIL;
    CHECK(activeRenderOutputs(&source, outputs) == E_FAIL && outputs.empty());
    source.enumerateResult = E_ACCESSDENIED;
    CHECK(activeRenderOutputs(&source, outputs) == E_ACCESSDENIED && outputs.empty());
    CHECK(activeRenderOutputs(nullptr, outputs) == E_POINTER && outputs.empty());
    CHECK(source.references == 1 && source.devices.references == 1);
    for (const auto *d : {&a, &b, &unknown, &invalid, &removed, &alias})
        CHECK(d->references == 1 && d->properties.references == 1);
    std::puts(
        "PASS unreadable names, invalid ID, removed output, duplicates, failed discovery, no leaked COM refs");
}
