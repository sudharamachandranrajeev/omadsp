import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'presets.dart';

const lime = Color(0xffbcf76a),
    ink = Color(0xff0d1013),
    panel = Color(0xff191e23),
    muted = Color(0xffabb6c1);
const channel = MethodChannel('omadsp/session');
void main() => runApp(const Mobile());

class Mobile extends StatelessWidget {
  const Mobile({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'OmaDSP',
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: ink,
      colorScheme: ColorScheme.fromSeed(
        seedColor: lime,
        brightness: Brightness.dark,
      ).copyWith(primary: lime, onPrimary: ink, surface: panel),
    ),
    home: const Mixer(),
  );
}

class Mixer extends StatefulWidget {
  const Mixer({super.key});
  @override
  State<Mixer> createState() => _MixerState();
}

class _MixerState extends State<Mixer> with WidgetsBindingObserver {
  Library library = Library();
  bool selectionPending = false;
  List<double> gains = builtIns['Flat']!;
  bool running = false,
      starting = false,
      enabled = true,
      busy = false,
      ready = false,
      polling = false,
      visible = true,
      locked = false,
      drag = false;
  int sessions = 0, active = 0, revision = 0;
  String? error, notice;
  Timer? timer;
  String get label {
    final all = {...builtIns, ...library.profiles};
    final key = library.selected;
    if (key != null &&
        all.containsKey(key) &&
        List.generate(10, (i) => gains[i] == all[key]![i]).every((v) => v))
      return key;
    for (final e in all.entries) {
      if (List.generate(10, (i) => gains[i] == e.value[i]).every((b) => b))
        return e.key;
    }
    return 'Custom';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    reload();
    timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (visible && ready && !busy && !drag) refresh();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    visible = state == AppLifecycleState.resumed;
    if (visible && ready && !busy && !drag) refresh();
  }

  Future<void> reload() async {
    try {
      library = Library(await channel.invokeMethod<String>('load'));
      locked = false;
    } catch (_) {
      locked = true;
    }
    if (mounted) await refresh();
  }

  void sync(Map data) {
    final next = levels(data['gains']);
    setState(() {
      gains = next;
      running = data['running'];
      starting = data['starting'] == true;
      enabled = data['enabled'];
      active = data['active'];
      sessions = data['sessions'];
      error = data['error'];
      ready = true;
    });
  }

  Future<void> refresh() async {
    if (polling) return;
    polling = true;
    final id = revision;
    try {
      final data = await channel.invokeMapMethod('status');
      if (mounted && revision == id && !drag) sync(data!);
    } catch (_) {
      if (mounted && revision == id)
        setState(() {
          ready = false;
          running = false;
          active = 0;
        });
    } finally {
      polling = false;
    }
  }

  Future<void> send(
    String method, {
    List<double>? values,
    bool? power,
    String? profile,
  }) async {
    if (busy || !ready) return;
    revision++;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      final data = await channel.invokeMapMethod(
        method,
        method == 'apply'
            ? {'enabled': power ?? enabled, 'gains': values ?? gains}
            : null,
      );
      if (mounted) sync(data!);
      if (mounted &&
          profile != null &&
          !locked &&
          (profile != library.selected || selectionPending)) {
        setState(() => library.selected = profile);
        try {
          await channel.invokeMethod('save', {'json': library.serialize()});
          selectionPending = false;
        } catch (_) {
          selectionPending = true;
          if (mounted)
            setState(
              () =>
                  notice = 'EQ applied. Profile selection could not be saved.',
            );
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          notice = 'Change failed. Check the session and try again.';
          ready = false;
        });
        await refresh();
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save({bool importing = false}) async {
    String input = '';
    String? issue;
    final result = await showDialog<(String, List<double>)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: Text(importing ? 'Import preset' : 'Save profile'),
          content: TextField(
            onChanged: (value) => input = value,
            autofocus: true,
            maxLines: importing ? 6 : 1,
            maxLength: importing ? 32768 : 64,
            decoration: InputDecoration(
              labelText: importing ? 'Paste schema-1 JSON' : 'Profile name',
              errorText: issue,
              errorMaxLines: 7,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final value = importing
                      ? parsePreset(input)
                      : (checkedName(input), levels(gains));
                  Library(library.serialize()).add(value.$1, value.$2);
                  Navigator.pop(ctx, value);
                } on FormatException catch (e) {
                  update(
                    () => issue = importing
                        ? 'Check the JSON, use a unique name and a ten-band graphic preset with default effects.'
                        : e.message,
                  );
                }
              },
              child: Text(importing ? 'Import' : 'Save'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    final next = Library(library.serialize())..add(result.$1, result.$2);
    if (!importing) next.selected = result.$1;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      await channel.invokeMethod('save', {'json': next.serialize()});
      if (mounted)
        setState(() {
          library = next;
          selectionPending = false;
          notice = importing
              ? 'Imported. Select the profile to apply it.'
              : 'Profile saved.';
        });
    } catch (_) {
      if (mounted)
        setState(() => notice = 'Profile could not be saved. Try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> copy() async {
    try {
      await Clipboard.setData(
        ClipboardData(text: jsonEncode(preset(label, gains))),
      );
      if (mounted) setState(() => notice = 'Preset JSON copied.');
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not copy preset.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ok = ready && !busy;
    final title = !ready
        ? 'Session unavailable'
        : starting
        ? 'Starting…'
        : !running
        ? 'Stopped'
        : !enabled
        ? 'Bypassed'
        : active > 0
        ? 'EQ active'
        : sessions > 0
        ? 'No compatible EQ'
        : 'Waiting for player';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 36),
              children: [
                Row(
                  children: [
                    const Icon(Icons.graphic_eq_rounded, color: lime, size: 31),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'OmaDSP',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 23,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'How it works',
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          scrollable: true,
                          title: const Text('Player sessions'),
                          content: const Text(
                            'Start listening before opening your player. Restart playback if needed. Only players that share an audio session can connect. No microphone access.\n\nListening continues in the background until stopped or interrupted by Android. Add the OmaDSP tile from Quick Settings to start or stop.\n\nChoose profiles manually. Android maps the curve to available bands and subtracts the largest boost for headroom. Import supports ten-band graphic JSON with default effects.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Done'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  padding: const EdgeInsets.all(17),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.circle,
                            color: active > 0 && enabled && running
                                ? lime
                                : muted,
                            size: 10,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 18,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        !ready
                            ? 'Check the Android connection.'
                            : starting
                            ? 'Connecting to Android…'
                            : running
                            ? '$active of $sessions sessions processing'
                            : 'Start before opening a compatible player.',
                        style: const TextStyle(color: muted),
                      ),
                      if (error != null && ready)
                        Text(
                          error!,
                          style: const TextStyle(color: Colors.amber),
                        ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton(
                            onPressed: !ready
                                ? reload
                                : busy
                                ? null
                                : () => send(
                                    running || starting ? 'stop' : 'start',
                                  ),
                            child: Text(
                              !ready
                                  ? 'Retry'
                                  : running || starting
                                  ? 'Stop listening'
                                  : 'Start listening',
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('EQ'),
                              const SizedBox(width: 8),
                              Switch(
                                value: enabled,
                                onChanged: ok
                                    ? (v) => send('apply', power: v)
                                    : null,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (locked)
                  const Text(
                    'Profiles unavailable. Stored data is protected.',
                    style: TextStyle(color: Colors.amber),
                  ),
                if (notice != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(notice!),
                  ),
                const SizedBox(height: 22),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Profiles',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 18,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: ok && !locked
                              ? () => save(importing: true)
                              : null,
                          child: const Text('Import'),
                        ),
                        TextButton(
                          onPressed: ok ? copy : null,
                          child: const Text('Copy'),
                        ),
                        TextButton(
                          onPressed: ok && !locked ? () => save() : null,
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final e in {...builtIns, ...library.profiles}.entries)
                      ChoiceChip(
                        label: Text(e.key, overflow: TextOverflow.ellipsis),
                        selected: label == e.key,
                        onSelected: ok
                            ? (_) =>
                                  send('apply', values: e.value, profile: e.key)
                            : null,
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Equalizer',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: ok
                          ? () => send(
                              'apply',
                              values: builtIns['Flat'],
                              profile: 'Flat',
                            )
                          : null,
                      child: const Text('Reset'),
                    ),
                  ],
                ),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Frequency (Hz)',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    Text(
                      'Gain (dB)',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Column(
                    children: [
                      for (int i = 0; i < 10; i++)
                        Row(
                          children: [
                            SizedBox(width: 43, child: Text(bands[i])),
                            Expanded(
                              child: Semantics(
                                label: '${bands[i]} Hz',
                                child: Slider(
                                  value: gains[i],
                                  min: -15,
                                  max: 15,
                                  divisions: 60,
                                  activeColor: lime,
                                  inactiveColor: const Color(0xff384049),
                                  onChangeStart: (_) {
                                    revision++;
                                    drag = true;
                                  },
                                  onChanged: ok
                                      ? (v) => setState(() {
                                          gains = [...gains]..[i] = v;
                                        })
                                      : null,
                                  onChangeEnd: (_) {
                                    drag = false;
                                    send('apply');
                                  },
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 52,
                              child: Text(
                                '${gains[i] > 0 ? "+" : ""}${gains[i].toStringAsFixed(1)}',
                                textAlign: TextAlign.end,
                                style: TextStyle(
                                  color: gains[i] > 0 ? lime : muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Automatic headroom  ·  Mapped to device bands',
                  style: TextStyle(color: muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
