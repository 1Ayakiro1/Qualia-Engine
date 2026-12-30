import 'dart:math' as math;

import 'motor_trial.dart';
import 'runtime_events.dart';

class HeadsetProfile {
  HeadsetProfile({
    required List<String> labels,
    required Iterable<int> selected,
    this.gain = 1,
    this.averageReference = false,
    this.sync = false,
    this.toleranceMs = 5,
    this.offsetMs = 0,
    this.motor,
  }) : labels = List.unmodifiable(labels),
       selected = List.unmodifiable(selected.toSet().toList()..sort()) {
    if (labels.isEmpty ||
        labels.length > 256 ||
        labels.toSet().length != labels.length ||
        labels.any((s) => s.trim().isEmpty || s.length > 16) ||
        this.selected.isEmpty ||
        this.selected.first < 0 ||
        this.selected.last >= labels.length ||
        (averageReference && this.selected.length < 2) ||
        !gain.isFinite ||
        gain < .1 ||
        gain > 10 ||
        toleranceMs < 1 ||
        toleranceMs > 50 ||
        offsetMs.abs() > 250 ||
        motor?.usable == false) {
      throw const FormatException('Invalid headset profile');
    }
  }

  static const demoLabels = ['Fp1', 'Fp2', 'C3', 'C4', 'P3', 'P4', 'O1', 'O2'];
  factory HeadsetProfile.initial(int count, {bool demo = false}) =>
      HeadsetProfile(
        labels: demo ? demoLabels : List.generate(count, (i) => 'Ch${i + 1}'),
        selected: Iterable.generate(count),
      );
  final List<String> labels;
  final List<int> selected;
  final double gain;
  final bool averageReference, sync;
  final int toleranceMs, offsetMs;
  final MotorProfile? motor;
  List<String> get electrodes => [for (final i in selected) labels[i]];
  double referenceAt(List<double> samples, int base) {
    if (!averageReference) return 0;
    var sum = 0.0;
    for (final i in selected) {
      sum += samples[base + i];
    }
    return sum / selected.length;
  }

  HeadsetProfile withMotor(MotorProfile? value) => HeadsetProfile(
    labels: labels,
    selected: selected,
    gain: gain,
    averageReference: averageReference,
    sync: sync,
    toleranceMs: toleranceMs,
    offsetMs: offsetMs,
    motor: value,
  );
  Map<String, dynamic> toJson() => {
    'labels': labels,
    'selected': selected,
    'gain': gain,
    'averageReference': averageReference,
    'sync': sync,
    'toleranceMs': toleranceMs,
    'offsetMs': offsetMs,
    'motor': motor?.toJson(),
  };
  factory HeadsetProfile.fromJson(Map json) => HeadsetProfile(
    labels: List<String>.from(json['labels'] as List),
    selected: List<int>.from(json['selected'] as List),
    gain: (json['gain'] as num).toDouble(),
    averageReference: json['averageReference'] as bool,
    sync: json['sync'] as bool,
    toleranceMs: json['toleranceMs'] as int,
    offsetMs: json['offsetMs'] as int,
    motor: json['motor'] == null
        ? null
        : MotorProfile.fromJson(json['motor'] as Map),
  );
}

class HeadsetPacket {
  const HeadsetPacket(this.signal, this.level, this.power, this.movement);
  final Map<String, dynamic> signal;
  final double level;
  final double? power, movement;
}

/// Preserve frame order while batching the small inlet reads for process-v1.
/// Windows never straddle a source change, timestamp gap or lost clock lock.
class HeadsetProcessor {
  HeadsetProcessor(this.profile, this.rate)
    : _limit = (rate / 10).round().clamp(1, 4096 ~/ profile.selected.length),
      _second = math.max(1, rate.round()) {
    reset();
  }
  final HeadsetProfile profile;
  final double rate;
  final int _limit, _second;
  MuPower? _mu;
  int _frames = 0;
  double _energy = 0;
  List<double> _samples = [];
  double? _expected, _first, _offset, _uncertainty;
  bool interrupted = false;
  bool locked = true;

  void reset() {
    _samples = [];
    _frames = 0;
    _energy = 0;
    _expected = null;
    _mu = rate >= 32 ? MuPower(rate, profile.selected.length) : null;
  }

  Iterable<HeadsetPacket> process(RuntimeSignalBlock block) sync* {
    final stamp = block.timestampSeconds;
    final clock = block.correction;
    locked =
        !profile.sync ||
        (clock != null &&
            clock.$1.isFinite &&
            clock.$2 >= 0 &&
            clock.$2 * 1000 <= profile.toleranceMs);
    interrupted =
        !locked ||
        stamp == null ||
        !stamp.isFinite ||
        block.channels != profile.labels.length ||
        block.sampleRate != rate;
    if (interrupted) {
      reset();
      return;
    }
    if (_expected != null &&
        (stamp! - _expected!).abs() > math.max(.1, 2 / rate)) {
      reset();
      interrupted = true;
    }
    _expected = stamp! + block.frames / rate;
    final indices = profile.selected;
    for (var frame = 0; frame < block.frames; frame++) {
      if (_samples.isEmpty) {
        _first = stamp + frame / rate;
        _offset = profile.sync ? clock!.$1 : 0;
        _uncertainty = clock?.$2;
      }
      final base = frame * block.channels;
      final reference = profile.referenceAt(block.samples, base);
      for (var j = 0; j < indices.length; j++) {
        final value =
            (block.samples[base + indices[j]] - reference) * profile.gain;
        _samples.add(value);
        _energy += value * value;
        _mu?.add(j, value);
      }
      _frames++;
      final boundary = _frames == _second;
      if (_samples.length < _limit * indices.length && !boundary) continue;
      final power = boundary ? _mu?.finishSecond() : null;
      yield HeadsetPacket(
        {
          'samples': _samples,
          'sampleRate': rate,
          'channels': indices.length,
          'electrodes': profile.electrodes,
          'frames': _samples.length ~/ indices.length,
          'timestamp': _first! + _offset! + profile.offsetMs / 1000,
          'sourceTimestamp': _first,
          'clock': profile.sync ? 'lsl-local' : 'source',
          if (_uncertainty != null) 'uncertainty': _uncertainty,
        },
        math.sqrt(_energy / _samples.length),
        power,
        power == null ? null : profile.motor?.score(power),
      );
      _samples = [];
      _energy = 0;
      if (boundary) _frames = 0;
    }
  }
}
