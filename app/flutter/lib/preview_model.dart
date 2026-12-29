// Offline W2 control model. No I/O, device enumeration or audio playback.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

part 'preview_filters.dart';

typedef _Json = Map<String, dynamic>;

Never _bad(String message) => throw FormatException(message);

_Json _object(dynamic value, [Iterable<String>? allowed]) {
  if (value is! _Json) _bad('Expected an object.');
  if (allowed != null && value.keys.any((k) => !allowed.contains(k))) {
    _bad('This preset contains unsupported fields.');
  }
  return value;
}

_Json _copy(_Json value) => jsonDecode(jsonEncode(value)) as _Json;

double _number(dynamic v, num lo, num hi) {
  if (v is! num || !v.isFinite || v < lo || v > hi) {
    _bad('Expected a number between $lo and $hi.');
  }
  return v.toDouble();
}

int _index(dynamic v, int length) {
  if (v is! int || v < 0 || v >= length) _bad('Invalid band index.');
  return v;
}

int _count(dynamic v) {
  if (v is! int || v < 5 || v > 32) _bad('Choose 5 to 32 bands.');
  return v;
}

bool _bool(dynamic v) => v is bool ? v : _bad('Expected an on/off value.');

String _name(dynamic v) {
  if (v is! String ||
      v.trim().isEmpty ||
      v.trim().runes.length > 64 ||
      RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(v)) {
    _bad('Use 1 to 64 printable characters for a preset name.');
  }
  return v.trim();
}

String _one(dynamic v, List<String> options) =>
    v is String && options.contains(v) ? v : _bad('Unsupported selection.');

List<double> _range(dynamic v) {
  if (v is! List || v.length != 2) _bad('Expected a frequency range.');
  final lo = _number(v[0], 20, 20000), hi = _number(v[1], 20, 20000);
  if (hi / lo < 2) _bad('Use a range spanning at least an octave.');
  return [lo, hi];
}

const _bandFields = ['type', 'ch', 'f', 'g', 'q', 'on', 'color'];
_Json _band(dynamic value) {
  final b = <String, dynamic>{
    'type': 'peak',
    'ch': 'both',
    'f': 1000,
    'g': 0,
    'q': 1,
    'on': true,
    ..._object(value, _bandFields),
  };
  if (b['color'] != null && (b['color'] is! String || b['color'].length > 64)) {
    _bad('Invalid band color.');
  }
  return {
    'type': _one(b['type'], const [
      'peak',
      'lowshelf',
      'highshelf',
      'lowpass',
      'highpass',
      'bandpass',
      'notch',
    ]),
    'ch': switch (b['ch']) {
      'l' => 'left',
      'r' => 'right',
      _ => _one(b['ch'], const ['both', 'left', 'right']),
    },
    'f': _number(b['f'], 20, 20000),
    'g': _number(b['g'], -15, 15),
    'q': _number(b['q'], .1, 30),
    'on': _bool(b['on']),
    if (b['color'] != null) 'color': b['color'],
  };
}

// Accept neutral fields from exported Linux presets. Never silently enable
// or discard a custom effect that W2 cannot render.
const _neutral = <String, _Json>{
  'limiter': {'ceiling_dbtp': -1, 'release_ms': 5},
  'stereo': {'balance': 0, 'width': 1, 'mono': false},
  'leveler': {'on': false, 'target_lufs': -18},
  'crossfeed': {'mode': 'off'},
  'reverb': {'wet': 0, 'ir': null},
  'compressor': {'on': false, 'threshold_db': -18, 'ratio': 3},
  'spatial': {'mode': 'off', 'hrtf': null},
};

_Json _preset(dynamic value) {
  final raw = _object(value, [
    '//',
    'schema',
    'name',
    'locked',
    'eq',
    'tone',
    'preamp',
    'parametric',
    ..._neutral.keys,
  ]);
  if (raw['schema'] != 1 || raw['schema'] is! int)
    _bad('Expected an OmaDSP schema-1 preset.');
  if (raw.containsKey('locked')) _bool(raw['locked']);
  for (final entry in _neutral.entries) {
    if (!raw.containsKey(entry.key)) continue;
    final fields = _object(raw[entry.key], entry.value.keys);
    if (fields.entries.any((e) => entry.value[e.key] != e.value)) {
      _bad(
        'The Windows preview supports EQ, tone and preamp only. Restore default effects first.',
      );
    }
  }
  final eq = <String, dynamic>{
    'mode': 'graphic',
    'bands': 10,
    'range': [31, 16000],
    ..._object(raw['eq'], const ['mode', 'bands', 'range', 'gains']),
  };
  final count = _count(eq['bands']);
  final gains = eq.containsKey('gains') ? eq['gains'] : List.filled(count, 0);
  if (gains is! List || gains.length != count)
    _bad('Expected one gain per band.');
  final bands = raw.containsKey('parametric') ? raw['parametric'] : [];
  if (bands is! List || bands.length > 32)
    _bad('Use up to 32 parametric bands.');
  final tone = raw.containsKey('tone')
      ? _object(raw['tone'], const ['bass', 'treble'])
      : <String, dynamic>{};
  _Json shelf(String key, double hz, int min, int max) {
    final item = <String, dynamic>{
      'db': 0,
      'f': hz,
      if (tone.containsKey(key)) ..._object(tone[key], const ['db', 'f']),
    };
    return {
      'db': _number(item['db'], -12, 12),
      'f': _number(item['f'], min, max),
    };
  }

  final pre = <String, dynamic>{
    'db': 0,
    'auto': true,
    if (raw.containsKey('preamp'))
      ..._object(raw['preamp'], const ['db', 'auto']),
  };
  return {
    'schema': 1,
    'name': _name(raw['name']),
    'locked': false,
    'eq': {
      'mode': _one(eq['mode'], const ['graphic', 'parametric']),
      'bands': count,
      'range': _range(eq['range']),
      'gains': [for (final g in gains) _number(g, -15, 15)],
    },
    'parametric': [for (final b in bands) _band(b)],
    'preamp': {'auto': _bool(pre['auto']), 'db': _number(pre['db'], -24, 12)},
    'tone': {
      'bass': shelf('bass', 105, 20, 500),
      'treble': shelf('treble', 8000, 1000, 20000),
    },
    ..._neutral,
  };
}

_Json _import(dynamic text) {
  if (text is! String ||
      text.length > 65536 ||
      utf8.encode(text).length > 65536) {
    _bad('Import up to 64 KiB of JSON or AutoEq ParametricEQ text.');
  }
  final s = text.trim();
  if (s.startsWith('{')) return _preset(jsonDecode(s));
  final bands = <_Json>[];
  final seen = <int>{};
  final gain = RegExp(r'^Preamp:\s+(\S+)\s+dB$');
  final filter = RegExp(
    r'^Filter\s+(\d+):\s+(ON|OFF)\s+(PK|LSC?|HSC?)\s+Fc\s+(\S+)\s+Hz\s+Gain\s+(\S+)\s+dB\s+Q\s+(\S+)$',
  );
  double? pre;
  for (final line in const LineSplitter().convert(s)) {
    final row = line.split('#').first.trim();
    if (row.isEmpty) continue;
    final g = gain.firstMatch(row);
    if (g != null && pre == null) {
      pre = _number(double.tryParse(g[1]!), -24, 12);
      continue;
    }
    final f = filter.firstMatch(row);
    final n = f == null ? null : int.tryParse(f[1]!);
    if (f == null || n == null || n < 1 || !seen.add(n) || bands.length >= 32)
      _bad('Invalid or unsupported AutoEq filter.');
    bands.add({
      'type': switch (f[3]) {
        'PK' => 'peak',
        'LS' || 'LSC' => 'lowshelf',
        _ => 'highshelf',
      },
      'on': f[2] == 'ON',
      'f': double.tryParse(f[4]!),
      'g': double.tryParse(f[5]!),
      'q': double.tryParse(f[6]!),
    });
  }
  if (bands.isEmpty) _bad('Expected a schema-1 preset or AutoEq filters.');
  return _preset(<String, dynamic>{
    'schema': 1,
    'name': 'AutoEq',
    'eq': <String, dynamic>{'mode': 'parametric'},
    if (pre != null) 'preamp': <String, dynamic>{'db': pre, 'auto': false},
    'parametric': bands,
  });
}

/// Pure, transactional control state for the Windows isolated DSP.
class PreviewModel {
  static const devices = <String, _Json>{
    'speakers': {
      'node': 'preview.speakers',
      'key': 'speakers',
      'description': 'Simulated speakers',
      'rate': 48000,
    },
    'usb': {
      'node': 'preview.usb',
      'key': 'usb',
      'description': 'Simulated USB DAC',
      'rate': 96000,
    },
    'headphones': {
      'node': 'preview.headphones',
      'key': 'headphones',
      'description': 'Simulated headphones',
      'rate': 44100,
    },
  };
  static const _builtin = <String, List<num>>{
    'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    'Bass Boost': [6, 5, 3.5, 1.5, 0, 0, 0, 0, 0, 0],
    'Warm V': [3, 2, 1, 0, -1, -1, 0, 1, 2, 3],
    'Vocal': [-2, -1, 0, 1, 3, 3, 2, 1, 0, -1],
    'Bright': [0, 0, 0, 0, 0, 1, 2, 3, 4, 4],
  };
  final _library = <String, _Json>{
    for (final e in _builtin.entries)
      e.key: _preset(<String, dynamic>{
        'schema': 1,
        'name': e.key,
        'eq': <String, dynamic>{'gains': e.value},
      }),
  };
  final _profiles = <String, String>{};
  late _Json state, curve;
  late List<double> left, right;
  late double gain;

  PreviewModel([_Json? saved]) {
    var key = 'speakers', enabled = true, ab = false;
    var working = _library['Flat']!;
    if (saved != null) {
      _object(saved, const [
        'version',
        'device',
        'enabled',
        'ab',
        'presets',
        'profiles',
        'working',
      ]);
      if (saved['version'] != 1 || saved['version'] is! int)
        _bad('Unsupported preview state version.');
      key = _one(saved['device'], devices.keys.toList());
      enabled = _bool(saved['enabled']);
      ab = _bool(saved['ab']);
      final items = saved['presets'];
      if (items is! List || items.length > 128)
        _bad('Invalid preview library.');
      for (final item in items) {
        final p = _preset(item);
        final name = p['name'] as String;
        if (_find(name) != null) _bad('Duplicate saved preset.');
        _library[name] = p;
      }
      for (final e in _object(saved['profiles'], devices.keys).entries) {
        _profiles[e.key] = _lookup(e.value);
      }
      working = _preset(saved['working']);
      if (!_library.containsKey(working['name']))
        _bad('Missing current preset.');
    }
    _publish(working, key, enabled, ab);
  }

  String? _find(String name) {
    for (final n in _library.keys) {
      if (n.toLowerCase() == name.toLowerCase()) return n;
    }
    return null;
  }

  String _lookup(dynamic name) =>
      _find(_name(name)) ?? _bad('Preset not found.');

  _Json save() => _copy({
    'version': 1,
    'device': state['device']['key'],
    'enabled': state['enabled'],
    'ab': state['ab'],
    'presets': [
      for (final e in _library.entries)
        if (!_builtin.containsKey(e.key)) e.value,
    ],
    'profiles': _profiles,
    'working': state['working'],
  });

  // Windows EFX v1. Compile all rates from the same working preset, without
  // switching simulated outputs (which could recall unrelated profiles).
  Uint8List endpointPacket() {
    const rates = [44100, 48000, 96000];
    const channelBytes = 34 * 5 * 8, stride = 24 + channelBytes * 2;
    final data = ByteData(8 + rates.length * stride)
      ..setUint32(0, 0x31414d4f, Endian.little)
      ..setUint32(4, 1, Endian.little);
    for (final (i, rate) in rates.indexed) {
      final plan = _Plan(state['working'], rate);
      final base = 8 + i * stride;
      data
        ..setUint32(base, rate, Endian.little)
        ..setFloat64(base + 8, plan.gain, Endian.little);
      for (final (side, chain) in [plan.left, plan.right].indexed) {
        if (chain.length > 170 || chain.length % 5 != 0) {
          throw const FormatException('Invalid filter count.');
        }
        data.setUint32(base + 16 + 4 * side, chain.length ~/ 5, Endian.little);
        final offset = base + 24 + side * channelBytes;
        for (final (index, value) in chain.indexed) {
          data.setFloat64(offset + 8 * index, value, Endian.little);
        }
      }
    }
    return data.buffer.asUint8List();
  }

  void _publish(_Json working, String key, bool enabled, bool ab) {
    final device = devices[key]!;
    final plan = _Plan(working, device['rate']);
    final name = working['name'];
    final dirty = jsonEncode(working) != jsonEncode(_library[name]);
    state = {
      'device': device,
      'route': 'preview',
      'engine': 'running',
      'enabled': enabled,
      'ab': ab,
      'effects_available': false,
      'profile': _profiles[key],
      'overload': false,
      'preset': name,
      'working': _copy(working),
      'dirty': dirty,
      'presets': [
        for (final n in _library.keys)
          {
            'name': n,
            'builtin': _builtin.containsKey(n),
            'locked': _builtin.containsKey(n),
          },
      ],
      'preamp_db': plan.db,
      'headroom_db': plan.headroom,
    };
    left = plan.left;
    right = plan.right;
    gain = plan.gain;
    curve = plan.curve;
  }

  void select(String key) {
    if (!devices.containsKey(key)) _bad('Choose a simulated output.');
    if (state['device']['key'] == key) return;
    final profile = _profiles[key];
    final next = profile == null || state['dirty'] == true
        ? state['working']
        : _library[profile]!;
    _publish(next, key, state['enabled'], state['ab']);
  }

  void edit(String type, _Json payload) {
    final key = state['device']['key'] as String;
    bool enabled = state['enabled'], ab = state['ab'];
    var working = state['working'] as _Json;
    switch (type) {
      case 'dsp.toggle':
        enabled = !enabled;
      case 'dsp.setEnabled':
        enabled = _bool(payload['enabled']);
      case 'dsp.abHold':
        ab = _bool(payload['hold']);
      case 'profile.assign':
      case 'profile.clear':
        if (payload['key'] != key) _bad('The selected output changed.');
        if (type == 'profile.assign') {
          final n = _lookup(payload['preset']);
          if (state['dirty'] == true)
            _bad('Save your edits before assigning a profile.');
          _profiles[key] = n;
          working = _library[n]!;
        } else {
          _profiles.remove(key);
        }
      case 'preset.apply':
        working = _library[_lookup(payload['name'])]!;
      case 'preset.step':
        if (state['dirty'] == true)
          _bad('Save edits before switching presets.');
        final names = _library.keys.toList();
        final delta = payload['delta'];
        if (delta is! int) _bad('Invalid preset step.');
        working =
            _library[names[(names.indexOf(state['preset']) + delta) %
                names.length]]!;
      case 'preset.save':
      case 'preset.import':
        final importing = type == 'preset.import';
        final name = _name(payload['name']);
        final existing = _find(name);
        if (existing != null &&
            (importing ||
                _builtin.containsKey(existing) ||
                existing != state['preset'])) {
          _bad('That preset name is already in use.');
        }
        if (existing == null && _library.length >= _builtin.length + 128)
          _bad('The preview library is full.');
        final p = importing ? _import(payload['text']) : _preset(working);
        p['name'] = existing ?? name;
        _library[p['name']] = p;
        if (!importing || state['dirty'] == false) working = p;
      default:
        working = _change(_copy(working), type, payload);
    }
    _publish(working, key, enabled, ab);
  }

  _Json _change(_Json w, String type, _Json payload) {
    final eq = w['eq'] as _Json;
    final bands = w['parametric'] as List;
    final graphic = eq['mode'] == 'graphic';
    switch (type) {
      case 'eq.setMode':
        eq['mode'] = payload['mode'];
      case 'eq.setLayout':
        final count = _count(payload['bands'] ?? eq['bands']);
        final range = _range(payload['range'] ?? eq['range']);
        eq['gains'] = _resample(eq, count, range);
        eq['bands'] = count;
        eq['range'] = range;
      case 'eq.reset':
        if (graphic) {
          eq['gains'] = List.filled(eq['bands'], 0.0);
        } else {
          bands.clear();
        }
      case 'band.add':
        if (graphic || bands.length >= 32)
          _bad('Add up to 32 bands in parametric mode.');
        bands.add(_band(payload['band']));
      case 'band.remove':
        if (graphic) _bad('Select parametric mode.');
        bands.removeAt(_index(payload['index'], bands.length));
      case 'band.set':
        if (graphic) {
          _object(payload, const ['index', 'g']);
          eq['gains'][_index(payload['index'], eq['bands'])] = payload['g'];
        } else {
          _object(payload, const ['index', ..._bandFields]);
          final i = _index(payload['index'], bands.length);
          bands[i].addAll({...payload}..remove('index'));
        }
      case 'preamp.set':
        _object(payload, const ['db', 'auto', 'delta']);
        final pre = w['preamp'] as _Json;
        if (payload.containsKey('delta')) {
          if (payload.containsKey('db'))
            _bad('Supply a gain or a change, not both.');
          pre['db'] = (pre['db'] + _number(payload['delta'], -36, 36)).clamp(
            -24.0,
            12.0,
          );
        }
        for (final k in ['auto', 'db']) {
          if (payload.containsKey(k)) pre[k] = payload[k];
        }
      case 'tone.set':
        for (final e in _object(payload, const ['bass', 'treble']).entries) {
          (w['tone'][e.key] as _Json).addAll(
            _object(e.value, const ['db', 'f']),
          );
        }
      default:
        _bad('This control is unavailable in the isolated Windows preview.');
    }
    return _preset(w);
  }
}
