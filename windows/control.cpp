// The packaged desktop companion writes one per-user CAPX property. It never
// registers an APO, changes routing or opens an audio stream.
#include "discovery.hpp"
#include "settings.hpp"
#include <cstdio>
#include <cwchar>
#include <fcntl.h>
#include <io.h>
#include <iostream>

namespace {
using oma_discovery::detail::Ref;
// Cached Microsoft MIDL headers do not provide MinGW UUID specializations.
constexpr GUID effectsStoreId{0x302ae7f9, 0xd7e0, 0x43e4, {0x97, 0x1b, 0x1f, 0x82, 0x93, 0x61, 0x3d, 0x2a}};

enum Result { ok, unavailable, invalid, inactive, denied, missingStore, writeFailed };

bool readPacket(std::istream &input, oma::Packet &packet) {
    return input.read(reinterpret_cast<char *>(&packet), sizeof packet) &&
           input.peek() == std::char_traits<char>::eof() && input.eof() && !input.bad() &&
           oma::valid(packet);
}

// Windows 11 Settings Framework. Both PROPVARIANTs borrow call-local data.
Result save(IMMDevice &device, oma::Packet *packet) {
    GUID context = oma::context;
    PROPVARIANT param{};
    param.vt = VT_CLSID;
    param.puuid = &context;
    Ref<IAudioSystemEffectsPropertyStore> effects;
    HRESULT hr = device.Activate(effectsStoreId, CLSCTX_INPROC_SERVER, &param,
                                 reinterpret_cast<void **>(&effects.ptr));
    if (FAILED(hr) || !effects.ptr)
        return hr == E_ACCESSDENIED ? denied : missingStore;
    Ref<IPropertyStore> store;
    hr = effects.ptr->OpenUserPropertyStore(STGM_READWRITE, &store.ptr);
    if (FAILED(hr) || !store.ptr)
        return hr == E_ACCESSDENIED ? denied : missingStore;

    PROPVARIANT value{}; // VT_EMPTY removes only OmaDSP's key when bypassing.
    if (packet) {
        value.vt = VT_BLOB;
        value.blob.cbSize = sizeof *packet;
        value.blob.pBlobData = reinterpret_cast<BYTE *>(packet);
    }
    hr = store.ptr->SetValue(oma::key, value);
    if (hr == S_OK)
        hr = store.ptr->Commit();
    return hr == S_OK ? ok : hr == E_ACCESSDENIED ? denied : writeFailed;
}

bool printableId(const std::wstring &id) {
    for (wchar_t ch : id)
        if (ch < 0x20 || ch == 0x7f)
            return false;
    return !id.empty() && id.size() <= 32767;
}

Result run(IMMDeviceEnumerator &source, const wchar_t *target, oma::Packet *packet, std::ostream &out) {
    if ((packet && (!target || !oma::valid(*packet))) || (target && !printableId(target)))
        return invalid;
    Ref<IMMDeviceCollection> devices;
    UINT count{};
    if (FAILED(source.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &devices.ptr)) ||
        !devices.ptr || FAILED(devices.ptr->GetCount(&count)))
        return unavailable;

    for (UINT i = 0; i < count; ++i) {
        Ref<IMMDevice> device;
        std::wstring id;
        DWORD state{};
        if (FAILED(devices.ptr->Item(i, &device.ptr)) || !device.ptr ||
            !oma_discovery::detail::readId(device.ptr, id) || !printableId(id) ||
            FAILED(device.ptr->GetState(&state)) || state != DEVICE_STATE_ACTIVE)
            continue;
        // Re-enumerate on every write and keep the exact object we checked.
        // A disconnected output must never redirect the write to the default.
        if (target) {
            if (id == target)
                return save(*device.ptr, packet);
            continue;
        }
        std::string line(id.size() * 4, '\0');
        int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, id.data(), static_cast<int>(id.size()),
                                        line.data(), static_cast<int>(line.size()), nullptr, nullptr);
        if (!bytes)
            continue;
        if (!out.write(line.data(), bytes).put('\n'))
            return unavailable;
    }
    return target ? inactive : ok;
}
} // namespace

#ifndef OMADSP_CONTROL_TEST
int wmain(int argc, wchar_t **argv) {
    const bool list = argc == 2 && !std::wcscmp(argv[1], L"list");
    const bool apply = argc == 3 && !std::wcscmp(argv[1], L"apply");
    const bool bypass = argc == 3 && !std::wcscmp(argv[1], L"bypass");
    if ((!list && !apply && !bypass) || (!list && !printableId(argv[2]))) {
        std::fputs("Usage: OmaDSP-Control.exe list | apply ID < packet.bin | bypass ID\n", stderr);
        return invalid;
    }
    oma::Packet packet{};
    if (apply && (_setmode(_fileno(stdin), _O_BINARY) == -1 || !readPacket(std::cin, packet)))
        return invalid;
    if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)))
        return unavailable;
    Result result = unavailable;
    {
        constexpr GUID enumeratorClass{0xbcde0395, 0xe52f, 0x467c, {0x8e, 0x3d, 0xc4, 0x57, 0x92, 0x91, 0x69, 0x2e}};
        constexpr GUID enumeratorId{0xa95664d2, 0x9614, 0x4f35, {0xa7, 0x46, 0xde, 0x8d, 0xb6, 0x36, 0x17, 0xe6}};
        Ref<IMMDeviceEnumerator> source;
        if (SUCCEEDED(CoCreateInstance(enumeratorClass, nullptr, CLSCTX_INPROC_SERVER, enumeratorId,
                                       reinterpret_cast<void **>(&source.ptr))) && source.ptr)
            result = run(*source.ptr, list ? nullptr : argv[2], apply ? &packet : nullptr, std::cout);
    }
    CoUninitialize();
    return result;
}
#endif
