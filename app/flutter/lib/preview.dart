import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'client.dart';
import 'preview_model.dart';

typedef _RenderNative = ffi.Int32 Function(
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<ffi.Double>,
  ffi.Int32,
  ffi.Int32,
  ffi.Double,
  ffi.Pointer<ffi.Float>,
);
typedef _Render = int Function(
  int,
  int,
  ffi.Pointer<ffi.Double>,
  int,
  int,
  double,
  ffi.Pointer<ffi.Float>,
);

class NativePreview {
  final _host = ffi.DynamicLibrary.executable();
  late final _coeff = _host
      .lookupFunction<
        ffi.Pointer<ffi.Double> Function(),
        ffi.Pointer<ffi.Double> Function()
      >('oma_coefficients')();
  late final _peaks = _host
      .lookupFunction<
        ffi.Pointer<ffi.Float> Function(),
        ffi.Pointer<ffi.Float> Function()
      >('oma_peaks')();
  late final poll = _host
      .lookupFunction<ffi.Int32 Function(ffi.Int32), int Function(int)>(
        'oma_poll',
      );
  late final done = _host
      .lookupFunction<ffi.Void Function(ffi.Int32), void Function(int)>(
        'oma_done',
      );
  late final _render = ffi.DynamicLibrary.open(
    '${File(Platform.resolvedExecutable).parent.path}/oma_preview.dll',
  ).lookupFunction<_RenderNative, _Render>('oma_render');
  Json measure(PreviewModel model) {
    final l = model.left, r = model.right, s = model.state;
    if (l.length > 170 ||
        r.length > 170 ||
        l.length % 5 != 0 ||
        r.length % 5 != 0)
      throw const FormatException('Invalid filter count.');
    final buffer = _coeff.asTypedList(340);
    buffer.setAll(0, l);
    buffer.setAll(l.length, r);
    final err = _render(
      s['device']['rate'],
      s['enabled'] && !s['ab'] ? 1 : 0,
      _coeff,
      l.length ~/ 5,
      r.length ~/ 5,
      model.gain,
      _peaks,
    );
    if (err != 0) throw FormatException('Preview failed ($err).');
    final values = _peaks.asTypedList(4);
    return {
      'peak_db': [values[0], values[1]],
      'input_db': [values[2], values[3]],
      'overload': values[0] >= 0 || values[1] >= 0,
    };
  }
}

class PreviewStore {
  PreviewStore(this.folder);
  final Directory folder;
  static const marker = 'OmaDSP.Windows.Preview.1';
  static const maxSize = 2097152;
  File get path => File('${folder.path}/omadsp-preview.json');
  String? _last;
  bool _trusted = false;
  String? read() {
    final type = FileSystemEntity.typeSync(path.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file || path.lengthSync() > maxSize)
      throw const FormatException('Not a preview settings file.');
    return path.readAsStringSync();
  }

  PreviewModel load() {
    _trusted = false;
    _last = read();
    if (_last == null) {
      _trusted = true;
      return PreviewModel();
    }
    final obj = jsonDecode(_last!);
    if (obj is! Json ||
        obj['format'] != marker ||
        obj['model'] is! Json ||
        obj.length != 2)
      throw const FormatException('Unknown settings version.');
    final model = PreviewModel(obj['model']);
    _trusted = true;
    return model;
  }

  void write(PreviewModel model) {
    // Allow recovery after the user has moved an unreadable file to safety.
    if (!_trusted && read() == null) {
      _trusted = true;
      _last = null;
    }
    if (!_trusted || read() != _last)
      throw const FormatException('Settings changed outside this preview.');
    final contents = jsonEncode({'format': marker, 'model': model.save()});
    if (utf8.encode(contents).length > maxSize)
      throw const FormatException('Preset library too large.');
    if (contents == _last) return;
    if (const bool.fromEnvironment('OMADSP_EFX')) {
      folder.createSync(recursive: true);
    }
    final temp = File('${path.path}.$pid.tmp')..createSync(exclusive: true);
    try {
      temp.writeAsStringSync(contents, flush: true);
      if (read() != _last)
        throw const FormatException('Settings changed externally.');
      temp.renameSync(path.path);
      _last = contents;
    } finally {
      if (temp.existsSync()) temp.deleteSync();
    }
  }
}

class PreviewClient extends DspClient {
  PreviewClient({this.store, this.native, this.selfTest = false}) {
    try {
      model = store?.load() ?? PreviewModel();
    } catch (_) {
      model = PreviewModel();
      storageIssue = true;
    }
    _sync();
  }
  final PreviewStore? store;
  final NativePreview? native;
  final bool selfTest;
  late final PreviewModel model;
  Timer? _ticker, _save;
  bool storageIssue = false;
  bool closing = false;
  bool failed = false;
  int samples = 0;
  void _sync() {
    state = {
      ...model.state,
      'route': 'preview',
      if (failed)
        'engine': 'failed'
      else if (samples == 0)
        'engine': 'starting',
    };
    curve = model.curve;
  }

  void start() {
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => tick());
    if (selfTest)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          tick();
          if (!model.state['ab'] || failed || samples == 0)
            throw StateError('tray bypass');
          final bypass = levels.value;
          if (bypass['peak_db'][0] != bypass['input_db'][0])
            throw StateError('bypass');
          edit('dsp.abHold', {'hold': false});
          for (final key in PreviewModel.devices.keys) {
            select(key);
            edit('preamp.set', {'db': -6.0, 'auto': false});
            tick();
            final m = levels.value;
            if (failed ||
                ((m['peak_db'][0] - m['input_db'][0]) + 6).abs() > .01)
              throw StateError('gain');
          }
          native!.done(0);
        } catch (_) {
          native!.done(92);
        }
      });
  }

  void tick() {
    final backend = native;
    if (backend == null) return;
    final cmd = backend.poll(
      (model.state['enabled'] ? 1 : 0) | (model.state['ab'] ? 2 : 0),
    );
    switch (cmd) {
      case 1:
        edit('dsp.toggle', {});
      case 2:
        edit('dsp.abHold', {'hold': !model.state['ab']});
      case 3:
      case 4:
        if (model.state['dirty']) {
          reject('Save or reset changes before stepping through presets.');
        } else {
          edit('preset.step', {'delta': cmd == 3 ? -1 : 1});
        }
      case 5:
        requestExit();
        return;
    }
    if (failed) return;
    try {
      levels.value = backend.measure(model);
      samples++;
      if (samples == 1) {
        _sync();
        notifyListeners();
      }
    } catch (_) {
      failed = true;
      _sync();
      levels.value = {};
      reject('Preview unavailable. Check oma_preview.dll and retry.');
    }
  }

  void retry() {
    failed = false;
    samples = 0;
    _sync();
    dismiss();
    tick();
  }

  void requestExit() {
    closing = true;
    retrySave();
  }

  void retrySave() {
    saveNow();
    notifyListeners();
    if (closing) native?.done(storageIssue ? 93 : 0);
  }

  void discardAndExit() {
    if (closing && storageIssue) native?.done(0);
  }

  void saveNow() {
    _save?.cancel();
    if (store == null) return;
    try {
      store!.write(model);
      storageIssue = false;
    } catch (_) {
      storageIssue = true;
    }
  }

  void _update(void Function() change) {
    try {
      change();
      rejection = null;
      _sync();
      _save?.cancel();
      if (store != null)
        _save = Timer(const Duration(milliseconds: 250), () {
          saveNow();
          notifyListeners();
        });
      notifyListeners();
    } on FormatException catch (e) {
      reject(e.message);
    }
  }

  void select(String key) => _update(() => model.select(key));
  @override
  void edit(String type, Json payload, {String? drag}) =>
      _update(() => model.edit(type, payload));
  @override
  void dispose() {
    _ticker?.cancel();
    _save?.cancel();
    super.dispose();
  }
}

PreviewClient windowsClient(List<String> args) {
  final test = args.contains('--self-test');
  final local = Platform.environment['LOCALAPPDATA'];
  final folder = const bool.fromEnvironment('OMADSP_EFX')
      ? (local == null || local.isEmpty ? null : Directory('$local/OmaDSP/W3'))
      : File(Platform.resolvedExecutable).parent;
  return PreviewClient(
    store: test || folder == null ? null : PreviewStore(folder),
    native: NativePreview(),
    selfTest: test,
  )..start();
}
