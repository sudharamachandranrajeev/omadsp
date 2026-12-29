import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile/main.dart';
import 'package:mobile/presets.dart';

void main() {
  test('built-in curves match the Rust source', () {
    final file = File(
      Platform.environment['OMADSP_RUST_MODEL'] ??
          '../../crates/omadsp-core/src/model.rs',
    );
    final matches = RegExp(r'graphic\("([^"]+)", \[([^\]]+)\]\)')
        .allMatches(file.readAsStringSync());
    expect(matches.length, 4);
    for (final match in matches) {
      expect(
        builtIns[match[1]],
        match[2]!.split(',').map(double.parse).toList(),
      );
    }
  });
  test('mobile ID is distinct from the desktop and shell', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    const id = 'io.github.sudharamachandranrajeev.omadsp.mobile';
    expect(gradle, contains('applicationId = "$id"'));
    expect(
      {
        id,
        'io.github.sudharamachandranrajeev.omadsp.desktop',
        'io.github.sudharamachandranrajeev.omadsp',
      }.length,
      3,
    );
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest, isNot(contains('RECORD_AUDIO')));
    expect(manifest, isNot(contains('INTERNET')));
    expect(manifest, contains('BIND_QUICK_SETTINGS_TILE'));
  });
  test(
    'portable graphic preset survives restart and keeps independent gains',
    () {
      final g = [...builtIns['Warm V']!];
      final lib = Library()..add('Desk', g);
      g[0] = 0;
      final restored = Library(lib.serialize());
      expect(restored.profiles['Desk'], builtIns['Warm V']);
      expect(() => restored.add('desk', g), throwsFormatException);
      expect(() => restored.add(' FLAT ', g), throwsFormatException);
      expect(() => Library('{"version":2}'), throwsFormatException);
    },
  );
  test(
    'invalid gains, non-neutral effects and parametric curves are rejected',
    () {
      final data = preset('Desk', builtIns['Vocal']!);
      for (final patch in [
        {'schema': 2},
        {
          'eq': {'mode': 'parametric'},
        },
        {
          'tone': {
            'bass': {'db': 2},
          },
        },
        {
          'preamp': {'auto': false},
        },
        {
          'eq': {'gains': List.filled(10, 16)},
        },
        {
          'eq': {
            'gains': [1],
          },
        },
        {'unknown': 1},
      ]) {
        expect(
          () => parsePreset(jsonEncode({...data, ...patch})),
          throwsFormatException,
        );
      }
      expect(() => levels(List.filled(10, double.nan)), throwsFormatException);
      expect(
        parsePreset(jsonEncode({...data, ...defaults})).$2,
        builtIns['Vocal'],
      );
    },
  );
  testWidgets('import is explicit and unreadable storage blocks writes', (
    t,
  ) async {
    String? saved;
    var writes = 0;
    final state = {
      'running': true,
      'enabled': true,
      'active': 1,
      'sessions': 1,
      'gains': builtIns['Flat'],
    };
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'load') return saved;
      if (call.method == 'save') {
        writes++;
        saved = call.arguments['json'];
        return null;
      }
      if (call.method == 'apply') state['gains'] = call.arguments['gains'];
      return state;
    });
    await t.pumpWidget(const Mobile());
    await t.pumpAndSettle();
    expect(find.text('EQ active'), findsOneWidget);
    await t.tap(find.text('Import'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byType(TextField),
      jsonEncode(preset('Car', builtIns['Warm V']!)),
    );
    await t.tap(find.text('Import').last);
    await t.pumpAndSettle();
    expect(writes, 1);
    expect(state['gains'], builtIns['Flat']);
    await t.tap(find.text('Car'));
    await t.pumpAndSettle();
    expect(state['gains'], builtIns['Warm V']);
    expect(writes, 2);
    await t.pumpWidget(const SizedBox());
    saved = 'unreadable';
    await t.pumpWidget(const Mobile());
    await t.pumpAndSettle();
    expect(find.textContaining('Stored data is protected'), findsOneWidget);
    await t.tap(find.text('Bright'));
    await t.pumpAndSettle();
    expect(writes, 2);
    expect(saved, 'unreadable');
    await t.pumpWidget(const SizedBox());
  });
  for (final width in [320.0, 412.0, 800.0]) {
    testWidgets('start, profile, bypass, save, stop at $width', (t) async {
      final calls = <String>[];
      String? saved;
      var failOnce = true;
      final state = <String, dynamic>{
        'running': false,
        'active': 0,
        'sessions': 0,
        'enabled': true,
        'gains': builtIns['Flat'],
        'error': null,
      };
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        switch (call.method) {
          case 'load':
            return saved;
          case 'save':
            if (failOnce) {
              failOnce = false;
              throw PlatformException(code: 'storage');
            }
            saved = call.arguments['json'];
            return null;
          case 'start':
            state['running'] = true;
          case 'stop':
            state['running'] = false;
          case 'apply':
            state.addAll(Map<String, dynamic>.from(call.arguments));
        }
        return state;
      });
      await t.binding.setSurfaceSize(Size(width, 740));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(const Mobile());
      await t.pumpAndSettle();
      expect(calls, ['load', 'status']);
      await t.tap(find.text('Start listening'));
      await t.pumpAndSettle();
      expect(find.text('Waiting for player'), findsOneWidget);
      await t.tap(find.text('Vocal'));
      await t.pumpAndSettle();
      expect(state['gains'], builtIns['Vocal']);
      expect(
        find.textContaining('selection could not be saved'),
        findsOneWidget,
      );
      await t.tap(find.text('Vocal'));
      await t.pumpAndSettle();
      expect(Library(saved).selected, 'Vocal');
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(find.text('Bypassed'), findsOneWidget);
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Kitchen');
      await t.tap(find.text('Save').last);
      await t.pumpAndSettle();
      expect(Library(saved).profiles['Kitchen'], builtIns['Vocal']);
      expect(Library(saved).selected, 'Kitchen');
      expect(
        t
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Kitchen'))
            .selected,
        true,
      );
      await t.tap(find.text('Stop listening'));
      await t.pumpAndSettle();
      expect(state['running'], false);
      await t.drag(find.byType(ListView), const Offset(0, -670));
      await t.pumpAndSettle();
      expect(find.text('16k').hitTestable(), findsOneWidget);
      await t.tap(find.byType(Slider).last);
      await t.pumpAndSettle();
      expect((state['gains'] as List).last, 0);
      await t.pumpWidget(const SizedBox());
    });
  }
}
