import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omadsp_desktop/main.dart';
import 'package:omadsp_desktop/preview.dart';
import 'package:omadsp_desktop/windows_output.dart';

import 'desktop_test.dart' show display;

class Host extends Fake implements NativePreview {
  final codes = <int>[];
  @override
  void Function(int) get done => codes.add;
}

void main() {
  late Directory dir;
  late PreviewStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('w2-test-');
    store = PreviewStore(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));
  test('restart restores edits and refuses a changed file', () {
    final model = store.load()..edit('dsp.toggle', {});
    store.write(model);
    expect(PreviewStore(dir).load().state['enabled'], false);
    store.path.writeAsStringSync('external');
    expect(() => store.write(model), throwsFormatException);
    expect(store.path.readAsStringSync(), 'external');
    expect(store.load, throwsFormatException);
  });
  test('foreign or linked settings stay intact', () {
    final other = File('${dir.path}/other')..writeAsStringSync('{}');
    store.path.writeAsStringSync('{}');
    expect(store.load, throwsFormatException);
    if (!Platform.isWindows) {
      store.path.deleteSync();
      Link(store.path.path).createSync(other.path);
      expect(store.load, throwsFormatException);
    }
    expect(other.readAsStringSync(), '{}');
  });
  test('unknown settings require explicit discard or a safe retry', () {
    store.path.writeAsStringSync('unreadable');
    final host = Host();
    final c = PreviewClient(store: store, native: host);
    c.requestExit();
    expect(host.codes, [93]);
    c.discardAndExit();
    expect(host.codes, [93, 0]);
    expect(store.path.readAsStringSync(), 'unreadable');
    c.dispose();
    final next = PreviewClient(store: store);
    store.path.renameSync('${dir.path}/backup');
    next.retrySave();
    expect(next.storageIssue, false);
    expect(store.load().state['enabled'], true);
    next.dispose();
  });
  for (final compact in [true, false]) {
    testWidgets('save failure requires a choice, compact=$compact', (t) async {
      final host = Host();
      final c = PreviewClient(store: store, native: host);
      final busy = File('${store.path.path}.$pid.tmp')
        ..writeAsStringSync('busy');
      await t.binding.setSurfaceSize(const Size(464, 520));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(Studio(c, compact: compact));
      c.edit('dsp.toggle', {});
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      expect(find.text('Retry save'), findsOneWidget);
      expect(find.text('Discard changes and exit'), findsNothing);
      c.requestExit();
      await t.pumpAndSettle();
      expect(host.codes, [93]);
      expect(find.text('Discard changes and exit'), findsOneWidget);
      expect(busy.readAsStringSync(), 'busy');
      busy.deleteSync();
      await t.tap(find.text('Retry save'));
      await t.pump();
      expect(host.codes, [93, 0]);
      expect(store.load().state['enabled'], false);
    });
  }
  testWidgets('diagnostics wait for a successful measurement', (t) async {
    final c = PreviewClient();
    await display(t, c);
    await t.tap(find.byTooltip('Switch simulated output'));
    await t.pumpAndSettle();
    expect(
      find.text(
        hasWindowsControl
            ? 'Use Windows output to apply EQ'
            : 'Physical outputs unavailable',
      ),
      findsOneWidget,
    );
    await t.tap(find.textContaining('96.0 kHz').last);
    await t.pumpAndSettle();
    expect(c.state!['device']['rate'], 96000);
    await t.tap(find.text('Diagnostics'));
    await t.pumpAndSettle();
    expect(find.text('No measurements'), findsOneWidget);
    expect(find.text('Processing test samples'), findsNothing);
  });
}
