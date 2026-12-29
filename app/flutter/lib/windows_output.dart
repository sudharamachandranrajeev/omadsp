import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'preview_model.dart';

const hasWindowsControl = bool.fromEnvironment('OMADSP_EFX');

class ControlError implements Exception {
  const ControlError(this.message);
  final String message;
}

class WindowsControl {
  const WindowsControl();

  Future<String> run(List<String> args, [Uint8List? packet]) async {
    if (!Platform.isWindows) {
      throw const ControlError('Windows 11 is required.');
    }
    final dir = File(Platform.resolvedExecutable).parent;
    final executable = File('${dir.path}/OmaDSP-Control.exe');
    if (await FileSystemEntity.type(executable.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const ControlError(
        'OmaDSP-Control.exe is missing from this build.',
      );
    }
    final process = await Process.start(executable.path, args);
    Future<String> communicate() async {
      if (packet != null) process.stdin.add(packet);
      final (code, output, _, _) = await (
        process.exitCode,
        process.stdout.transform(utf8.decoder).join(),
        process.stderr.drain<void>(),
        process.stdin.close(),
      ).wait;
      if (code == 0) return output;
      throw ControlError(switch (code) {
        2 => 'The controller rejected these settings. Check the app version.',
        3 => 'That output disconnected. Refresh the list.',
        4 => 'Windows denied access. Check the companion app permissions.',
        5 =>
          'The OmaDSP effect is unavailable on this output. Check its driver.',
        6 => 'Windows could not save the effect settings.',
        _ => 'Windows audio control failed. Check the audio service.',
      });
    }

    try {
      return await communicate().timeout(const Duration(seconds: 10));
    } on TimeoutException {
      process.kill();
      throw const ControlError(
        'Windows did not respond. Output state unknown.',
      );
    }
  }
}

class WindowsOutputDialog extends StatefulWidget {
  const WindowsOutputDialog({
    super.key,
    required this.model,
    this.control = const WindowsControl(),
  });
  final PreviewModel model;
  final WindowsControl control;

  @override
  State<WindowsOutputDialog> createState() => _WindowsOutputState();
}

class _WindowsOutputState extends State<WindowsOutputDialog> {
  late final String preset;
  late final Uint8List packet;
  List<String> outputs = [];
  String? selected, status;
  bool busy = false, failed = false;

  @override
  void initState() {
    super.initState();
    // Snapshot the edits shown when this dialog opened, even if a tray
    // command changes the preview while an output is being selected.
    preset = widget.model.state['preset'];
    packet = widget.model.endpointPacket();
  }

  Future<void> _send(String command) async {
    if (busy || (command != 'list' && selected == null)) return;
    final list = command == 'list';
    setState(() {
      busy = true;
      failed = false;
      status = list ? 'Finding active outputs…' : 'Saving to Windows…';
      if (list) {
        outputs = [];
        selected = null;
      }
    });
    try {
      final result = await widget.control.run([
        command,
        if (!list) selected!,
      ], command == 'apply' ? packet : null);
      if (!mounted) return;
      if (list) {
        final ids = const LineSplitter().convert(result);
        if (ids.any(
          (id) => id.trim().isEmpty || RegExp(r'[\x00-\x1f]').hasMatch(id),
        )) {
          throw const ControlError('Windows returned an invalid output list.');
        }
        outputs = ids.toSet().toList();
        status = outputs.isEmpty
            ? 'No active outputs found.'
            : 'Choose an output by its Windows ID.';
      } else {
        status = command == 'apply'
            ? 'EQ saved to Windows. Playback has not been verified.'
            : 'Bypass saved to Windows. Playback has not been verified.';
      }
    } catch (error) {
      failed = true;
      status = error is ControlError
          ? error.message
          : 'Could not reach the controller. Check the app files and retry.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: const Text('Windows output'),
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Apply “$preset” with current edits to apps sharing a stereo output. Requires the OmaDSP driver and Windows 11.',
            ),
            const SizedBox(height: 10),
            const Text(
              'Settings persist after you close OmaDSP. Preview power and A/B do not affect Windows. Use Bypass here to turn off processing.',
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: busy ? null : () => _send('list'),
              icon: const Icon(Icons.refresh),
              label: Text(outputs.isEmpty ? 'Find outputs' : 'Refresh outputs'),
            ),
            if (busy) const LinearProgressIndicator(),
            if (status != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  status!,
                  style: failed ? const TextStyle(color: Colors.amber) : null,
                ),
              ),
            for (final id in outputs)
              ListTile(
                title: Text(id),
                selected: selected == id,
                leading: Icon(
                  selected == id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                onTap: busy
                    ? null
                    : () => setState(() {
                        selected = id;
                        status = null;
                      }),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        OutlinedButton(
          onPressed: busy || selected == null ? null : () => _send('bypass'),
          child: const Text('Bypass'),
        ),
        FilledButton(
          onPressed: busy || selected == null ? null : () => _send('apply'),
          child: const Text('Apply EQ'),
        ),
      ],
    ),
  );
}
