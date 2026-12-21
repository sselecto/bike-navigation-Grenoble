typedef MapPoint = ({double x, double y});

double _segmentDistanceSquared(MapPoint p, MapPoint a, MapPoint b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final length = dx * dx + dy * dy;
  final t = length == 0
      ? 0.0
      : (((p.x - a.x) * dx + (p.y - a.y) * dy) / length).clamp(0.0, 1.0);
  final x = p.x - a.x - t * dx, y = p.y - a.y - t * dy;
  return x * x + y * y;
}

/// Preserve the shape and endpoints while fitting the device's route buffer.
List<MapPoint> simplifyRoute(List<MapPoint> points, {int limit = 1200}) {
  if (limit < 2) throw ArgumentError.value(limit);
  if (points.length <= limit) return points;
  List<MapPoint> simplify(double tolerance) {
    final keep = List<bool>.filled(points.length, false);
    keep[0] = keep[points.length - 1] = true;
    final stack = <(int, int)>[(0, points.length - 1)];
    final threshold = tolerance * tolerance;
    while (stack.isNotEmpty) {
      final (a, b) = stack.removeLast();
      var maxDistance = threshold, index = -1;
      for (var i = a + 1; i < b; i++) {
        final d = _segmentDistanceSquared(points[i], points[a], points[b]);
        if (d > maxDistance) {
          maxDistance = d;
          index = i;
        }
      }
      if (index >= 0) {
        keep[index] = true;
        stack.add((a, index));
        stack.add((index, b));
      }
    }
    return [
      for (var i = 0; i < points.length; i++)
        if (keep[i]) points[i]
    ];
  }

  var low = 0.0, high = 1.0;
  var result = simplify(high);
  while (result.length > limit) {
    low = high;
    high *= 2;
    result = simplify(high);
  }
  for (var i = 0; i < 12; i++) {
    final middle = (low + high) / 2;
    final candidate = simplify(middle);
    if (candidate.length > limit) {
      low = middle;
    } else {
      high = middle;
      result = candidate;
    }
  }
  return result;
}
