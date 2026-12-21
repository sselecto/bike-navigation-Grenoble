import 'dart:math';

/// GPS distance accumulated during navigation, including detours.
class TripOdometer {
  double totalMeters;
  double tripMeters = 0;
  final Stopwatch _clock = Stopwatch();
  ({double lat, double lon, double accuracy, DateTime time})? _anchor;

  TripOdometer({this.totalMeters = 0});

  bool get running => _clock.isRunning;
  int get elapsedSeconds => _clock.elapsed.inSeconds;

  void start() {
    tripMeters = 0;
    _anchor = null;
    _clock
      ..reset()
      ..start();
  }

  void finish() {
    _clock.stop();
    _anchor = null;
  }

  void record({
    required double lat,
    required double lon,
    required double accuracy,
    required double speed,
    required DateTime time,
  }) {
    if (!running ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 90 ||
        lon.abs() > 180 ||
        !accuracy.isFinite ||
        accuracy <= 0 ||
        accuracy > 35) {
      return;
    }
    final point = (lat: lat, lon: lon, accuracy: accuracy, time: time);
    final old = _anchor;
    if (old == null) {
      _anchor = point;
      return;
    }
    final seconds = time.difference(old.time).inMilliseconds / 1000;
    if (seconds <= 0) return;
    if (seconds > 120 || (speed.isFinite && speed >= 0 && speed < 0.6)) {
      _anchor = point;
      return;
    }
    final distance = _distance(old.lat, old.lon, lat, lon);
    // Ignore GPS jitter and implausible jumps.
    if (distance > 25 * seconds + max(accuracy, old.accuracy)) {
      _anchor = point;
      return;
    }
    if (distance < max(4.0, min(12.0, (accuracy + old.accuracy) / 4))) {
      return;
    }
    tripMeters += distance;
    totalMeters += distance;
    _anchor = point;
  }

  static double _distance(double a, double b, double c, double d) {
    const rad = pi / 180;
    final h = pow(sin((c - a) * rad / 2), 2) +
        cos(a * rad) * cos(c * rad) * pow(sin((d - b) * rad / 2), 2);
    return 12710000 * asin(sqrt(h.clamp(0.0, 1.0)));
  }
}
