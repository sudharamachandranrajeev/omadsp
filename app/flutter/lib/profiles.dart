part of 'main.dart';

String routeLabel(Json s) => switch (s['route']) {
  'preview' => 'Simulated output',
  'linked' => 'Linked output',
  'default_fallback' => 'Default only',
  _ => 'Route unknown',
};

class _Profiles extends StatelessWidget {
  const _Profiles(this.c);
  final DspClient c;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final s = c.state;
      if (s == null)
        return const AlertDialog(
          title: Text('Disconnected'),
          content: Text('Close this panel and reconnect to the daemon.'),
        );
      final device = s['device'];
      final profile = s['profile'];
      final available = s['effects_available'] == true;
      final revision = c.revision;
      void send(String type, Json payload) {
        if (c.current(revision)) c.edit(type, payload);
      }

      return AlertDialog(
        scrollable: true,
        title: Text(
          c is PreviewClient ? 'Preview profiles' : 'Profiles & effects',
        ),
        content: SizedBox(
          width: 490,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(device?['description'] ?? 'No output', style: heading),
              Text(
                '${routeLabel(s)}  ·  ${profile == null ? "No profile" : "Profile · $profile"}',
                style: sub,
              ),
              if (s['route'] == 'preview')
                const Text(
                  'Switch simulated outputs to recall saved profiles. Unsaved edits stay active.',
                  style: sub,
                )
              else if (s['route'] != 'linked')
                const Text(
                  'Automatic recall waits for a confirmed connection.',
                  style: sub,
                ),
              gap,
              Wrap(
                spacing: 10,
                runSpacing: 6,
                children: [
                  FilledButton.tonal(
                    onPressed:
                        c.busy ||
                            device == null ||
                            s['dirty'] == true ||
                            s['route'] == 'unknown' ||
                            profile == s['preset']
                        ? null
                        : () => send('profile.assign', {
                            'preset': s['preset'],
                            'key': device['key'],
                          }),
                    child: Text('Remember ${s["preset"]}'),
                  ),
                  if (profile != null)
                    TextButton(
                      onPressed: c.busy
                          ? null
                          : () =>
                                send('profile.clear', {'key': device?['key']}),
                      child: const Text('Forget profile'),
                    ),
                ],
              ),
              if (s['dirty'] == true)
                const Text(
                  'Save your changes before assigning a profile.',
                  style: sub,
                ),
              const Divider(height: 32),
              const Text('Preset library', style: heading),
              const Text(
                'Import AutoEq ParametricEQ text or an OmaDSP JSON preset. Export includes the current sound settings.',
                style: sub,
              ),
              gap,
              Wrap(
                spacing: 10,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.download),
                    onPressed: c.busy
                        ? null
                        : () => showDialog<void>(
                            context: context,
                            builder: (_) =>
                                _ImportPreset(c, revision, s['dirty'] == true),
                          ),
                    label: const Text('Import'),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.copy),
                    onPressed: () async {
                      if (!c.current(revision)) return;
                      try {
                        await Clipboard.setData(
                          ClipboardData(
                            text: const JsonEncoder.withIndent('  ')
                                .convert(s['working']),
                          ),
                        );
                        if (context.mounted) {
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Preset JSON copied')),
                          );
                        }
                      } on PlatformException {
                        c.reject('Clipboard unavailable. Try again.');
                      }
                    },
                    label: const Text('Copy JSON'),
                  ),
                ],
              ),
              const Divider(height: 32),
              const Text('Sound effects', style: heading),
              Text(
                c is PreviewClient
                    ? 'The preview supports EQ, preamp and tone. Additional effects are unavailable.'
                    : available
                    ? 'Adjust stereo, space and dynamics. The EQ plot excludes these effects.'
                    : 'Effects module unavailable. Stored settings are preserved.',
                style: sub,
              ),
              if (available)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.tune),
                    onPressed: c.busy
                        ? null
                        : () => showDialog<void>(
                            context: context,
                            builder: (_) => _Effects(c, revision, s['working']),
                          ),
                    label: const Text('Edit effects'),
                  ),
                ),
              if (c.rejection != null)
                Text(
                  c.rejection!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      );
    },
  );
}

class _ImportPreset extends StatefulWidget {
  const _ImportPreset(this.c, this.revision, this.dirty);
  final DspClient c;
  final String revision;
  final bool dirty;
  @override
  State<_ImportPreset> createState() => _ImportState();
}

class _ImportState extends State<_ImportPreset> {
  String name = '', text = '';
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Import preset'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            autofocus: true,
            decoration: const InputDecoration(labelText: 'New preset name'),
            onChanged: (v) => setState(() => name = v.trim()),
          ),
          gap,
          TextField(
            minLines: 6,
            maxLines: 10,
            decoration: const InputDecoration(
              labelText: 'Paste JSON or AutoEq text',
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => text = v.trim()),
          ),
          gap,
          Text(
            widget.dirty
                ? 'Your edits stay active. Select the imported preset later.'
                : 'The new preset will be saved and applied.',
            style: sub,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: name.isEmpty || text.isEmpty
            ? null
            : () {
                if (widget.c.current(widget.revision))
                  widget.c.edit('preset.import', {'name': name, 'text': text});
                Navigator.pop(context);
              },
        child: const Text('Save preset'),
      ),
    ],
  );
}

class _Effects extends StatefulWidget {
  const _Effects(this.c, this.revision, this.working);
  final DspClient c;
  final String revision;
  final Json working;
  @override
  State<_Effects> createState() => _EffectsState();
}

class _EffectsState extends State<_Effects> {
  final Json patch = {};
  dynamic value(String group, String key) =>
      patch[group]?[key] ?? widget.working[group][key];
  void change(String group, String key, dynamic v) => setState(() {
    (patch[group] ??= <String, dynamic>{})[key] = v;
  });
  Widget slider(
    String group,
    String key,
    String label,
    double min,
    double max, {
    double scale = 1,
    String unit = '',
  }) {
    final v = (value(group, key) as num).toDouble();
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            Text(
              '${(v * scale).toStringAsFixed(scale == 100 ? 0 : 1)}$unit',
              style: const TextStyle(color: mint),
            ),
          ],
        ),
        Slider(
          min: min,
          max: max,
          value: v.clamp(min, max),
          divisions: ((max - min) * (scale == 100 ? 100 : 10)).round(),
          onChanged: (x) => change(group, key, x),
        ),
      ],
    );
  }

  Widget toggle(String group, String key, String label) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    value: value(group, key),
    onChanged: (v) => change(group, key, v),
  );
  @override
  Widget build(BuildContext context) {
    final w = widget.working;
    return AlertDialog(
      scrollable: true,
      title: const Text('Edit effects'),
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Stereo', style: heading),
            slider(
              'stereo',
              'balance',
              'Balance · left to right',
              -1,
              1,
              scale: 100,
              unit: '%',
            ),
            slider('stereo', 'width', 'Width', 0, 2, scale: 100, unit: '%'),
            toggle('stereo', 'mono', 'Mono'),
            const Divider(height: 24),
            const Text('Headphone crossfeed', style: heading),
            if (w['crossfeed']['mode'] == 'custom')
              const Text('Custom crossfeed is stored but inactive.', style: sub)
            else
              Wrap(
                spacing: 8,
                children: [
                  for (final k in ['off', 'low', 'high'])
                    ChoiceChip(
                      label: Text(k),
                      selected: value('crossfeed', 'mode') == k,
                      onSelected: (_) => change('crossfeed', 'mode', k),
                    ),
                ],
              ),
            if (w['spatial']['hrtf'] != null ||
                w['spatial']['mode'] == 'virtual71')
              const Text(
                'Custom or virtual surround is stored but inactive.',
                style: sub,
              )
            else
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Stereo externalisation'),
                value: value('spatial', 'mode') == 'externalise',
                onChanged: (v) =>
                    change('spatial', 'mode', v ? 'externalise' : 'off'),
              ),
            if (w['reverb']['ir'] != null)
              const Text(
                'Imported impulse response is stored but inactive.',
                style: sub,
              )
            else
              slider(
                'reverb',
                'wet',
                'Reverb mix',
                0,
                1,
                scale: 100,
                unit: '%',
              ),
            const Divider(height: 24),
            toggle('compressor', 'on', 'Compressor'),
            if (value('compressor', 'on')) ...[
              slider(
                'compressor',
                'threshold_db',
                'Threshold',
                -60,
                0,
                unit: ' dB',
              ),
              slider('compressor', 'ratio', 'Ratio', 1, 20, unit: ':1'),
            ],
            toggle('leveler', 'on', 'Leveler'),
            if (value('leveler', 'on'))
              slider(
                'leveler',
                'target_lufs',
                'Approximate RMS target',
                -40,
                -6,
                unit: ' dB',
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: patch.isEmpty
              ? null
              : () {
                  if (widget.c.current(widget.revision))
                    widget.c.edit('effects.set', patch);
                  Navigator.pop(context);
                },
          child: const Text('Apply effects'),
        ),
      ],
    );
  }
}
