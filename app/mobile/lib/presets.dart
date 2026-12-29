import 'dart:convert';

typedef Json = Map<String, dynamic>;
const bands = ['31', '62', '124', '249', '498', '996', '2k', '4k', '8k', '16k'];
const builtIns = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Warm V': [3, 2, 1, 0, -1, -1, 0, 1, 2, 3],
  'Vocal': [-2, -1, 0, 1, 3, 3, 2, 1, 0, -1],
  'Bright': [0, 0, 0, 0, 0, 1, 2, 3, 4, 4],
  'Bass Boost': [6, 5, 3.5, 1.5, 0, 0, 0, 0, 0, 0],
};

Never invalid() => throw const FormatException(
  'Use a schema-1 graphic preset with 10 bands from 31 Hz to 16 kHz, automatic headroom and no added effects.',
);
List<double> levels(dynamic input) {
  if (input is! List || input.length != 10) invalid();
  return [
    for (final v in input)
      if (v is num && v.isFinite && v.abs() <= 15) v.toDouble() else invalid(),
  ];
}

String checkedName(dynamic name) {
  if (name is! String ||
      name.trim().isEmpty ||
      name.runes.length > 64 ||
      RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(name)) {
    throw const FormatException(
      'Choose a name with 1 to 64 printable characters.',
    );
  }
  return name.trim();
}

Json preset(String name, List<double> gains) => {
  'schema': 1,
  'name': checkedName(name),
  'eq': {
    'mode': 'graphic',
    'bands': 10,
    'range': [31, 16000],
    'gains': levels(gains),
  },
  'preamp': {'auto': true, 'db': 0},
};

const defaults = <String, dynamic>{
  'preamp': {'auto': true, 'db': 0},
  'tone': {
    'bass': {'db': 0, 'f': 100},
    'treble': {'db': 0, 'f': 10000},
  },
  'parametric': [],
  'limiter': {'ceiling_dbtp': -1, 'release_ms': 5},
  'stereo': {'balance': 0, 'width': 1, 'mono': false},
  'leveler': {'on': false, 'target_lufs': -18},
  'crossfeed': {'mode': 'off'},
  'reverb': {'wet': 0, 'ir': null},
  'compressor': {'on': false, 'threshold_db': -18, 'ratio': 3},
  'spatial': {'mode': 'off', 'hrtf': null},
};
void neutral(dynamic value, dynamic expected) {
  if (expected is Map) {
    if (value is! Json) invalid();
    for (final e in value.entries) {
      if (!expected.containsKey(e.key)) invalid();
      if (e.key == 'f' && e.value is num && e.value.isFinite) continue;
      neutral(e.value, expected[e.key]);
    }
  } else if (expected is List) {
    if (value is! List || value.isNotEmpty) invalid();
  } else if (value != expected) {
    invalid();
  }
}

(String, List<double>) parsePreset(String raw) {
  if (raw.length > 32768) invalid();
  final data = jsonDecode(raw);
  if (data is! Json || data['schema'] is! int || data['schema'] != 1) invalid();
  for (final key in data.keys) {
    if (['schema', 'name', 'eq', 'locked', '//'].contains(key)) continue;
    if (!defaults.containsKey(key)) invalid();
    neutral(data[key], defaults[key]);
  }
  final eq = data['eq'];
  if (eq is! Json ||
      eq.keys.any((k) => !['mode', 'bands', 'range', 'gains'].contains(k)) ||
      (eq['mode'] ?? 'graphic') != 'graphic' ||
      (eq['bands'] ?? 10) != 10)
    invalid();
  final range = eq['range'] ?? [31, 16000];
  if (range is! List ||
      range.length != 2 ||
      range.first != 31 ||
      range.last != 16000)
    invalid();
  return (checkedName(data['name']), levels(eq['gains']));
}

class Library {
  String? selected;
  final Map<String, List<double>> profiles = {};
  Library([String? raw]) {
    if (raw == null) return;
    final data = jsonDecode(raw);
    if (data is! Json ||
        data.keys.any(
          (k) => !['version', 'profiles', 'selected'].contains(k),
        ) ||
        data['version'] != 1 ||
        data['profiles'] is! List)
      invalid();
    for (final p in data['profiles']) {
      final (name, gains) = parsePreset(jsonEncode(p));
      add(name, gains);
    }
    if (data['selected'] != null) {
      selected = checkedName(data['selected']);
      if (!profiles.containsKey(selected) && !builtIns.containsKey(selected))
        invalid();
    }
  }
  void add(String name, List<double> gains) {
    final key = checkedName(name);
    if (profiles.length >= 64)
      throw const FormatException('The library holds 64 profiles.');
    if ([
      ...builtIns.keys,
      ...profiles.keys,
    ].any((v) => v.toLowerCase() == key.toLowerCase()))
      throw const FormatException('That name is taken. Choose another.');
    profiles[key] = levels(gains);
  }

  String serialize() => jsonEncode({
    'version': 1,
    'selected': selected,
    'profiles': [for (final e in profiles.entries) preset(e.key, e.value)],
  });
}
