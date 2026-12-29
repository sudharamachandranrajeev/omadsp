/* Private LADSPA 1.1 plugin. Build beside omadspd with
 * cc -std=c11 -fPIC -shared -O2 -o libomadsp_fx.so omadsp_fx.c -lm
 * The PipeWire graph always places its existing true-peak limiter after this stage.
 * No files, locks, allocation or system calls in run(). */
#include <math.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

/* Minimal ABI declarations for hosts without the optional LADSPA SDK installed.
 * Layout reference: https://www.ladspa.org/ladspa_sdk/ladspa.h.txt */
typedef struct { int flags; float lo, hi; } Hint;
typedef struct Descriptor Descriptor;
struct Descriptor {
    unsigned long id;
    const char *label;
    int properties;
    const char *name, *maker, *copyright;
    unsigned long count;
    const int *kinds;
    const char *const *names;
    const Hint *hints;
    void *data;
    void *(*create)(const Descriptor *, unsigned long);
    void (*connect)(void *, unsigned long, float *);
    void (*activate)(void *);
    void (*run)(void *, unsigned long);
    void (*add)(void *, unsigned long);
    void (*set_gain)(void *, float);
    void (*deactivate)(void *);
    void (*cleanup)(void *);
};

enum { IN_L, IN_R, OUT_L, OUT_R, ENABLED, BALANCE, WIDTH, MONO, CROSSFEED,
       SPATIAL, WET, LEVELER, TARGET, COMPRESSOR, THRESHOLD, RATIO, COUNT };
static const char *const names[COUNT] = {
    "in_l", "in_r", "out_l", "out_r", "enabled", "balance", "width", "mono",
    "crossfeed", "spatial", "wet", "leveler", "target", "compressor", "threshold", "ratio"
};
/* Input=1, output=2, control=4, audio=8. All control ranges are bounded. */
static const int kinds[COUNT] = {9, 9, 10, 10, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5};
static const Hint hints[COUNT] = {
    [ENABLED]={3,0,1}, [BALANCE]={3,-1,1}, [WIDTH]={3,0,2}, [MONO]={3,0,1},
    [CROSSFEED]={3,0,2}, [SPATIAL]={3,0,1}, [WET]={3,0,1}, [LEVELER]={3,0,1},
    [TARGET]={3,-40,-6}, [COMPRESSOR]={3,0,1}, [THRESHOLD]={3,-60,0}, [RATIO]={3,1,20}
};
static const float defaults[COUNT] = {
    [ENABLED]=1, [WIDTH]=1, [TARGET]=-18, [THRESHOLD]=-18, [RATIO]=3
};

typedef struct { float *buffer; unsigned length, cursor, used; } Delay;
typedef struct {
    float *ports[COUNT];
    float settings[COUNT], previous[COUNT];
    unsigned fade, remaining;
    float lp, attack, release, average, adjust;
    float low_l, low_r, power, level, gain;
    bool initialized;
    Delay lines[8];
    float samples[];
} Fx;

static float bound(float v, float lo, float hi) {
    return v < lo ? lo : v > hi ? hi : v;
}

static float clean(float x) {
    return !isfinite(x) || fabsf(x) < 1e-20f ? 0.f : bound(x, -64.f, 64.f);
}

static float tap(Delay *line) {
    return line->used == line->length ? line->buffer[line->cursor] : 0.f;
}

static void push(Delay *line, float x) {
    line->buffer[line->cursor] = clean(x);
    if (++line->cursor == line->length) line->cursor = 0;
    if (line->used < line->length) line->used++;
}

static void reset(void *instance) {
    Fx *fx = instance;
    fx->initialized = false;
    fx->remaining = 0;
    fx->low_l = fx->low_r = fx->power = 0.f;
    fx->gain = fx->level = 1.f;
    for (unsigned j = 0; j < 8; j++)
        fx->lines[j].cursor = fx->lines[j].used = 0;
}

static void *create(const Descriptor *descriptor, unsigned long rate) {
    (void)descriptor;
    if (rate < 8000 || rate > 384000) return NULL;
    const double seconds[] = {.0003, .0003, .0061, .0083, .0297, .0371, .0411, .0437};
    unsigned lengths[8], total = 0;
    for (unsigned j = 0; j < 8; j++) {
        lengths[j] = (unsigned)(seconds[j] * rate + .5);
        total += lengths[j];
    }
    Fx *fx = calloc(1, sizeof(*fx) + total * sizeof(float));
    if (!fx) return NULL;
    float *next = fx->samples;
    for (unsigned j = 0; j < 8; j++) {
        fx->lines[j].buffer = next;
        fx->lines[j].length = lengths[j];
        next += lengths[j];
    }
    fx->fade = (unsigned)rate / 200; /* 5 ms for control changes */
    fx->lp = 1.f - expf(-4398.23f / rate); /* 700 Hz */
    fx->attack = 1.f - expf(-200.f / rate);
    fx->release = 1.f - expf(-10.f / rate);
    fx->average = 1.f - expf(-5.f / rate);
    fx->adjust = 1.f - expf(-2.f / rate);
    reset(fx);
    return fx;
}

static void connect_port(void *instance, unsigned long index, float *data) {
    if (index < COUNT) ((Fx *)instance)->ports[index] = data;
}

/* Four decorrelated delays with a normalized Hadamard feedback matrix.
 * Feedback gain 0.66 keeps the room tail decaying at every sample rate. */
static void room(Delay *lines, float wet, float *left, float *right) {
    float a = tap(lines), b = tap(lines+1), c = tap(lines+2), d = tap(lines+3);
    push(lines,   *left  + .33f * (a+b+c+d));
    push(lines+1, *right + .33f * (a-b+c-d));
    push(lines+2, *left  + .33f * (a+b-c-d));
    push(lines+3, *right + .33f * (a-b-c+d));
    *left  += wet * (.35f * (a+c) - *left);
    *right += wet * (.35f * (b+d) - *right);
}

static void run(void *instance, unsigned long count) {
    Fx *fx = instance;
    float **p = fx->ports;
    if (!p[IN_L] || !p[IN_R] || !p[OUT_L] || !p[OUT_R] || !count) return;
    float goal[COUNT] = {0};
    for (int j = ENABLED; j < COUNT; j++) {
        float value = p[j] ? *p[j] : defaults[j];
        goal[j] = isfinite(value) ? bound(value, hints[j].lo, hints[j].hi) : defaults[j];
    }
    /* Bypass is switched by the daemon during a volume dip. Invalidate all
     * delay histories immediately, without clearing buffers on the audio thread. */
    if (goal[ENABLED] < .5f) reset(fx);
    float *s = fx->settings;
    if (!fx->initialized) {
        memcpy(s, goal, sizeof goal);
        fx->initialized = goal[ENABLED] >= .5f;
    } else if (memcmp(goal, fx->previous, sizeof goal)) {
        fx->remaining = fx->fade;
    }
    memcpy(fx->previous, goal, sizeof goal);
    const float target = powf(10.f, goal[TARGET] / 20.f);
    const float threshold = powf(10.f, goal[THRESHOLD] / 20.f);
    const float slope = 1.f - 1.f / goal[RATIO];
    for (unsigned long i = 0; i < count; i++) {
        float l = p[IN_L][i], r = p[IN_R][i];
        bool fade_ending = fx->remaining == 1;
        if (fx->remaining) {
            for (int j = BALANCE; j < COUNT; j++)
                s[j] = fx->remaining == 1 ? goal[j] : s[j] + (goal[j] - s[j]) / fx->remaining;
            fx->remaining--;
        }
        if (!fx->initialized || (s[BALANCE] == 0 && s[WIDTH] == 1 && !s[MONO] && !s[CROSSFEED]
                && !s[SPATIAL] && !s[WET] && !s[LEVELER] && !s[COMPRESSOR])) {
            /* Preserve even signed zero and subnormals for a flat, finite signal. */
            p[OUT_L][i] = isfinite(l) ? l : 0.f;
            p[OUT_R][i] = isfinite(r) ? r : 0.f;
            if (fade_ending) {
                reset(fx);
                fx->initialized = true;
            }
            continue;
        }
        l = clean(l);
        r = clean(r);
        Delay *d = fx->lines;
        if (s[CROSSFEED]) {
            fx->low_l = clean(fx->low_l + fx->lp * (l - fx->low_l));
            fx->low_r = clean(fx->low_r + fx->lp * (r - fx->low_r));
            float mix = .125f * s[CROSSFEED];
            l += mix * (tap(d+1) - l);
            r += mix * (tap(d) - r);
            push(d, fx->low_l);
            push(d+1, fx->low_r);
        } else {
            d[0].used = d[1].used = 0;
            fx->low_l = fx->low_r = 0;
        }
        if (s[SPATIAL]) {
            /* Stereo early reflections only, no HRTF or surround decoding. */
            float a = tap(d+2), b = tap(d+3);
            push(d+2, l);
            push(d+3, r);
            l += s[SPATIAL] * (.16f * b - .08f * a);
            r += s[SPATIAL] * (.16f * a - .08f * b);
        } else {
            d[2].used = d[3].used = 0;
        }
        if (s[WET]) room(d+4, s[WET], &l, &r);
        else for (unsigned j = 4; j < 8; j++) d[j].used = 0;
        float mid = (l+r) * .5f;
        float side = (l-r) * .5f * s[WIDTH] * (1.f-s[MONO]);
        l = (mid+side) * (1.f - fmaxf(0.f, s[BALANCE]));
        r = (mid-side) * (1.f + fminf(0.f, s[BALANCE]));

        /* Linked RMS leveler, not an integrated LUFS meter. Cap upward gain
         * at +6 dB, gate quiet material and recover toward unity in silence. */
        if (s[LEVELER]) {
            fx->power = clean(fx->power + fx->average * (.5f*(l*l+r*r) - fx->power));
            float want = fx->power > 1e-6f ? bound(target / sqrtf(fx->power), .25f, 2.f) : 1.f;
            fx->level += (want < fx->level ? fx->release : fx->adjust) * (want - fx->level);
            float gain = 1.f + s[LEVELER] * (fx->level - 1.f);
            l *= gain;
            r *= gain;
        } else {
            fx->level = 1.f;
            fx->power = 0.f;
        }
        if (s[COMPRESSOR]) {
            float peak = fmaxf(fabsf(l), fabsf(r));
            float want = peak > threshold ? powf(threshold / peak, slope) : 1.f;
            fx->gain += (want < fx->gain ? fx->attack : fx->release) * (want - fx->gain);
            float gain = 1.f + s[COMPRESSOR] * (fx->gain - 1.f);
            l *= gain;
            r *= gain;
        } else fx->gain = 1.f;
        p[OUT_L][i] = clean(l);
        p[OUT_R][i] = clean(r);
    }
}

const Descriptor *ladspa_descriptor(unsigned long index) {
    static const Descriptor descriptor = {
        .id=0x4f4d41, .label="omadsp_fx_v1", .name="OmaDSP Stereo Effects",
        .maker="OmaDSP", .copyright="OmaDSP contributors", .count=COUNT,
        .kinds=kinds, .names=names, .hints=hints, .create=create,
        .connect=connect_port, .activate=reset, .run=run, .cleanup=free
    };
    return index ? NULL : &descriptor;
}
