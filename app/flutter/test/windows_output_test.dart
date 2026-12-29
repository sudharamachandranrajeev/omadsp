import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omadsp_desktop/preview_model.dart';
import 'package:omadsp_desktop/windows_output.dart';

class FakeControl extends WindowsControl {
  final calls = <List<String>>[];
  Uint8List? bytes;
  String devices = 'Device A\r\nDevice B\r\n';
  Completer<String>? pending;
  ControlError? error;

  @override
  Future<String> run(List<String> args, [Uint8List? packet]) async {
    calls.add(args);
    bytes = packet;
    if (error != null) throw error!;
    if (pending != null) return pending!.future;
    return args.first == 'list' ? devices : '';
  }
}

void main() {
  test('EFX v1 contains current edits at every rate with zero padding', () {
    final model = PreviewModel()
      ..edit('profile.assign', {'key': 'speakers', 'preset': 'Vocal'})
      ..edit('eq.setMode', {'mode': 'parametric'})
      ..edit('band.add', {
        'band': {'ch': 'right', 'g': 3.0},
      })
      ..edit('preamp.set', {'db': -6.0, 'auto': false});
    final before = model.save();
    final bytes = model.endpointPacket();
    expect(model.save(), before);
    expect(bytes.length, 8240);
    final data = ByteData.sublistView(bytes);
    int word(int offset) => data.getUint32(offset, Endian.little);
    expect(word(0), 0x31414d4f);
    expect(word(4), 1);
    for (final (index, key) in ['headphones', 'speakers', 'usb'].indexed) {
      final offset = 8 + index * 2744;
      final expected = PreviewModel({...before, 'device': key});
      expect(word(offset), expected.state['device']['rate']);
      expect(word(offset + 4), 0);
      expect(data.getFloat64(offset + 8, Endian.little), expected.gain);
      expect(word(offset + 16), 0);
      expect(word(offset + 20), 1);
      final right = offset + 24 + 1360;
      expect(bytes.sublist(offset + 24, right), everyElement(0));
      for (final (i, value) in expected.right.indexed) {
        expect(data.getFloat64(right + i * 8, Endian.little), value);
      }
      expect(bytes.sublist(right + 40, offset + 2744), everyElement(0));
    }
  });

  Future<void> open(WidgetTester t, PreviewModel model, FakeControl control) =>
      t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WindowsOutputDialog(model: model, control: control),
          ),
        ),
      );

  Future<void> tap(WidgetTester t, String label) async {
    await t.ensureVisible(find.text(label));
    await t.tap(find.text(label));
    await t.pumpAndSettle();
  }

  testWidgets(
    'explicit output, snapshot, distinct bypass and stale selection',
    (t) async {
      final control = FakeControl();
      final model = PreviewModel()..edit('preset.apply', {'name': 'Bright'});
      final bytes = model.endpointPacket();
      await open(t, model, control);
      expect(control.calls, isEmpty);
      await tap(t, 'Find outputs');
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tap(t, 'Device B');
      model.edit('preset.apply', {'name': 'Flat'});
      await tap(t, 'Apply EQ');
      expect(control.calls.last, ['apply', 'Device B']);
      expect(control.bytes, bytes);
      await tap(t, 'Bypass');
      expect(control.calls.last, ['bypass', 'Device B']);
      expect(control.bytes, isNull);
      control.devices = '';
      await tap(t, 'Refresh outputs');
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(find.text('No active outputs found.'), findsOneWidget);
    },
  );

  testWidgets('restricted access, retry and in-flight protection', (t) async {
    final control = FakeControl()..error = const ControlError('Access denied');
    await open(t, PreviewModel(), control);
    await tap(t, 'Find outputs');
    expect(find.text('Access denied'), findsOneWidget);
    control.error = null;
    control.pending = Completer<String>();
    await t.tap(find.text('Find outputs'));
    await t.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      t.widget<TextButton>(find.widgetWithText(TextButton, 'Close')).onPressed,
      isNull,
    );
    control.pending!.complete('Device A\n');
    await t.pumpAndSettle();
    expect(find.text('Device A'), findsOneWidget);
    expect(find.text('Access denied'), findsNothing);
  });
}
