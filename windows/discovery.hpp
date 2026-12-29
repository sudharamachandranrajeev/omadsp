#pragma once
// Future control-plane adapter. No activation, registry, device writes, or audio clients.
// Keep endpoint identifiers in memory and out of diagnostic exports.
#include <windows.h>
#include <mmdeviceapi.h>
#include <propsys.h>
#include <string>
#include <vector>
#include <utility>

namespace oma_discovery {
struct Output {
    std::wstring id;
    std::wstring friendlyName;
    bool multimediaDefault{};
    // Enumerating an output cannot prove that an APO is installed on it.
    bool processingEligible{};
};

namespace detail {
template <class T> struct Ref {
    T *ptr{};
    Ref() = default;
    Ref(const Ref &) = delete;
    Ref &operator=(const Ref &) = delete;
    ~Ref() {
        if (ptr)
            ptr->Release();
    }
};

inline bool readId(IMMDevice *device, std::wstring &id) {
    struct Id {
        LPWSTR text{};
        ~Id() { CoTaskMemFree(text); }
    } value;
    if (FAILED(device->GetId(&value.text)) || !value.text || !*value.text)
        return false;
    id = value.text;
    return true;
}

inline bool readName(IMMDevice *device, std::wstring &name) {
    // PKEY_Device_FriendlyName, defined locally to avoid a property-key import library.
    constexpr PROPERTYKEY key{{0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 14};
    Ref<IPropertyStore> store;
    if (FAILED(device->OpenPropertyStore(STGM_READ, &store.ptr)) || !store.ptr)
        return false;
    struct Property {
        PROPVARIANT v{};
        ~Property() { PropVariantClear(&v); }
    } value;
    if (FAILED(store.ptr->GetValue(key, &value.v)) || value.v.vt != VT_LPWSTR || !value.v.pwszVal ||
        !*value.v.pwszVal)
        return false;
    name = value.v.pwszVal;
    return true;
}
} // namespace detail

// The caller supplies a borrowed enumerator on its own COM control thread.
// S_FALSE means partial results due to a race or a missing property. A failed
// enumeration clears prior results. Absence of a multimedia default is valid.
inline HRESULT activeRenderOutputs(IMMDeviceEnumerator *source, std::vector<Output> &result) {
    result.clear();
    if (!source)
        return E_POINTER;
    detail::Ref<IMMDeviceCollection> devices;
    HRESULT hr = source->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &devices.ptr);
    if (FAILED(hr))
        return hr;
    if (!devices.ptr)
        return E_UNEXPECTED;
    UINT count{};
    hr = devices.ptr->GetCount(&count);
    if (FAILED(hr))
        return hr;

    detail::Ref<IMMDevice> selected;
    std::wstring selectedId;
    hr = source->GetDefaultAudioEndpoint(eRender, eMultimedia, &selected.ptr);
    bool partial = false;
    if (SUCCEEDED(hr)) {
        partial = !selected.ptr || !detail::readId(selected.ptr, selectedId);
    } else {
        partial = hr != HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
    }

    bool matched = false;
    for (UINT i = 0; i < count; ++i) {
        detail::Ref<IMMDevice> device;
        DWORD state{};
        Output row;
        if (FAILED(devices.ptr->Item(i, &device.ptr)) || !device.ptr || FAILED(device.ptr->GetState(&state)) ||
            state != DEVICE_STATE_ACTIVE || !detail::readId(device.ptr, row.id)) {
            partial = true;
            continue;
        }
        bool duplicate = false;
        for (const auto &previous : result)
            if (previous.id == row.id) {
                duplicate = true;
                break;
            }
        if (duplicate) {
            partial = true;
            continue;
        }
        if (!detail::readName(device.ptr, row.friendlyName)) {
            row.friendlyName = L"Unnamed output";
            partial = true;
        }
        row.multimediaDefault = !selectedId.empty() && row.id == selectedId;
        matched |= row.multimediaDefault;
        result.push_back(std::move(row));
    }
    return partial || (!selectedId.empty() && !matched) ? S_FALSE : S_OK;
}
} // namespace oma_discovery
