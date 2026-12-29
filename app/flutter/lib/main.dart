import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'client.dart';
import 'plot.dart';
import 'preview.dart';
import 'preview_model.dart';
import 'windows_output.dart';

part 'quick.dart';
part 'profiles.dart';
part 'preview_panel.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final DspClient client = Platform.isWindows
      ? windowsClient(args)
      : (DspClient()..connect());
  runApp(Studio(client, compact: args.contains('--quick')));
}

class Studio extends StatefulWidget {
  const Studio(this.client, {super.key, this.compact = false});
  final bool compact;
  final DspClient client;
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> {
  @override
  void dispose() {
    widget.client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'OmaDSP',
    builder: widget.client is PreviewClient
        ? (_, child) => _StorageGuard(widget.client as PreviewClient, child!)
        : null,
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: mint,
        brightness: Brightness.dark,
      ).copyWith(primary: mint, surface: panel, onPrimary: ink),
      scaffoldBackgroundColor: ink,
      dividerColor: edge,
      sliderTheme: const SliderThemeData(
        trackHeight: 4,
        activeTrackColor: mint,
        inactiveTrackColor: edge,
        thumbColor: Colors.white,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? mint : edge,
        ),
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? ink : muted,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: mint),
      ),
    ),
    home: _Desktop(widget.client, widget.compact),
  );
}

const sub = TextStyle(color: muted, fontSize: 13);
const heading = TextStyle(fontWeight: FontWeight.w600, fontSize: 16);
const gap = SizedBox(width: 12, height: 12);
Widget box(Widget child) => Container(
  padding: const EdgeInsets.all(19),
  decoration: BoxDecoration(
    color: panel,
    border: Border.all(color: edge),
    borderRadius: BorderRadius.circular(16),
  ),
  child: child,
);
Widget logo() => const Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Icon(Icons.graphic_eq_rounded, color: mint, size: 32),
    SizedBox(width: 8),
    Text(
      'OmaDSP',
      style: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.bold,
        letterSpacing: -.8,
      ),
    ),
  ],
);

class Desk extends StatelessWidget {
  const Desk(this.c, {super.key});
  final DspClient c;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final s = c.state;
      if (s == null)
        return Scaffold(
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: box(
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    logo(),
                    const SizedBox(height: 26),
                    if (c.problem == null) ...[
                      const LinearProgressIndicator(),
                      gap,
                      const Text('Connecting to omadspd…'),
                    ] else ...[
                      const Text('Daemon disconnected', style: heading),
                      gap,
                      Text(c.problem!, textAlign: TextAlign.center, style: sub),
                      gap,
                      FilledButton.icon(
                        onPressed: c.connect,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      final w = s['working'] as Json, eq = w['eq'] as Json;
      final device = s['device'];
      final output = device == null
          ? 'No output reported'
          : (device['description'] as String).isEmpty
          ? device['node']
          : device['description'];
      final rate = device?['rate'];
      final status = s['enabled'] == false
          ? 'Off'
          : switch (s['engine']) {
              'running' => s['ab'] ? 'Bypassed' : 'Running',
              'no_server' => 'No PipeWire',
              'failed' => 'Failed',
              'starting' => 'Starting',
              _ => 'Off',
            };
      final header = Wrap(
        spacing: 22,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          logo(),
          if (c is PreviewClient)
            _DeviceMenu(c as PreviewClient)
          else
            SizedBox(
              width: 220,
              child: Row(
                children: [
                  const Icon(Icons.headphones_outlined, size: 20, color: muted),
                  gap,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          output,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${routeLabel(s)}${rate == null ? "" : "  ·  ${rate / 1000} kHz"}',
                          style: sub,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
      final power = Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (s.containsKey('profile'))
            OutlinedButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => _Profiles(c),
              ),
              icon: const Icon(Icons.tune),
              label: Text(
                c is PreviewClient ? 'Profiles' : 'Profiles & effects',
              ),
            ),
          IconButton(
            tooltip: 'Quick controls (Ctrl+K)',
            onPressed: () => _Desktop.of(context).toggle(),
            icon: const Icon(Icons.dashboard_customize_outlined),
          ),
          FilterChip(
            label: const Text('A/B bypass'),
            selected: s['ab'],
            onSelected: (v) => c.edit('dsp.abHold', {'hold': v}),
          ),
          Text(
            status,
            style: TextStyle(
              color: status == 'Running' ? mint : muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          Semantics(
            label: 'DSP power',
            child: Switch(
              value: s['enabled'],
              onChanged: (v) => c.edit('dsp.setEnabled', {'enabled': v}),
            ),
          ),
        ],
      );
      return Scaffold(
        body: AbsorbPointer(
          absorbing: c.busy,
          child: SafeArea(
            child: SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1500),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 18,
                    ),
                    child: LayoutBuilder(
                      builder: (context, b) {
                        final left = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            box(
                              Column(
                                children: [
                                  Row(
                                    children: [
                                      const Expanded(
                                        child: Text(
                                          'Frequency response',
                                          style: heading,
                                        ),
                                      ),
                                      if (c.curve?['right'] == null)
                                        const Text(
                                          '●  Stereo',
                                          style: TextStyle(
                                            color: mint,
                                            fontSize: 12,
                                          ),
                                        )
                                      else
                                        const Row(
                                          children: [
                                            Text(
                                              '●  L   ',
                                              style: TextStyle(color: mint),
                                            ),
                                            Text(
                                              '●  R',
                                              style: TextStyle(color: sky),
                                            ),
                                          ],
                                        ),
                                    ],
                                  ),
                                  gap,
                                  SizedBox(
                                    height: 184,
                                    width: double.infinity,
                                    child: CustomPaint(
                                      painter: ResponsePlot(c.curve),
                                      child: c.curve == null
                                          ? const Center(
                                              child: Text(
                                                'Waiting for curve',
                                                style: sub,
                                              ),
                                            )
                                          : null,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            gap,
                            box(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      SegmentedButton<String>(
                                        showSelectedIcon: false,
                                        segments: const [
                                          ButtonSegment(
                                            value: 'graphic',
                                            label: Text('Graphic'),
                                          ),
                                          ButtonSegment(
                                            value: 'parametric',
                                            label: Text('Parametric'),
                                          ),
                                        ],
                                        selected: {eq['mode']},
                                        onSelectionChanged: (v) => c.edit(
                                          'eq.setMode',
                                          {'mode': v.first},
                                        ),
                                      ),
                                      Wrap(
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 8,
                                        children: [
                                          if (eq['mode'] == 'graphic')
                                            DropdownButton<int>(
                                              value: eq['bands'],
                                              underline:
                                                  const SizedBox.shrink(),
                                              items: [
                                                for (int n = 5; n <= 32; n++)
                                                  DropdownMenuItem(
                                                    value: n,
                                                    child: Text(
                                                      '$n bands',
                                                      style: sub,
                                                    ),
                                                  ),
                                              ],
                                              onChanged: (v) {
                                                if (v != null)
                                                  c.edit('eq.setLayout', {
                                                    'bands': v,
                                                  });
                                              },
                                            ),
                                          TextButton.icon(
                                            onPressed: () async {
                                              final rev = c.revision;
                                              if (c.current(rev) &&
                                                  await confirm(
                                                    context,
                                                    'Reset EQ?',
                                                    eq['mode'] == 'graphic'
                                                        ? 'Set all graphic gains to zero.'
                                                        : 'Remove all parametric bands.',
                                                  ) &&
                                                  context.mounted &&
                                                  c.current(rev))
                                                c.edit('eq.reset', {});
                                            },
                                            icon: const Icon(
                                              Icons.restart_alt,
                                              size: 17,
                                            ),
                                            label: const Text('Reset'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  gap,
                                  if (eq['mode'] == 'graphic')
                                    Graphic(c, eq)
                                  else
                                    Parametric(c, w['parametric']),
                                ],
                              ),
                            ),
                          ],
                        );
                        final right = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [box(Peaks(c)), gap, box(Sound(c, w, s))],
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              runSpacing: 10,
                              children: [header, power],
                            ),
                            const Divider(height: 30, color: edge),
                            if (c is PreviewClient)
                              _PreviewInfo(c as PreviewClient),
                            if (c.rejection != null || s['error'] != null)
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      c.rejection ?? s['error'],
                                      style: const TextStyle(
                                        color: Colors.amber,
                                      ),
                                    ),
                                  ),
                                  if (c.rejection != null)
                                    IconButton(
                                      onPressed: c.dismiss,
                                      icon: const Icon(Icons.close),
                                    ),
                                ],
                              ),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              runSpacing: 8,
                              children: [
                                const Text(
                                  'Equalizer',
                                  style: TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -.8,
                                  ),
                                ),
                                Presets(c, s),
                              ],
                            ),
                            const SizedBox(height: 16),
                            if (b.maxWidth >= 905)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: left),
                                  gap,
                                  SizedBox(width: 310, child: right),
                                ],
                              )
                            else ...[
                              left,
                              gap,
                              right,
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

Future<bool> confirm(BuildContext ctx, String title, String message) async =>
    await showDialog<bool>(
      context: ctx,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    ) ??
    false;

class Presets extends StatelessWidget {
  const Presets(this.c, this.s, {super.key});
  final DspClient c;
  final Json s;
  Future<void> save(BuildContext ctx) async {
    final rev = c.revision;
    if (!c.current(rev)) return;
    String name = '';
    final result = await showDialog<String>(
      context: ctx,
      builder: (context) => AlertDialog(
        title: const Text('Save preset'),
        content: TextField(
          autofocus: true,
          maxLength: 64,
          decoration: const InputDecoration(labelText: 'New preset name'),
          onChanged: (v) => name = v,
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (result == null || result.trim().isEmpty || !ctx.mounted) return;
    final n = result.trim();
    if (!c.current(rev)) return;
    for (final p in s['presets']) {
      if (p['name'].toLowerCase() != n.toLowerCase()) continue;
      if (p['builtin'] || p['locked'] || p['name'] != s['preset']) {
        c.reject(
          'That name is already in use. Choose a different preset name.',
        );
        return;
      }
      if (!await confirm(
        ctx,
        'Replace preset?',
        'Replace “$n” with these settings?',
      ))
        return;
    }
    if (!ctx.mounted || !c.current(rev)) return;
    c.edit('preset.save', {'name': n});
  }

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    children: [
      PopupMenuButton<String>(
        key: ValueKey(c.revision),
        tooltip: 'Choose preset',
        onSelected: (name) async {
          final rev = c.revision;
          if (!c.current(rev)) return;
          if (s['dirty'] &&
              !await confirm(
                context,
                'Load preset?',
                'Discard your unsaved edits and load “$name”?',
              ))
            return;
          if (!context.mounted || !c.current(rev)) return;
          c.edit('preset.apply', {'name': name});
        },
        itemBuilder: (_) => [
          for (final p in s['presets'])
            CheckedPopupMenuItem(
              value: p['name'],
              checked: p['name'] == s['preset'],
              child: Text(p['name']),
            ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            border: Border.all(color: edge),
            borderRadius: BorderRadius.circular(10),
            color: panel,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.tune, size: 18, color: muted),
              gap,
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 165),
                child: Text(
                  '${s['preset']}${s['dirty'] ? " •" : ""}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              gap,
              const Icon(Icons.expand_more, size: 18),
            ],
          ),
        ),
      ),
      FilledButton.icon(
        onPressed: () => save(context),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Save as'),
      ),
    ],
  );
}

class Graphic extends StatefulWidget {
  const Graphic(this.c, this.eq, {super.key});
  final DspClient c;
  final Json eq;
  @override
  State<Graphic> createState() => _GraphicState();
}

class _GraphicState extends State<Graphic> {
  final scroll = ScrollController();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, b) {
      final eq = widget.eq, c = widget.c;
      final count = eq['bands'] as int, range = eq['range'];
      final width = math.max(b.maxWidth, count * 55.0);
      return SizedBox(
        height: 248,
        child: Scrollbar(
          controller: scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: scroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: Row(
                children: [
                  for (int i = 0; i < count; i++)
                    Expanded(
                      child: Builder(
                        builder: (_) {
                          final gain = (eq['gains'][i] as num).toDouble();
                          final frequency =
                              range[0] *
                              math.pow(range[1] / range[0], i / (count - 1));
                          return Column(
                            children: [
                              Text(
                                db(gain),
                                style: TextStyle(
                                  color: gain == 0
                                      ? muted
                                      : gain > 0
                                      ? mint
                                      : sky,
                                  fontSize: 13,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              SizedBox(
                                height: 185,
                                child: RotatedBox(
                                  quarterTurns: 3,
                                  child: SliderTheme(
                                    data: SliderTheme.of(
                                      context,
                                    ).copyWith(trackShape: const GainTrack()),
                                    child: Slider(
                                      min: -15,
                                      max: 15,
                                      value: gain,
                                      divisions: 300,
                                      semanticFormatterCallback: (v) =>
                                          '${frequency.round()} Hz, ${db(v)} dB',
                                      onChangeEnd: (_) => c.flush(),
                                      onChanged: (v) => c.edit('band.set', {
                                        'index': i,
                                        'g': round(v),
                                      }, drag: 'g$i'),
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                hz(frequency),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

double round(double v) => (v * 100).round() / 100;

class GainTrack extends RoundedRectSliderTrackShape {
  const GainTrack();
  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final mid = rect.center;
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 5
      ..color = edge;
    context.canvas.drawLine(rect.centerLeft, rect.centerRight, p);
    context.canvas.drawLine(
      mid - const Offset(0, 9),
      mid + const Offset(0, 9),
      p
        ..strokeWidth = 1
        ..color = muted,
    );
    context.canvas.drawLine(
      mid,
      thumbCenter,
      p
        ..strokeWidth = 5
        ..color = thumbCenter.dx >= mid.dx ? mint : sky,
    );
  }
}

Widget adjust(
  String label,
  num value,
  double min,
  double max,
  ValueChanged<double> update,
  DspClient client, {
  String unit = 'dB',
  bool log = false,
  int precision = 1,
}) {
  final v = value.toDouble();
  final lo = log ? math.log(min) : min, hi = log ? math.log(max) : max;
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          Expanded(child: Text(label, style: sub)),
          Text(
            '${unit == 'dB' && v > 0 ? "+" : ""}${v.toStringAsFixed(precision)} $unit',
            style: const TextStyle(
              fontSize: 13,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      SizedBox(
        height: 32,
        child: Slider(
          min: lo,
          max: hi,
          value: (log ? math.log(v) : v).clamp(lo, hi),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          semanticFormatterCallback: (d) =>
              '$label ${(log ? math.exp(d) : d).toStringAsFixed(precision)} $unit',
          onChanged: (d) => update(round(log ? math.exp(d) : d)),
          onChangeEnd: (_) => client.flush(),
        ),
      ),
    ],
  );
}

class Sound extends StatelessWidget {
  const Sound(this.c, this.w, this.s, {super.key});
  final DspClient c;
  final Json w, s;
  @override
  Widget build(BuildContext context) {
    final pre = w['preamp'], tone = w['tone'], lim = w['limiter'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Preamp', style: heading),
        gap,
        adjust(
          'Gain',
          pre['db'],
          -24,
          12,
          (v) => c.edit('preamp.set', {'db': v}, drag: 'gain'),
          c,
        ),
        Row(
          children: [
            const Expanded(child: Text('Auto headroom')),
            Switch(
              value: pre['auto'],
              onChanged: (v) => c.edit('preamp.set', {'auto': v}),
            ),
          ],
        ),
        Text('Applied gain   ${db(s['preamp_db'])} dB', style: sub),
        const Divider(height: 29, color: edge),
        const Text('Tone', style: heading),
        gap,
        for (final key in ['bass', 'treble']) ...[
          adjust(
            key == 'bass' ? 'Bass' : 'Treble',
            tone[key]['db'],
            -12,
            12,
            (v) => c.edit('tone.set', {
              key: {'db': v},
            }, drag: key),
            c,
          ),
        ],
        if (c is! PreviewClient) ...[
          const Divider(height: 29, color: edge),
          const Row(
            children: [
              Icon(Icons.shield_outlined, size: 17, color: mint),
              SizedBox(width: 8),
              Text('Limiter', style: heading),
            ],
          ),
          gap,
          adjust(
            'Ceiling',
            lim['ceiling_dbtp'],
            -12,
            0,
            (v) => c.edit('limiter.set', {'ceiling_dbtp': v}, drag: 'ceiling'),
            c,
            unit: 'dBTP',
            precision: 2,
          ),
          adjust(
            'Release',
            lim['release_ms'],
            .25,
            20,
            (v) => c.edit('limiter.set', {'release_ms': v}, drag: 'release'),
            c,
            unit: 'ms',
            precision: 2,
          ),
        ] else ...[
          const Divider(height: 29, color: edge),
          _ProbeReadout(c as PreviewClient),
        ],
      ],
    );
  }
}

class Parametric extends StatefulWidget {
  const Parametric(this.client, this.bands, {super.key});
  final DspClient client;
  final List bands;
  @override
  State<Parametric> createState() => _ParametricState();
}

class _ParametricState extends State<Parametric> {
  int selected = 0;
  @override
  Widget build(BuildContext context) {
    final bands = widget.bands, c = widget.client;
    final i = selected.clamp(0, math.max<int>(0, bands.length - 1));
    final band = bands.isEmpty ? null : bands[i];
    void patch(String field, dynamic value, {bool drag = false}) => c.edit(
      'band.set',
      {'index': i, field: value},
      drag: drag ? '$i$field' : null,
    );
    Widget menu(String key, Map<String, String> options) =>
        DropdownButton<String>(
          value: band[key],
          items: [
            for (final e in options.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => patch(key, v),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (int j = 0; j < bands.length; j++)
              ChoiceChip(
                showCheckmark: false,
                selected: j == i,
                label: Text('${j + 1}'),
                onSelected: (_) => setState(() => selected = j),
              ),
            if (bands.length < 32)
              TextButton.icon(
                onPressed: () {
                  selected = bands.length;
                  c.edit('band.add', {
                    'band': {
                      'type': 'peak',
                      'ch': 'both',
                      'f': 1000,
                      'g': 0,
                      'q': 1,
                      'on': true,
                    },
                  });
                },
                icon: const Icon(Icons.add),
                label: const Text('Add band'),
              ),
          ],
        ),
        if (band == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 42),
            child: Text(
              'Add a band to set its frequency, gain and Q.',
              style: sub,
            ),
          )
        else ...[
          Wrap(
            spacing: 18,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(value: band['on'], onChanged: (v) => patch('on', v)),
                  const Text('Band enabled', style: sub),
                ],
              ),
              menu('type', {
                'peak': 'Peak',
                'lowshelf': 'Low shelf',
                'highshelf': 'High shelf',
                'lowpass': 'Low pass',
                'highpass': 'High pass',
                'bandpass': 'Band pass',
                'notch': 'Notch',
              }),
              menu('ch', {
                'both': 'Both channels',
                'left': 'Left',
                'right': 'Right',
              }),
              TextButton.icon(
                onPressed: () => c.edit('band.remove', {'index': i}),
                icon: const Icon(Icons.remove_circle_outline),
                label: const Text('Remove band'),
              ),
            ],
          ),
          gap,
          adjust(
            'Frequency',
            band['f'],
            20,
            20000,
            (v) => patch('f', v, drag: true),
            c,
            log: true,
            unit: 'Hz',
            precision: 0,
          ),
          if (['peak', 'lowshelf', 'highshelf'].contains(band['type']))
            adjust(
              'Gain',
              band['g'],
              -15,
              15,
              (v) => patch('g', v, drag: true),
              c,
            ),
          adjust(
            'Q',
            band['q'],
            .1,
            30,
            (v) => patch('q', v, drag: true),
            c,
            log: true,
            unit: '',
            precision: 2,
          ),
        ],
      ],
    );
  }
}
