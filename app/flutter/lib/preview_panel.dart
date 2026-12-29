part of 'main.dart';

class _StorageGuard extends StatelessWidget {
  const _StorageGuard(this.c, this.child);
  final PreviewClient c;
  final Widget child;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (_, _) => Column(
      children: [
        if (c.storageIssue)
          Material(
            color: panel,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Can’t save settings. Changes are temporary.',
                    style: TextStyle(color: Colors.amber),
                  ),
                  TextButton(
                    onPressed: c.retrySave,
                    child: const Text('Retry save'),
                  ),
                  if (c.closing)
                    TextButton(
                      onPressed: c.discardAndExit,
                      child: const Text('Discard changes and exit'),
                    ),
                ],
              ),
            ),
          ),
        Expanded(
          child: AbsorbPointer(
            absorbing: c.closing,
            child: ExcludeFocus(excluding: c.closing, child: child),
          ),
        ),
      ],
    ),
  );
}

class _DeviceMenu extends StatelessWidget {
  const _DeviceMenu(this.client);
  final PreviewClient client;
  @override
  Widget build(BuildContext context) {
    final device = client.state!['device'];
    return PopupMenuButton<String>(
      tooltip: 'Switch simulated output',
      initialValue: device['key'],
      onSelected: client.select,
      itemBuilder: (_) => [
        for (final entry in PreviewModel.devices.entries)
          CheckedPopupMenuItem<String>(
            value: entry.key,
            checked: device['key'] == entry.key,
            child: Text(
              '${entry.value["description"]}  ·  ${entry.value["rate"] / 1000} kHz',
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          enabled: false,
          child: Text(
            hasWindowsControl
                ? 'Use Windows output to apply EQ'
                : 'Physical outputs unavailable',
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              switch (device['key']) {
                'headphones' => Icons.headphones_outlined,
                'usb' => Icons.usb,
                _ => Icons.speaker_outlined,
              },
              size: 20,
              color: sky,
            ),
            gap,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device['description'],
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  '${device["rate"] / 1000} kHz  ·  ${client.state!["profile"] == null ? "No profile" : "Profile assigned"}',
                  style: sub,
                ),
              ],
            ),
            gap,
            const Icon(Icons.expand_more, color: muted, size: 18),
          ],
        ),
      ),
    );
  }
}

class _PreviewInfo extends StatelessWidget {
  const _PreviewInfo(this.c);
  final PreviewClient c;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xff14232d),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xff253d4b)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              const Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(Icons.science_outlined, size: 18, color: sky),
                  Text(
                    'Isolated preview',
                    style: TextStyle(color: sky, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    hasWindowsControl
                        ? 'Edits stay in preview until you apply them.'
                        : 'Test signals only. Your Windows sound stays unchanged.',
                    style: sub,
                  ),
                ],
              ),
              if (hasWindowsControl)
                TextButton.icon(
                  icon: const Icon(Icons.speaker_outlined, size: 17),
                  label: const Text('Windows output'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => WindowsOutputDialog(model: c.model),
                  ),
                ),
              TextButton.icon(
                icon: const Icon(Icons.monitor_heart_outlined, size: 17),
                label: const Text('Diagnostics'),
                onPressed: () => _diagnostics(context, c),
              ),
            ],
          ),
        ),
        if (c.failed)
          TextButton.icon(
            icon: const Icon(Icons.refresh),
            onPressed: c.retry,
            label: const Text('Retry preview'),
          ),
      ],
    ),
  );
}

class _ProbeReadout extends StatelessWidget {
  const _ProbeReadout(this.c);
  final PreviewClient c;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Json>(
    valueListenable: c.levels,
    builder: (_, m, child) {
      final input = m['input_db'] as List?;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.waves, size: 18, color: sky),
              gap,
              Text('Test signal', style: heading),
            ],
          ),
          gap,
          const Text('Left   1 kHz     ·     Right   Multitone', style: sub),
          const SizedBox(height: 6),
          Text(
            input == null
                ? 'Waiting for samples'
                : 'Input   ${db(input[0])}  /  ${db(input[1])} dBFS',
            style: sub,
          ),
        ],
      );
    },
  );
}

void _diagnostics(BuildContext context, PreviewClient c) {
  showDialog<void>(
    context: context,
    builder: (dialog) => ListenableBuilder(
      listenable: c,
      builder: (_, child) {
        final s = c.state!, d = s['device'];
        final rows = <String, String>{
          'Backend': c.failed
              ? 'Unavailable'
              : c.samples == 0
              ? 'Starting'
              : 'W1 callback · isolated',
          'Signal path':
              '${d["description"]} · ${d["rate"] / 1000} kHz · stereo float32',
          'EQ': c.failed || c.samples == 0
              ? 'No measurements'
              : !s['enabled']
              ? 'Off'
              : s['ab']
              ? 'Bypassed'
              : 'Processing test samples',
          'Profile': s['profile'] ?? 'None assigned',
          'Settings': c.storageIssue
              ? 'Session only'
              : hasWindowsControl
              ? 'Local app data · OmaDSP/W3'
              : 'Local preview file beside the app',
          'Physical devices': hasWindowsControl
              ? 'Choose Windows output to find devices'
              : 'WASAPI discovery disabled',
          'Shared / exclusive / offload': 'Unavailable in isolated mode',
          'Windows sign-in': 'No automatic startup configured',
        };
        return AlertDialog(
          scrollable: true,
          title: const Text('Preview diagnostics'),
          content: SizedBox(
            width: 475,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  hasWindowsControl
                      ? 'OmaDSP  ·  Windows W3  ·  x64'
                      : 'OmaDSP  ·  Windows W2  ·  x64',
                  style: TextStyle(color: sky),
                ),
                gap,
                for (final row in rows.entries) ...[
                  Text(row.key, style: sub),
                  Text(row.value),
                  gap,
                ],
                const Divider(),
                const Text(
                  'Minimize to keep the preview in the tray. Close to exit. Launch with --tray to start hidden or --quick for compact controls.',
                  style: sub,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Done'),
            ),
          ],
        );
      },
    ),
  );
}
