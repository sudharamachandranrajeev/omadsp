part of 'preview_model.dart';

// Same normalized biquads, logarithmic grid and automatic headroom as
// crates/omadsp-core/src/dsp_math.rs. Pack coefficients for the W1 callback.
List<double> _frequencies(int n, num min, num max) {
  final start = math.log(min), span = math.log(max) - start;
  return List.generate(
    n,
    (i) => math.exp(start + span * i / (n - 1)),
    growable: false,
  );
}

List<double> _resample(_Json eq, int n, List<double> range) {
  final old = (eq['gains'] as List).cast<num>();
  final bounds = eq['range'] as List;
  final start = math.log(bounds.first);
  final step = (math.log(bounds.last) - start) / (old.length - 1);
  return _frequencies(n, range.first, range.last).map((f) {
    final i = ((math.log(f) - start) / step)
        .clamp(0.0, old.length - 1.0)
        .toDouble();
    final value = old[i.floor()] * (1 - i % 1) + old[i.ceil()] * (i % 1);
    return (value * 100).round() / 100.0;
  }).toList();
}

class _Filter {
  const _Filter(this.type, this.f, this.g, this.q, this.channel);
  final String type, channel;
  final double f, g, q;

  bool get active =>
      g != 0 || !const ['peak', 'lowshelf', 'highshelf'].contains(type);

  List<double> coefficients(int rate) {
    final a = math.pow(10, g / 40).toDouble();
    final w = 2 * math.pi * f / rate;
    final c = math.cos(w), alpha = math.sin(w) / (2 * q);
    final t = 2 * math.sqrt(a) * alpha, m = a - 1, p = a + 1;
    final v = switch (type) {
      'peak' => [
        1 + alpha * a,
        -2 * c,
        1 - alpha * a,
        1 + alpha / a,
        -2 * c,
        1 - alpha / a,
      ],
      'lowshelf' => [
        a * (p - m * c + t),
        2 * a * (m - p * c),
        a * (p - m * c - t),
        p + m * c + t,
        -2 * (m + p * c),
        p + m * c - t,
      ],
      'highshelf' => [
        a * (p + m * c + t),
        -2 * a * (m + p * c),
        a * (p + m * c - t),
        p - m * c + t,
        2 * (m - p * c),
        p - m * c - t,
      ],
      'lowpass' => [
        (1 - c) / 2,
        1 - c,
        (1 - c) / 2,
        1 + alpha,
        -2 * c,
        1 - alpha,
      ],
      'highpass' => [
        (1 + c) / 2,
        -(1 + c),
        (1 + c) / 2,
        1 + alpha,
        -2 * c,
        1 - alpha,
      ],
      'bandpass' => [alpha, 0.0, -alpha, 1 + alpha, -2 * c, 1 - alpha],
      'notch' => [1.0, -2 * c, 1.0, 1 + alpha, -2 * c, 1 - alpha],
      _ => _bad('Unknown filter.'),
    };
    final result = [
      for (final index in [0, 1, 2, 4, 5]) v[index] / v[3],
    ];
    if (result.any((x) => !x.isFinite) ||
        result[4].abs() >= 1 ||
        result[3].abs() >= 1 + result[4]) {
      _bad('Unstable filter at this preview rate.');
    }
    return result;
  }
}

Iterable<_Filter> _filters(_Json working) sync* {
  for (final key in ['bass', 'treble']) {
    final shelf = working['tone'][key];
    yield _Filter(
      key == 'bass' ? 'lowshelf' : 'highshelf',
      shelf['f'],
      shelf['db'],
      math.sqrt1_2,
      'both',
    );
  }
  final eq = working['eq'];
  if (eq['mode'] == 'graphic') {
    final n = eq['bands'] as int;
    final bounds = eq['range'];
    final ratio = math.pow(bounds[1] / bounds[0], 1 / (n - 1)).toDouble();
    final q = math.sqrt(ratio) / (ratio - 1);
    final freqs = _frequencies(n, bounds[0], bounds[1]);
    for (var i = 0; i < n; i++) {
      yield _Filter('peak', freqs[i], eq['gains'][i], q, 'both');
    }
  } else {
    for (final b in working['parametric']) {
      if (b['on']) yield _Filter(b['type'], b['f'], b['g'], b['q'], b['ch']);
    }
  }
}

double _square(double x) => x * x;

double _response(List<double> chain, double f, int rate) {
  if (chain.isEmpty) return 0;
  final phi = _square(math.sin(math.pi * f / rate));
  var power = 1.0;
  for (var i = 0; i < chain.length; i += 5) {
    final b0 = chain[i],
        b1 = chain[i + 1],
        b2 = chain[i + 2],
        a1 = chain[i + 3],
        a2 = chain[i + 4];
    final num =
        _square(b0 + b1 + b2) -
        4 * (b0 * b1 + 4 * b0 * b2 + b1 * b2) * phi +
        16 * b0 * b2 * phi * phi;
    final den =
        _square(1 + a1 + a2) -
        4 * (a1 + 4 * a2 + a1 * a2) * phi +
        16 * a2 * phi * phi;
    power *= math.max(0.0, num) / den;
  }
  if (!power.isFinite) _bad('This filter chain cannot be previewed.');
  return math.max(-300.0, 10 * math.log(power) / math.ln10);
}

class _Plan {
  static final _grid = _frequencies(2048, 20, 20000);
  static final _plot = List<double>.unmodifiable(_frequencies(256, 20, 20000));
  final left = <double>[], right = <double>[];
  late final double db, headroom, gain;
  late final _Json curve;

  _Plan(_Json working, int rate) {
    final filters = _filters(working).where((f) => f.active).toList();
    var split = false;
    for (final f in filters) {
      final c = f.coefficients(rate);
      split |= f.channel != 'both';
      if (f.channel != 'right') left.addAll(c);
      if (f.channel != 'left') right.addAll(c);
    }
    final pre = working['preamp'];
    var peak = 0.0;
    if (pre['auto'] && filters.isNotEmpty) {
      for (final side in [left, if (split) right]) {
        for (final f in _grid) {
          peak = math.max(peak, _response(side, f, rate));
        }
        for (final f in filters) {
          peak = math.max(peak, _response(side, f.f, rate));
        }
      }
    }
    headroom = -peak;
    db = pre['db'] + headroom;
    gain = math.pow(10, db / 20).toDouble();
    curve = {
      'rate': rate,
      'freqs': _plot,
      'left': [for (final f in _plot) _response(left, f, rate)],
      if (split) 'right': [for (final f in _plot) _response(right, f, rate)],
    };
  }
}
