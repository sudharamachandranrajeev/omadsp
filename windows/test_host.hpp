#pragma once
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
