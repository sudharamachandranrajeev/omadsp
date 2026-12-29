part of 'main.dart';

class _Desktop extends StatefulWidget {
  const _Desktop(this.client, this.compact);
  final DspClient client;
  final bool compact;
  static _DesktopState of(BuildContext ctx) =>
      ctx.findAncestorStateOfType<_DesktopState>()!;
  @override
  State<_Desktop> createState() => _DesktopState();
}

class _DesktopState extends State<_Desktop> {
  late bool compact = widget.compact;
  DspClient get c => widget.client;
  void toggle() => setState(() => compact = !compact);
  void bypass() {
    final s = c.state;
    if (s != null) c.edit('dsp.abHold', {'hold': !s['ab']});
  }

  void power() => c.edit('dsp.toggle', {});
  void nudge(double delta) => c.edit('preamp.set', {'delta': delta});

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(
        LogicalKeyboardKey.keyK,
        control: true,
        includeRepeats: false,
      ): toggle,
      const SingleActivator(
        LogicalKeyboardKey.keyP,
        control: true,
        includeRepeats: false,
      ): power,
      const SingleActivator(
        LogicalKeyboardKey.keyB,
        control: true,
        includeRepeats: false,
      ): bypass,
      const SingleActivator(LogicalKeyboardKey.arrowUp, control: true): () =>
          nudge(.5),
      const SingleActivator(LogicalKeyboardKey.arrowDown, control: true): () =>
          nudge(-.5),
      if (compact)
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            toggle,
    },
    child: Focus(
      autofocus: true,
      child: compact
          ? ListenableBuilder(
              listenable: c,
              builder: (context, _) {
                final s = c.state;
                if (s == null) return Desk(c);
                final output = s['device'];
                final pre = s['working']['preamp'];
                final description = output?['description'] as String?;
                final name = description == null || description.isEmpty
                    ? (output?['node'] ?? 'No output reported')
                    : description;
                final status = s['enabled'] == false
                    ? 'Off'
                    : switch (s['engine']) {
                        'running' => s['ab'] ? 'Bypassed' : 'Running',
                        'starting' => 'Starting',
                        'failed' => 'Failed',
                        'no_server' => 'No PipeWire',
                        _ => 'Off',
                      };
                return Scaffold(
                  body: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                logo(),
                                const Spacer(),
                                IconButton(
                                  tooltip: 'Keyboard shortcuts',
                                  onPressed: () => shortcuts(context),
                                  icon: const Icon(
                                    Icons.keyboard_outlined,
                                    color: muted,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Full equalizer (Ctrl+K)',
                                  onPressed: toggle,
                                  icon: const Icon(
                                    Icons.open_in_full,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                            gap,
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
                            box(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.headphones_outlined,
                                        color: mint,
                                      ),
                                      gap,
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              name,
                                              style: heading,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              c is PreviewClient
                                                  ? 'Test signals only  ·  $status'
                                                  : 'Reported output  ·  $status',
                                              style: c is PreviewClient
                                                  ? sub.copyWith(color: sky)
                                                  : sub,
                                            ),
                                          ],
                                        ),
                                      ),
                                      Tooltip(
                                        message: 'DSP power (Ctrl+P)',
                                        child: Switch(
                                          value: s['enabled'],
                                          onChanged: c.busy
                                              ? null
                                              : (_) => power(),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 28, color: edge),
                                  Peaks(c),
                                ],
                              ),
                            ),
                            gap,
                            box(
                              AbsorbPointer(
                                absorbing: c.busy,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Preset', style: heading),
                                    gap,
                                    Presets(c, s),
                                    const Divider(height: 28, color: edge),
                                    adjust(
                                      'Preamp',
                                      pre['db'],
                                      -24,
                                      12,
                                      (v) => c.edit('preamp.set', {
                                        'db': v,
                                      }, drag: 'gain'),
                                      c,
                                    ),
                                    Row(
                                      children: [
                                        const Expanded(
                                          child: Text('Auto headroom'),
                                        ),
                                        Switch(
                                          value: pre['auto'],
                                          onChanged: (v) =>
                                              c.edit('preamp.set', {'auto': v}),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      'Applied gain   ${db(s['preamp_db'])} dB',
                                      style: sub,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            gap,
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              runSpacing: 8,
                              children: [
                                FilterChip(
                                  label: const Text('A/B bypass'),
                                  selected: s['ab'],
                                  onSelected: c.busy ? null : (_) => bypass(),
                                ),
                                FilledButton.icon(
                                  onPressed: toggle,
                                  icon: const Icon(Icons.tune, size: 18),
                                  label: const Text('Full equalizer'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            )
          : Desk(c),
    ),
  );
  void shortcuts(BuildContext context) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Keyboard shortcuts'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('While OmaDSP has focus', style: sub),
          gap,
          for (final pair in [
            ('Ctrl+K', 'Switch views'),
            ('Ctrl+P', 'DSP power'),
            ('Ctrl+B', 'A/B bypass'),
            ('Ctrl+↑', 'Preamp +0.5 dB'),
            ('Ctrl+↓', 'Preamp −0.5 dB'),
            ('Esc', 'Exit quick view'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 84,
                    child: Text(pair.$1, style: const TextStyle(color: mint)),
                  ),
                  Expanded(child: Text(pair.$2)),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
