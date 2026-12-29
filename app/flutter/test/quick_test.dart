import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omadsp_desktop/main.dart';

import 'desktop_test.dart' show Recorder, display, snapshot;

Future<void> ctrl(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(key);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('quick view shares the session and restores the editor', (
    t,
  ) async {
    final c = Recorder()..state = snapshot();
    await display(t, c);
    await ctrl(t, LogicalKeyboardKey.keyK);
    expect(find.text('Full equalizer'), findsOneWidget);
    expect(find.text('Warm V'), findsOneWidget);
    await ctrl(t, LogicalKeyboardKey.keyB);
    await ctrl(t, LogicalKeyboardKey.keyP);
    await ctrl(t, LogicalKeyboardKey.arrowDown);
    expect(c.sent, [
      {
        'type': 'dsp.abHold',
        'payload': {'hold': true},
      },
      {'type': 'dsp.toggle', 'payload': {}},
      {
        'type': 'preamp.set',
        'payload': {'delta': -.5},
      },
    ]);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Frequency response'), findsOneWidget);
    await ctrl(t, LogicalKeyboardKey.arrowUp);
    expect(c.sent.last['payload'], {'delta': .5});
  });
  testWidgets('compact startup and shortcuts do not cross dialogs', (t) async {
    await t.binding.setSurfaceSize(const Size(464, 660));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final c = Recorder()..state = snapshot();
    await t.pumpWidget(Studio(c, compact: true));
    await t.pumpAndSettle();
    expect(find.text('Studio Headphones'), findsOneWidget);
    await t.tap(find.byTooltip('Keyboard shortcuts'));
    await t.pumpAndSettle();
    expect(find.text('While OmaDSP has focus'), findsOneWidget);
    await ctrl(t, LogicalKeyboardKey.keyP);
    expect(c.sent, isEmpty);
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    await t.tap(find.text('Full equalizer'));
    await t.pumpAndSettle();
    expect(find.text('Equalizer'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('quick view reflects disconnect and reconnect', (t) async {
    final c = Recorder()..state = snapshot();
    await display(t, c);
    await t.tap(find.byTooltip('Quick controls (Ctrl+K)'));
    await t.pumpAndSettle();
    c.state = null;
    c.problem = 'Disconnected';
    c.dismiss();
    await t.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    c.accept({'v': 1, 'event': 'state.changed', 'payload': snapshot()});
    await t.pumpAndSettle();
    expect(find.text('Full equalizer'), findsOneWidget);
  });
}
