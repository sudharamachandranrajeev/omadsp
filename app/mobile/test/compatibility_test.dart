import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile/main.dart';
import 'package:mobile/presets.dart';

class SessionFixture {
  final state = <String, dynamic>{
    'running': true,
    'enabled': true,
    'active': 1,
    'sessions': 1,
    'gains': builtIns['Flat'],
    'error': null,
  };
  int polls = 0;
  String? saved;
  bool disconnected = false;
  Completer<Map<String, dynamic>>? delayed;
  final commands = <String>[];

  Future<void> open(WidgetTester t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      commands.add(call.method);
      switch (call.method) {
        case 'load':
          return saved;
        case 'save':
          saved = call.arguments['json'];
          return null;
        case 'status':
          polls++;
          if (disconnected) throw PlatformException(code: 'unavailable');
          if (delayed != null) return delayed!.future;
        case 'apply':
          state.addAll(Map<String, dynamic>.from(call.arguments));
        case 'start':
          state['running'] = true;
        case 'stop':
          state['running'] = false;
        default:
          throw StateError(call.method);
      }
      return {...state};
    });
    await t.pumpWidget(const Mobile());
    await t.pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'background pauses status polling and resume observes an external stop',
    (t) async {
      final f = SessionFixture();
      await f.open(t);
      expect(find.text('EQ active'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final before = f.polls;
      f.state.addAll({'running': false, 'active': 0, 'sessions': 0});
      await t.pump(const Duration(minutes: 5));
      expect(f.polls, before);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(f.polls, before + 1);
      expect(find.text('Stopped'), findsOneWidget);
      expect(f.commands, isNot(contains('start')));
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'blocked service, waiting, interruption and reconnection are distinct',
    (t) async {
      final f = SessionFixture();
      f.state.addAll({
        'running': false,
        'active': 0,
        'sessions': 0,
        'error': 'Background listening blocked',
      });
      await f.open(t);
      expect(find.text('Background listening blocked'), findsOneWidget);
      f.state['error'] = null;
      await t.tap(find.text('Start listening'));
      await t.pumpAndSettle();
      expect(find.text('Waiting for player'), findsOneWidget);
      for (final (sessions, active, title) in [
        (1, 1, 'EQ active'),
        (1, 0, 'No compatible EQ'),
        (0, 0, 'Waiting for player'),
        (2, 1, 'EQ active'),
      ]) {
        f.state.addAll({'active': active, 'sessions': sessions});
        await t.pump(const Duration(seconds: 2));
        await t.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('1 of 2 sessions processing'), findsOneWidget);
      expect(f.commands.where((v) => v == 'start'), hasLength(1));
      expect(f.commands, isNot(contains('apply')));
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('late status cannot undo bypass or create overlapping polls', (
    t,
  ) async {
    final f = SessionFixture();
    await f.open(t);
    final stale = {...f.state};
    f.delayed = Completer<Map<String, dynamic>>();
    await t.pump(const Duration(seconds: 2));
    final before = f.polls;
    await t.pump(const Duration(seconds: 10));
    expect(f.polls, before);
    f.state['active'] = 0;
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    f.delayed!.complete(stale);
    f.delayed = null;
    await t.pumpAndSettle();
    expect(find.text('Bypassed'), findsOneWidget);
    expect(f.commands.where((v) => v == 'apply'), hasLength(1));
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'channel failure clears active claim and retry reads without starting',
    (t) async {
      final f = SessionFixture();
      await f.open(t);
      f.disconnected = true;
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(find.text('EQ active'), findsNothing);
      expect(find.text('Session unavailable'), findsOneWidget);
      f.disconnected = false;
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(find.text('EQ active'), findsOneWidget);
      expect(f.commands.toSet(), {'load', 'status'});
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'recreation restores named profile and bypass without replaying writes',
    (t) async {
      final f = SessionFixture();
      await f.open(t);
      await t.tap(find.text('Vocal'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Train');
      await t.tap(find.text('Save').last);
      await t.pumpAndSettle();
      f.state['active'] = 0;
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      f.commands.clear();
      await f.open(t);
      expect(f.commands, ['load', 'status']);
      expect(
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Train')).selected,
        isTrue,
      );
      expect(find.text('Bypassed'), findsOneWidget);
      expect(t.widget<Slider>(find.byType(Slider).first).value, -2);
      await t.pumpWidget(const SizedBox());
    },
  );
}
