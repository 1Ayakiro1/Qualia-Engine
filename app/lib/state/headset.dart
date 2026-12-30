import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/native/engine_bindings.dart';
import '../core/runtime/headset_signal.dart';
import '../core/runtime/lsl_source.dart';
import '../core/runtime/runtime_events.dart';
import 'lsl_source.dart';

final headsetProvider = Provider<HeadsetSession>((ref) {
  final session = HeadsetSession(
    RuntimeEventHub.instance,
    ref.watch(lslSourceProvider),
  );
  ref.onDispose(session.dispose);
  return session;
});

enum HeadsetIssue { unavailable, open, lost, storage }

class HeadsetSession extends ChangeNotifier {
  HeadsetSession(this._events, this._lsl) {
    _lsl?.addListener(_sourceChanged);
  }
  static const demo = LslStreamDescriptor(
    name: 'EEG simulator',
    type: 'EEG',
    sourceId: 'simulator',
    channels: 8,
    nominalRate: 256,
    channelFormat: 'float32',
  );
  final RuntimeEventHub _events;
  final LslRuntimeSource? _lsl;
  final _packets = StreamController<HeadsetPacket>.broadcast(sync: true);
  Stream<HeadsetPacket> get packets => _packets.stream;
  StreamSubscription<RuntimeSignalBlock>? _subscription;
  HeadsetProcessor? _processor;
  Timer? _watchdog;
  bool _disposed = false;
  bool busy = false, searched = false, live = false;
  List<LslStreamDescriptor> streams = const [];
  LslStreamDescriptor? active;
  HeadsetIssue? issue;
  HeadsetProfile? get profile => _processor?.profile;
  Object? connection;
  final level = ValueNotifier<double?>(null);
  Stream<RuntimeSignalBlock> get preview =>
      _events.signals.where(_matchesSource);
  (double, double)? correction;
  int discontinuities = 0;
  bool get demoActive => identical(active, demo);
  bool get locked => _processor?.locked ?? false;
  bool get ready => live && locked && !busy;
  bool get canCalibrate => ready && active!.nominalRate >= 32;

  static bool supported(LslStreamDescriptor s) =>
      s.sourceId.isNotEmpty &&
      s.nominalRate.isFinite &&
      s.nominalRate > 0 &&
      s.channels > 0 &&
      s.channels <= 256;

  Future<void> discover() async {
    if (busy) return;
    busy = true;
    issue = null;
    notifyListeners();
    try {
      final path = _lsl?.path;
      if (path == null) throw StateError('No core');
      streams = await _discover(path);
    } catch (_) {
      streams = const [];
      issue = HeadsetIssue.unavailable;
    } finally {
      searched = true;
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  static Future<List<LslStreamDescriptor>> _discover(String path) =>
      Isolate.run(() {
        final bindings = CoreBindings.open(path);
        if (!bindings.lslAvailable) throw StateError('No liblsl');
        return bindings.discoverLsl();
      });

  String _key(LslStreamDescriptor source) {
    final id = jsonEncode([
      identical(source, demo),
      source.sourceId,
      source.channels,
      source.nominalRate,
      source.channelFormat,
    ]);
    return 'qualia.headset.v1.${sha256.convert(utf8.encode(id))}';
  }

  Future<void> connect(LslStreamDescriptor? source) async {
    if (busy || (source != null && !supported(source))) return;
    busy = true;
    issue = null;
    _clear();
    notifyListeners();
    try {
      await _lsl?.stop();
      if (_disposed || source == null) return;
      final simulated = identical(source, demo);
      var selected = HeadsetProfile.initial(source.channels, demo: simulated);
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_key(source));
        if (raw != null) {
          final saved = HeadsetProfile.fromJson(jsonDecode(raw) as Map);
          if (saved.labels.length == source.channels &&
              !(simulated && saved.sync)) {
            selected = saved;
          }
        }
      } catch (_) {
        issue = HeadsetIssue.storage;
      }
      if (_disposed) return;
      if (!simulated &&
          (await _lsl?.start(source) != true || _lsl?.active != source)) {
        issue = HeadsetIssue.open;
        return;
      }
      if (_disposed) return;
      active = source;
      connection = Object();
      _processor = HeadsetProcessor(selected, source.nominalRate);
      _events.useHeadsetDemo(simulated);
      _subscription = _events.signals.listen(_receive);
      _armWatchdog();
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> configure(HeadsetProfile value) async {
    final source = active;
    if (source == null ||
        source.channels != value.labels.length ||
        (demoActive && value.sync)) {
      return;
    }
    _processor = HeadsetProcessor(value, source.nominalRate);
    level.value = null;
    live = false;
    issue = null;
    discontinuities++;
    _armWatchdog();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!identical(value, profile)) return;
      if (!await prefs.setString(_key(source), jsonEncode(value.toJson()))) {
        throw StateError('Write failed');
      }
    } catch (_) {
      if (_disposed || !identical(value, profile)) return;
      issue = HeadsetIssue.storage;
      notifyListeners();
    }
  }

  void restartWindow() => _processor?.reset();

  void _armWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer(
      Duration(
        milliseconds: math.max(2000, (3000 / active!.nominalRate).ceil()),
      ),
      () {
        live = false;
        level.value = null;
        correction = null;
        issue = HeadsetIssue.lost;
        discontinuities++;
        restartWindow();
        notifyListeners();
      },
    );
  }

  bool _matchesSource(RuntimeSignalBlock block) {
    final source = active;
    return source != null &&
        source.sourceId == block.sourceId &&
        source.channels == block.channels &&
        source.nominalRate == block.sampleRate;
  }

  void _receive(RuntimeSignalBlock block) {
    final processor = _processor;
    if (processor == null || !_matchesSource(block)) return;
    final previous = (live, correction, discontinuities);
    final wasLocked = processor.locked;
    correction = block.correction;
    var changed = false;
    for (final packet in processor.process(block)) {
      if (processor.interrupted && !changed) discontinuities++;
      changed = true;
      live = true;
      level.value = packet.level;
      if (issue == HeadsetIssue.lost) issue = null;
      _packets.add(packet);
    }
    if (!changed &&
        processor.interrupted &&
        (live || wasLocked != processor.locked)) {
      discontinuities++;
      live = false;
      level.value = null;
      changed = true;
    }
    if (changed || wasLocked != processor.locked) {
      _armWatchdog();
    }
    if (previous != (live, correction, discontinuities) ||
        wasLocked != processor.locked) {
      notifyListeners();
    }
  }

  void _sourceChanged() {
    if (active != null && !demoActive && _lsl?.active == null) {
      _clear();
      issue = HeadsetIssue.lost;
      notifyListeners();
    }
  }

  void _clear() {
    _watchdog?.cancel();
    _subscription?.cancel();
    if (demoActive) _events.useHeadsetDemo(false);
    connection = null;
    active = null;
    _processor = null;
    correction = null;
    level.value = null;
    live = false;
    discontinuities++;
  }

  @override
  void dispose() {
    _disposed = true;
    _lsl?.removeListener(_sourceChanged);
    _clear();
    level.dispose();
    _packets.close();
    super.dispose();
  }
}
