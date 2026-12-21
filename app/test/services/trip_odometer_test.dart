import 'package:bike_navigation/services/trip_odometer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accumulates across trips and ignores stationary GPS jitter', () {
    final odometer = TripOdometer(totalMeters: 1000);
    final start = DateTime(2026, 1, 1);
    void point(double lat, int seconds, double speed, [double accuracy = 5]) {
      odometer.record(
          lat: lat,
          lon: 5.7,
          accuracy: accuracy,
          speed: speed,
          time: start.add(Duration(seconds: seconds)));
    }

    odometer.start();
    point(45.0, 0, 3);
    point(45.00001, 1, 0);
    point(45.00011, 6, 3);
    expect(odometer.tripMeters, closeTo(11.12, 0.3));
    odometer.finish();
    final total = odometer.totalMeters;
    point(45.001, 12, 3);
    expect(odometer.totalMeters, total);
    odometer.start();
    expect(odometer.tripMeters, 0);
    point(45.0, 20, 3);
    point(45.00011, 26, 3);
    expect(odometer.totalMeters, closeTo(total + 12.2, 0.3));
  });

  test('rejects inaccurate fixes and impossible jumps', () {
    final odometer = TripOdometer()..start();
    final time = DateTime(2026);
    odometer.record(lat: 45, lon: 5, accuracy: 80, speed: 3, time: time);
    odometer.record(lat: 45, lon: 5, accuracy: 5, speed: 3, time: time);
    odometer.record(
        lat: 46,
        lon: 5,
        accuracy: 5,
        speed: 3,
        time: time.add(const Duration(seconds: 1)));
    expect(odometer.totalMeters, 0);
  });
}
