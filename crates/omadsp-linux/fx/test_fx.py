"""Offline LADSPA host. Usage: python3 test_fx.py /absolute/path/libomadsp_fx.so"""
import ctypes as c
import math
import sys
import unittest

Handle, Index, Sample = c.c_void_p, c.c_ulong, c.c_float
Pointer = c.POINTER(Sample)


class Descriptor(c.Structure):
    _fields_ = [
        ("id", Index), ("label", c.c_char_p), ("properties", c.c_int),
        ("name", c.c_char_p), ("maker", c.c_char_p), ("copyright", c.c_char_p),
        ("count", Index), ("kinds", c.POINTER(c.c_int)),
        ("names", c.POINTER(c.c_char_p)), ("hints", Handle), ("data", Handle),
        ("create", c.CFUNCTYPE(Handle, Handle, Index)),
        ("connect", c.CFUNCTYPE(None, Handle, Index, Pointer)),
        ("activate", c.CFUNCTYPE(None, Handle)),
        ("run", c.CFUNCTYPE(None, Handle, Index)),
        ("add", Handle), ("set_gain", Handle), ("deactivate", Handle),
        ("cleanup", c.CFUNCTYPE(None, Handle)),
    ]


module = c.CDLL(sys.argv.pop(1))
module.ladspa_descriptor.argtypes = [Index]
module.ladspa_descriptor.restype = c.POINTER(Descriptor)
descriptor = module.ladspa_descriptor(0).contents
defaults = dict(enabled=1, balance=0, width=1, mono=0, crossfeed=0, spatial=0,
                wet=0, leveler=0, target=-18, compressor=0, threshold=-18, ratio=3)


class Effects(unittest.TestCase):
    def start(self, rate=48000, **settings):
        self.fx = descriptor.create(c.byref(descriptor), rate)
        self.assertTrue(self.fx)
        self.addCleanup(descriptor.cleanup, self.fx)
        self.knobs = {k: Sample(settings.get(k, v)) for k, v in defaults.items()}
        for i, knob in enumerate(self.knobs.values(), 4):
            descriptor.connect(self.fx, i, c.byref(knob))
        descriptor.activate(self.fx)

    def process(self, left, right, inplace=False):
        n = len(left)
        self.assertEqual(n, len(right))
        channel = Sample * n
        inputs = [channel(*left), channel(*right)]
        outputs = inputs if inplace else [channel(), channel()]
        for i, buf in enumerate(inputs + outputs):
            descriptor.connect(self.fx, i, buf)
        descriptor.run(self.fx, n)
        return outputs

    def test_descriptor_and_invalid_sample_rates(self):
        self.assertFalse(module.ladspa_descriptor(1))
        self.assertEqual(descriptor.label, b"omadsp_fx_v1")
        names = ["in_l", "in_r", "out_l", "out_r", *defaults]
        self.assertEqual(descriptor.count, len(names))
        self.assertEqual([k.decode() for k in descriptor.names[:len(names)]], names)
        self.assertEqual(descriptor.kinds[:len(names)], [9, 9, 10, 10] + [5] * len(defaults))
        for rate in (0, 7999, 384001):
            self.assertFalse(descriptor.create(c.byref(descriptor), rate))

    def test_flat_and_bypass_are_bit_exact_in_place(self):
        source = [1., -.25, -0., 0., 1e-40, .0123456]
        for settings in ({}, dict(enabled=0, mono=1, wet=.7, compressor=1, leveler=1)):
            self.start(**settings)
            self.process([], [])
            for output, original in zip(self.process(source, source[::-1], True), (source, source[::-1])):
                self.assertEqual(bytes(output), bytes((Sample * len(source))(*original)))

    def test_matrix_and_smoothing_across_blocks(self):
        self.start(width=2)
        l, r = self.process([.75], [.25])
        self.assertEqual((l[0], r[0]), (1., 0.))
        self.start(mono=1)
        l, r = self.process([.75], [.25])
        self.assertEqual((l[0], r[0]), (.5, .5))
        self.start()
        self.process([1], [1])
        self.knobs["balance"].value = 5
        a, _ = self.process([1]*80, [1]*80)
        b, r = self.process([1]*160, [1]*160)
        ramp = list(a) + list(b)
        self.assertTrue(.99 < ramp[0] < 1)
        self.assertTrue(all(x > y for x, y in zip(ramp, ramp[1:])))
        self.assertEqual((ramp[-1], r[-1]), (0., 1.))

    def test_crossfeed_spatial_and_room_impulse(self):
        for rate in (44100, 48000, 96000):
            n = rate // 4
            impulse, silence = [1] + [0]*(n-1), [0]*n
            self.start(rate, crossfeed=1)
            _, low = self.process(impulse, silence)
            self.start(rate, crossfeed=2)
            _, high = self.process(impulse, silence)
            self.assertGreater(max(low), 0)
            self.assertAlmostEqual(max(high), 2 * max(low))
            self.assertEqual(next(i for i, v in enumerate(low) if v), int(rate*.0003 + .5))
            self.start(rate, spatial=1)
            _, reflection = self.process(impulse, silence)
            self.assertAlmostEqual(reflection[int(rate*.0061 + .5)], .16)
            self.start(rate, wet=1)
            l, r = self.process(impulse, silence)
            self.assertEqual(l[0], 0)
            self.assertGreater(max(l), .3)
            self.assertGreater(max(r), 0)
            tail, _ = self.process(silence, silence)
            self.assertLess(max(map(abs, tail)), .1)
            self.knobs["enabled"].value = 0
            self.process([0], [0])
            self.knobs["enabled"].value = 1
            self.assertTrue(all(not any(ch) for ch in self.process(silence, silence)))

    def test_linked_dynamics_and_gate(self):
        self.start(compressor=1, threshold=-20, ratio=2)
        l, r = self.process([1]*4800, [.5]*4800)
        self.assertAlmostEqual(l[-1], 10**(-10/20), places=4)
        self.assertAlmostEqual(r[-1], l[-1]/2, places=5)
        self.start(leveler=1, target=-20)
        l, _ = self.process([.2]*96000, [.2]*96000)
        self.assertAlmostEqual(l[-1], .1, places=3)
        self.start(leveler=1, target=-6)
        l, _ = self.process([.0001]*48000, [.0001]*48000)
        self.assertAlmostEqual(l[-1], .0001)
        l, _ = self.process([.01]*48000, [.01]*48000)
        self.assertTrue(.01 < l[-1] <= .02)

    def test_nonfinite_inputs_never_poison_feedback(self):
        self.start(width=math.nan, balance=-math.inf, wet=.7, leveler=1, compressor=1,
                   crossfeed=1, spatial=1, ratio=0)
        source = [math.nan, math.inf, -math.inf, 1e35, -1e35] + [0]*6000
        for ch in self.process(source, source[::-1]):
            self.assertTrue(all(math.isfinite(v) and abs(v) <= 64 for v in ch))


if __name__ == "__main__":
    unittest.main()
