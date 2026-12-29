// This is an isolated numerical preview. It never opens a sound device.
// Build this translation unit alone, without apo.def or a second copy of apo.cpp.
#define OMADSP_PREVIEW 1
#include "apo.cpp"

namespace {
struct PreviewFormat final : IAudioMediaType {
    ULONG refs = 1;
    int rate;
    explicit PreviewFormat(int fs) : rate(fs) {}
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override { return --refs; }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
        if (!out)
            return E_POINTER;
        *out = nullptr;
        if (iid != IID_IUnknown && iid != __uuidof(IAudioMediaType))
            return E_NOINTERFACE;
        *out = this;
        AddRef();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE IsCompressedFormat(BOOL *compressed) override {
        if (!compressed)
            return E_POINTER;
        *compressed = FALSE;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE IsEqual(IAudioMediaType *, DWORD *) override { return E_NOTIMPL; }
    const WAVEFORMATEX *STDMETHODCALLTYPE GetAudioFormat() override { return nullptr; }
    HRESULT STDMETHODCALLTYPE GetUncompressedAudioFormat(UNCOMPRESSEDAUDIOFORMAT *out) override {
        if (!out)
            return E_POINTER;
        *out = {floatAudio, 2, 4, 32, static_cast<float>(rate), 3};
        return S_OK;
    }
};

bool loadChain(oma_preset::Biquad *chain, int count, const double *&src) {
    for (int i = 0; i < count; ++i, src += 5) {
        for (int k = 0; k < 5; ++k)
            if (!std::isfinite(src[k]) || std::abs(src[k]) > 64)
                return false;
        // Jury stability criterion for z^2 + a1 z + a2.
        if (std::abs(src[4]) >= 1 || std::abs(src[3]) >= 1 + src[4])
            return false;
        chain[i] = {src[0], src[1], src[2], src[3], src[4]};
    }
    return true;
}

float level(float peak) { return peak <= 0.000015848932f ? -96.f : 20.f * std::log10(peak); }

struct PreviewInstance {
    Endpoint *object = new Endpoint;
    ~PreviewInstance() {
        if (object)
            object->Release();
    }
};
} // namespace

// The caller owns 5 * (nl + nr) doubles and four floats, aligned and non-overlapping.
// No pointer is retained after return. Each tick renders an independent finite window.
// Error codes: -1 parameters, -2 coefficients, -3 initialization, -4 callback.
extern "C" __declspec(dllexport) int oma_render(int rate, int enabled, double *coeffs, int nl, int nr, double gain,
                                                float *peaks) {
    if (!peaks || reinterpret_cast<UINT_PTR>(peaks) % alignof(float))
        return -1;
    for (int i = 0; i < 4; ++i)
        peaks[i] = -96.f;
    if ((rate != 44100 && rate != 48000 && rate != 96000) || (enabled != 0 && enabled != 1) || nl < 0 || nl > 34 ||
        nr < 0 || nr > 34 || !std::isfinite(gain) || gain < 0 || gain > 64 ||
        ((nl || nr) && (!coeffs || reinterpret_cast<UINT_PTR>(coeffs) % alignof(double))))
        return -1;
    const double *read = coeffs;
    Plan plan{};
    plan.rate = rate;
    plan.gain = gain;
    plan.left_count = nl;
    plan.right_count = nr;
    if (!loadChain(plan.left, nl, read) || !loadChain(plan.right, nr, read))
        return -2;

    constexpr unsigned frames = 1024;
    alignas(16) float in[frames * 2], out[frames * 2];
    PreviewFormat format(rate);
    APO_CONNECTION_DESCRIPTOR input{APO_CONNECTION_BUFFER_TYPE_EXTERNAL, reinterpret_cast<UINT_PTR>(in), frames,
                                    &format, APO_CONNECTION_DESCRIPTOR_SIGNATURE};
    APO_CONNECTION_DESCRIPTOR output{APO_CONNECTION_BUFFER_TYPE_EXTERNAL, reinterpret_cast<UINT_PTR>(out), frames,
                                     &format, APO_CONNECTION_DESCRIPTOR_SIGNATURE};
    auto *a = &input;
    auto *b = &output;
    PreviewInstance owner;
    auto *apo = owner.object;
    if (!apo || FAILED(apo->Initialize(0, nullptr)) || FAILED(apo->LockForProcess(1, &a, 1, &b)) ||
        !apo->setPreviewPlan(plan) ||
        FAILED(apo->SetAudioSystemEffectState(effectOma, enabled ? AUDIO_SYSTEMEFFECT_STATE_ON
                                                                 : AUDIO_SYSTEMEFFECT_STATE_OFF)))
        return -3;

    // The left reference stays at 1 kHz. The right probe samples bass, midrange and treble.
    static std::atomic<unsigned> tick{0};
    const auto step = tick.fetch_add(1, std::memory_order_relaxed) % 120;
    constexpr double tau = 6.283185307179586;
    const double left = .38 + .17 * std::sin(tau * step / 40);
    const double right = .42 + .15 * std::cos(tau * step / 30);
    float peak[4]{};
    APO_CONNECTION_PROPERTY src{input.pBuffer, frames, BUFFER_VALID, APO_CONNECTION_PROPERTY_SIGNATURE};
    APO_CONNECTION_PROPERTY dst{output.pBuffer, 0, BUFFER_INVALID, APO_CONNECTION_PROPERTY_SIGNATURE};
    auto *pin = &src;
    auto *pout = &dst;
    // Discard startup transients before taking the maximum sample magnitude.
    for (unsigned block = 0; block < 3; ++block) {
        for (unsigned i = 0; i < frames; ++i) {
            const double t = tau * (block * frames + i) / rate;
            in[2 * i] = static_cast<float>(left * std::sin(1000 * t));
            in[2 * i + 1] = static_cast<float>(
                right * (.46 * std::sin(80 * t) + .33 * std::sin(1000 * t) + .21 * std::sin(8000 * t)));
        }
        apo->APOProcess(1, &pin, 1, &pout);
        if (dst.u32ValidFrameCount != frames ||
            (dst.u32BufferFlags != BUFFER_VALID && dst.u32BufferFlags != BUFFER_SILENT))
            return -4;
        if (block == 2)
            for (unsigned i = 0; i < 2 * frames; ++i) {
                const auto side = i % 2;
                if (!std::isfinite(out[i]))
                    return -4;
                if (std::abs(out[i]) > peak[side])
                    peak[side] = std::abs(out[i]);
                if (std::abs(in[i]) > peak[side + 2])
                    peak[side + 2] = std::abs(in[i]);
            }
    }
    for (int i = 0; i < 4; ++i)
        peaks[i] = level(peak[i]);
    return 0;
}
