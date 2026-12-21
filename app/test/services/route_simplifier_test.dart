import 'package:bike_navigation/services/route_simplifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps short routes unchanged', () {
    final points = [(x: 0.0, y: 0.0), (x: 10.0, y: 10.0)];
    expect(simplifyRoute(points), points);
  });

  test('fits long routes and preserves endpoints and major bends', () {
    final points = [
      for (var i = 0; i <= 5000; i++)
        (x: i.toDouble(), y: (i < 2500 ? i : 5000 - i).toDouble())
    ];
    final result = simplifyRoute(points, limit: 100);
    expect(result.length, lessThanOrEqualTo(100));
    expect(result.first, points.first);
    expect(result.last, points.last);
    expect(result, contains(points[2500]));
  });
}
