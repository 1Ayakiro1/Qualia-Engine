import 'dart:math' as math;

/// One feature per second: log mean power across the selected channels in a
/// 10 Hz biquad bandpass (Q = 2.5, approximately 8–12 Hz). State spans chunks.
class MuPower {
  MuPower(double rate, int channels)
    : _z1 = List.filled(channels, 0.0),
      _z2 = List.filled(channels, 0.0) {
    final omega = 2 * math.pi * 10 / rate;
    final alpha = math.sin(omega) / 5;
    _b = alpha / (1 + alpha);
    _a1 = -2 * math.cos(omega) / (1 + alpha);
    _a2 = (1 - alpha) / (1 + alpha);
  }
  final List<double> _z1, _z2;
  late final double _b, _a1, _a2;
  double _power = 0;
  int _count = 0;

  void add(int channel, double value) {
    final x = _b * value;
    final y = x + _z1[channel];
    _z1[channel] = _z2[channel] - _a1 * y;
    _z2[channel] = -x - _a2 * y;
    _power += y * y;
    _count++;
  }

  double finishSecond() {
    final result = math.log(math.max(1e-24, _power / _count));
    _power = 0;
    _count = 0;
    return result;
  }
}

class MotorProfile {
  const MotorProfile(this.rest, this.imagery, this.correct, this.left);
  final double rest, imagery;
  final int correct;
  final bool left;

  // Reject a flat trace and models at or below chance on held-out pairs.
  bool get usable =>
      rest.isFinite &&
      imagery.isFinite &&
      (rest - imagery).abs() >= .05 &&
      correct > MotorTrial.pairs &&
      correct <= MotorTrial.pairs * 2;

  double score(double power) =>
      ((power - rest) / (imagery - rest)).clamp(0.0, 1.0);
  Map<String, dynamic> toJson() => {
    'rest': rest,
    'imagery': imagery,
    'correct': correct,
    'left': left,
  };
  factory MotorProfile.fromJson(Map json) => MotorProfile(
    (json['rest'] as num).toDouble(),
    (json['imagery'] as num).toDouble(),
    json['correct'] as int,
    json['left'] as bool,
  );
}

class MotorTrial {
  MotorTrial({required this.left});
  static const pairs = 4;
  static const phaseSeconds = 4;
  static const duration = 2 * pairs * phaseSeconds;
  final bool left;
  final _phases = <double>[];
  int elapsed = 0;
  double _sum = 0;
  bool get imagining => (elapsed ~/ phaseSeconds).isOdd;
  int get remaining => phaseSeconds - elapsed % phaseSeconds;
  bool get complete => elapsed == duration;

  MotorProfile? addSecond(double power) {
    if (complete) throw StateError('Trial already completed');
    // Give the participant a second to react to each cue.
    if (elapsed % phaseSeconds != 0) _sum += power;
    elapsed++;
    if (elapsed % phaseSeconds == 0) {
      _phases.add(_sum / (phaseSeconds - 1));
      _sum = 0;
    }
    if (!complete) return null;
    double centroid(int offset, [int? exclude]) {
      var total = 0.0;
      for (var i = 0; i < pairs; i++) {
        if (i != exclude) total += _phases[2 * i + offset];
      }
      return total / (exclude == null ? pairs : pairs - 1);
    }

    var correct = 0;
    for (var i = 0; i < pairs; i++) {
      final rest = centroid(0, i), motion = centroid(1, i);
      final a = _phases[i * 2], b = _phases[i * 2 + 1];
      if ((a - rest).abs() < (a - motion).abs()) correct++;
      if ((b - motion).abs() < (b - rest).abs()) correct++;
    }
    return MotorProfile(centroid(0), centroid(1), correct, left);
  }
}
