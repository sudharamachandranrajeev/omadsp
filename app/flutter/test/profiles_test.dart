import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'desktop_test.dart' show Recorder, snapshot, display;

Future<Recorder> open(
  WidgetTester t, {
  bool available = true,
  bool dirty = false,
}) async {
  final s = snapshot()
    ..addAll({
      'profile': null,
      'route': 'linked',
      'effects_available': available,
      'dirty': dirty,
    });
  s['working'].addAll({
    'stereo': {'balance': 0, 'width': 1, 'mono': false},
    'crossfeed': {'mode': 'off'},
    'spatial': {'mode': 'off'},
    'reverb': {'wet': 0},
    'compressor': {'on': false, 'threshold_db': -18, 'ratio': 3},
    'leveler': {'on': false, 'target_lufs': -18},
  });
  final c = Recorder()..state = s;
  await display(t, c, width: 480);
  await t.tap(find.text('Profiles & effects'));
  await t.pumpAndSettle();
  return c;
}

void main() {
  testWidgets('a curve rate is never presented as the device rate', (t) async {
    final c = Recorder()
      ..state = (snapshot()..['device'] = null)
      ..curve = {
        'rate': 48000,
        'freqs': [20, 20000],
        'left': [0, 0],
      };
    await display(t, c);
    expect(find.textContaining('kHz'), findsNothing);
  });
  testWidgets('remember a saved preset, unavailable effects stay hidden', (
    t,
  ) async {
    final c = await open(t, available: false);
    expect(find.text('Edit effects'), findsNothing);
    await t.tap(find.text('Remember Warm V'));
    expect(c.sent.single, {
      'type': 'profile.assign',
      'payload': {'preset': 'Warm V', 'key': 'test'},
    });
  });
  testWidgets('import without discarding edits', (t) async {
    final c = await open(t, dirty: true);
    await t.tap(find.text('Import'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Studio');
    await t.enterText(find.byType(TextField).last, 'Preamp: -3 dB');
    await t.pumpAndSettle();
    await t.tap(find.text('Save preset'));
    await t.pumpAndSettle();
    expect(c.sent.single, {
      'type': 'preset.import',
      'payload': {'name': 'Studio', 'text': 'Preamp: -3 dB'},
    });
  });
  for (final changed in [true, false]) {
    testWidgets('effects edit with device change = $changed', (t) async {
      final c = await open(t);
      await t.tap(find.text('Edit effects'));
      await t.pumpAndSettle();
      await t.tap(find.text('Mono'));
      await t.pumpAndSettle();
      expect(c.sent, isEmpty);
      if (changed) c.state!['device']['key'] = 'other';
      await t.tap(find.text('Apply effects'));
      await t.pumpAndSettle();
      if (changed) {
        expect(c.sent, isEmpty);
        expect(c.rejection, isNotNull);
      } else {
        expect(c.sent.single, {
          'type': 'effects.set',
          'payload': {
            'stereo': {'mono': true},
          },
        });
      }
    });
  }
}
