import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

typedef Json = Map<String, dynamic>;

/// A UI connection, never the owner of the audio host or its persistent state.
class DspClient extends ChangeNotifier {
  DspClient({String? path})
    : path =
          path ??
          Platform.environment['OMADSP_SOCKET'] ??
          (Platform.environment['XDG_RUNTIME_DIR'] == null
              ? null
              : '${Platform.environment['XDG_RUNTIME_DIR']}/omadsp/omadsp.sock');
  final String? path;
  Json? state, curve;
  final levels = ValueNotifier<Json>({});
  String? problem, rejection;
  Socket? _socket;
  int _generation = 0, _id = 0;
  bool _closed = false;
  Timer? _retry, _batch, _meterExpiry;
  final _waiting = <int, Timer>{};
  final _queue = <String, void Function()>{};
  int? _structure;
  bool get busy => _structure != null;
  static const structural = {
    'eq.setLayout',
    'eq.setMode',
    'eq.reset',
    'band.add',
    'band.remove',
    'preset.apply',
    'preset.save',
    'preset.import',
    'profile.assign',
    'profile.clear',
    'effects.set',
  };

  // Ignore metering and host notifications when checking a user decision.
  String get revision => jsonEncode([
    _generation,
    state?['preset'],
    state?['dirty'],
    state?['working'],
    state?['presets'],
    state?['device']?['key'],
    state?['route'],
    state?['profile'],
  ]);
  bool current(String expected) {
    if (_closed || state == null) return false;
    if (expected != revision || _queue.isNotEmpty || _waiting.isNotEmpty) {
      reject(
        'Settings changed or are still updating. Check the controls and try again.',
      );
      return false;
    }
    return true;
  }

  void reject(String text) {
    rejection = text;
    notifyListeners();
  }

  Future<void> connect() async {
    if (_closed) return;
    final generation = ++_generation;
    _clear();
    problem = null;
    notifyListeners();
    if (path == null || path!.isEmpty) {
      problem = 'No runtime directory. Set OMADSP_SOCKET or XDG_RUNTIME_DIR.';
      notifyListeners();
      return;
    }
    try {
      final socket = await Socket.connect(
        InternetAddress(path!, type: InternetAddressType.unix),
        0,
        timeout: const Duration(seconds: 3),
      );
      if (_closed || generation != _generation) {
        socket.destroy();
        return;
      }
      _socket = socket;
      void failed([Object? error]) => _lost(generation);
      socket.done.catchError((Object error) {
        failed(error);
      });
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (_closed || _generation != generation) return;
              try {
                accept(jsonDecode(line) as Json);
              } catch (_) {
                _lost(
                  generation,
                  'Invalid response from omadspd. Check the daemon version.',
                );
              }
            },
            onDone: failed,
            onError: failed,
            cancelOnError: true,
          );
      _send('state.get', {});
      _send('meter.subscribe', {'level': 'full'});
    } catch (_) {
      _lost(generation);
    }
  }

  void _lost(int generation, [String? message]) {
    if (_closed || generation != _generation) return;
    ++_generation;
    _clear();
    problem =
        message ??
        'Cannot reach omadspd. Start the daemon in your Linux session.';
    notifyListeners();
    if (!_closed) _retry = Timer(const Duration(seconds: 3), connect);
  }

  void _clear() {
    _retry?.cancel();
    _batch?.cancel();
    _meterExpiry?.cancel();
    _queue.clear();
    for (final t in _waiting.values) {
      t.cancel();
    }
    _waiting.clear();
    _structure = null;
    _socket?.destroy();
    _socket = null;
    state = null;
    curve = null;
    rejection = null;
    levels.value = {};
  }

  @visibleForTesting
  void accept(Json msg) {
    if (msg['v'] != 1) throw const FormatException();
    final payload = msg['payload'];
    final id = msg['id'];
    if (id != null) {
      _waiting.remove(id)?.cancel();
      if (id == _structure) {
        _structure = null;
        notifyListeners();
      }
      if (msg['ok'] != true) {
        rejection =
            msg['error']?['message'] ?? 'The daemon rejected the request.';
        if (state == null) {
          _lost(_generation, rejection);
          return;
        }
        notifyListeners();
        return;
      }
    }
    switch (msg['event']) {
      case 'meter':
        levels.value = payload as Json;
        _meterExpiry?.cancel();
        _meterExpiry = Timer(const Duration(seconds: 1), () {
          levels.value = {};
        });
        return;
      case 'overload':
        levels.value = {...levels.value, 'overload': payload['on']};
        return;
      case 'curve.updated':
        curve = payload as Json;
      case 'state.changed':
        state = payload as Json;
      default:
        if (payload is Json && payload['working'] is Json) {
          state = payload;
        } else {
          return;
        }
    }
    notifyListeners();
  }

  void dismiss() {
    rejection = null;
    notifyListeners();
  }

  void _send(String type, Json payload) {
    final socket = _socket;
    if (socket == null) return;
    final id = ++_id, generation = _generation;
    final line = utf8.encode(
      '${jsonEncode({'v': 1, 'id': id, 'type': type, 'payload': payload})}\n',
    );
    if (line.length > 65536) {
      reject('This request exceeds the 64 KiB limit. Choose a smaller preset.');
      return;
    }
    if (structural.contains(type)) {
      _structure = id;
      notifyListeners();
    }
    _waiting[id] = Timer(
      const Duration(seconds: 5),
      () => _lost(generation, 'Daemon timed out. Reconnecting…'),
    );
    socket.add(line);
  }

  void flush() {
    _batch?.cancel();
    final work = _queue.values.toList();
    _queue.clear();
    for (final f in work) {
      f();
    }
  }

  /// Coalesce drags independently. Discrete edits are ordering barriers.
  void edit(String type, Json payload, {String? drag}) {
    if (state == null || busy) return;
    if (drag == null) {
      flush();
      _send(type, payload);
      return;
    }
    _queue[drag] = () => _send(type, payload);
    if (_batch?.isActive != true)
      _batch = Timer(const Duration(milliseconds: 50), flush);
  }

  @override
  void dispose() {
    _closed = true;
    ++_generation;
    flush();
    _clear();
    levels.dispose();
    super.dispose();
  }
}
