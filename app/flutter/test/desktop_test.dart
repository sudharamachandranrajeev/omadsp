import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omadsp_desktop/main.dart';
import 'package:omadsp_desktop/client.dart';

Json snapshot() => jsonDecode(File('test/snapshot.json').readAsStringSync());

class Recorder extends DspClient {
  final sent = <Json>[];
  @override
  void edit(String type, Json payload, {String? drag}) {
    sent.add({'type': type, 'payload': payload});
  }
}

Future<void> display(WidgetTester t, DspClient c, {double width = 1240}) async {
  await t.binding.setSurfaceSize(Size(width, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(Studio(c));
  await t.pumpAndSettle();
}

void main() {
  test('Distinct desktop ID and binary coexist with the original CLI', () {
    final file = File('linux/CMakeLists.txt').readAsStringSync();
    expect(
      file,
      contains(
        'set(APPLICATION_ID "io.github.sudharamachandranrajeev.omadsp.desktop")',
      ),
    );
    expect(file, contains('set(BINARY_NAME "omadsp-desktop")'));
    expect(file, isNot(contains('set(BINARY_NAME "omadsp")')));
  });
  testWidgets('offline start does not fake audio', (t) async {
    final c = Recorder()..problem = 'Cannot reach omadspd';
    await display(t, c);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
  });
  testWidgets('meters, power, bypass and sound controls send the v1 commands', (
    t,
  ) async {
    final c = Recorder()..state = snapshot();
    await display(t, c);
    expect(find.text('Studio Headphones'), findsOneWidget);
    expect(find.byType(Slider), findsNWidgets(15));
    c.accept({
      'v': 1,
      'event': 'meter',
      'payload': {
        'peak_db': [-4.2, -7.0],
        'overload': true,
      },
    });
    await t.pump();
    expect(find.text('OVERLOAD'), findsOneWidget);
    expect(find.text('-4.2'), findsOneWidget);
    await t.tap(find.byType(Switch).first);
    await t.tap(find.text('A/B bypass'));
    await t.tap(find.byType(Switch).last);
    expect(c.sent.map((m) => m['type']), [
      'dsp.setEnabled',
      'dsp.abHold',
      'preamp.set',
    ]);
    expect(c.sent.first['payload'], {'enabled': false});
    final controls = t.widgetList<Slider>(find.byType(Slider)).toList();
    for (final slider in [controls[2], ...controls.skip(10)]) {
      slider.onChanged!(-1);
    }
    expect(c.sent[3]['payload'], {'index': 2, 'g': -1.0});
    expect(c.sent.skip(4).map((m) => m['type']), [
      'preamp.set',
      'tone.set',
      'tone.set',
      'limiter.set',
      'limiter.set',
    ]);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('preset load, save and reset confirmation', (t) async {
    final c = Recorder()..state = snapshot();
    await display(t, c);
    await t.tap(find.text('Warm V'));
    await t.pumpAndSettle();
    await t.tap(
      find.ancestor(
        of: find.text('Flat'),
        matching: find.byType(CheckedPopupMenuItem<String>),
      ),
    );
    await t.pumpAndSettle();
    expect(c.sent.last, {
      'type': 'preset.apply',
      'payload': {'name': 'Flat'},
    });
    await t.tap(find.text('Save as'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Evening');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(c.sent.last, {
      'type': 'preset.save',
      'payload': {'name': 'Evening'},
    });
    await t.tap(find.text('Reset'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(c.sent, hasLength(2));
  });
  testWidgets('parametric editing and channel-specific response', (t) async {
    final s = snapshot();
    s['working']['eq']['mode'] = 'parametric';
    final c = Recorder()..state = s;
    c.accept({
      'v': 1,
      'event': 'curve.updated',
      'payload': {
        'freqs': [20, 1000, 20000],
        'left': [0, 6, 0],
        'right': [0, 0, 0],
        'rate': 48000,
      },
    });
    await display(t, c);
    expect(find.text('Both channels'), findsOneWidget);
    await t.tap(find.text('Add band'));
    expect(c.sent.last['type'], 'band.add');
    final updated = snapshot();
    updated['working']['eq']['mode'] = 'parametric';
    updated['working']['parametric'].add({
      'type': 'peak',
      'ch': 'both',
      'f': 1000,
      'g': 0,
      'q': 1,
      'on': true,
    });
    c.accept({'v': 1, 'event': 'state.changed', 'payload': updated});
    await t.pumpAndSettle();
    await t.tap(find.text('Remove band'));
    expect(c.sent.last, {
      'type': 'band.remove',
      'payload': {'index': 1},
    });
    await t.tap(find.text('Graphic'));
    await t.pumpAndSettle();
    expect(c.sent.last['payload'], {'mode': 'graphic'});
  });
  testWidgets('reset cannot affect a different mode after a remote edit', (
    t,
  ) async {
    final c = Recorder()..state = snapshot();
    await display(t, c);
    await t.tap(find.text('Reset'));
    await t.pumpAndSettle();
    final updated = snapshot();
    updated['working']['eq']['mode'] = 'parametric';
    c.accept({'v': 1, 'event': 'state.changed', 'payload': updated});
    await t.pumpAndSettle();
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(c.sent, isEmpty);
    expect(find.textContaining('Settings changed'), findsOneWidget);
  });
  testWidgets(
    'built-in names cannot be overwritten, even with different case',
    (t) async {
      final c = Recorder()..state = snapshot();
      await display(t, c);
      await t.tap(find.text('Save as'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'FLAT');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(c.sent, isEmpty);
      expect(find.textContaining('already in use'), findsOneWidget);
    },
  );
  testWidgets('only the current writable preset can be replaced', (t) async {
    final s = snapshot();
    s['presets'].add({'name': 'Evening', 'builtin': false, 'locked': false});
    s['preset'] = 'Evening';
    final c = Recorder()..state = s;
    await display(t, c);
    await t.tap(find.text('Save as'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Evening');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(c.sent, isEmpty);
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(c.sent.single['type'], 'preset.save');
  });
  for (final n in [5, 32]) {
    testWidgets('narrow window with $n bands', (t) async {
      final s = snapshot();
      s['working']['eq']['bands'] = n;
      s['working']['eq']['gains'] = List.filled(n, 0);
      final c = Recorder()..state = s;
      await display(t, c, width: 430);
      expect(find.byType(Slider, skipOffstage: false), findsNWidgets(n + 5));
      expect(t.takeException(), isNull);
    });
  }
  test(
    'Unix socket reconnect, event ordering, errors, coalescing and no replay',
    () async {
      final dir = await Directory.systemTemp.createTemp('oma-ui-');
      final path = '${dir.path}/control';
      final server = await ServerSocket.bind(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      final sockets = StreamIterator(server);
      final client = DspClient(path: path);
      addTearDown(() async {
        client.dispose();
        await sockets.cancel();
        await server.close();
        await dir.delete(recursive: true);
      });
      Future<void> session(bool first) async {
        final accepted = sockets.moveNext();
        await client.connect();
        expect(await accepted, isTrue);
        final peer = sockets.current;
        final stream = StreamIterator(
          peer
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter()),
        );
        Future<Json> next() async {
          expect(
            await stream.moveNext().timeout(const Duration(seconds: 3)),
            isTrue,
          );
          return jsonDecode(stream.current);
        }

        void reply(Json body) => peer.writeln(jsonEncode({'v': 1, ...body}));
        final get = await next(), meter = await next();
        expect(get['type'], 'state.get');
        expect(meter['payload'], {'level': 'full'});
        final observed = Completer<void>(),
            rejected = Completer<void>(),
            lost = Completer<void>();
        void watch() {
          if (client.state != null && !observed.isCompleted)
            observed.complete();
          if (client.rejection != null && !rejected.isCompleted)
            rejected.complete();
          if (client.problem != null && !lost.isCompleted) lost.complete();
        }

        client.addListener(watch);
        reply({'event': 'state.changed', 'payload': snapshot()});
        reply({'id': meter['id'], 'ok': true});
        reply({'id': get['id'], 'ok': true, 'payload': snapshot()});
        await observed.future.timeout(const Duration(seconds: 3));
        if (first) {
          client.edit('band.set', {'index': 0, 'g': 2}, drag: 'g0');
          client.edit('band.set', {'index': 0, 'g': 4}, drag: 'g0');
          client.edit('preset.apply', {'name': 'Flat'});
          final drag = await next();
          expect(drag['payload']['g'], 4);
          final apply = await next();
          expect(apply['type'], 'preset.apply');
          reply({'id': drag['id'], 'ok': true});
          reply({
            'id': apply['id'],
            'ok': false,
            'error': {'message': 'Locked'},
          });
          await rejected.future.timeout(const Duration(seconds: 3));
          expect(client.rejection, 'Locked');
        } else {
          client.edit('band.add', {
            'band': {'f': 1000},
          });
          expect(client.busy, isTrue);
          client.edit('band.remove', {'index': 0});
          final add = await next();
          expect(add['type'], 'band.add');
          final settled = Completer<void>();
          void complete() {
            if (!client.busy && !settled.isCompleted) settled.complete();
          }

          client.addListener(complete);
          reply({'id': add['id'], 'ok': true});
          await settled.future.timeout(const Duration(seconds: 3));
          client.removeListener(complete);
          client.edit('eq.reset', {});
          expect((await next())['type'], 'eq.reset');
        }
        await peer.close();
        await lost.future.timeout(const Duration(seconds: 3));
        expect(client.state, isNull);
        client.removeListener(watch);
        await stream.cancel();
        peer.destroy();
      }

      await session(true);
      await session(false);
    },
  );
}
