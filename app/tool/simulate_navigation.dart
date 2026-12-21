import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bike_navigation/services/ble_protocol.dart';
import 'package:bike_navigation/services/route_tracker.dart';
import 'package:bike_navigation/services/trip_odometer.dart';

typedef Point = ({double x, double y});

double length(Point a, Point b) => sqrt(pow(b.x - a.x, 2) + pow(b.y - a.y, 2));

List<Point> sample(List<Point> vertices) {
  final points = <Point>[vertices.first];
  for (var i = 1; i < vertices.length; i++) {
    final a = vertices[i - 1], b = vertices[i];
    final count = (length(a, b) / 10).ceil();
    for (var j = 1; j <= count; j++) {
      final t = j / count;
      points.add((x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t));
    }
  }
  return points;
}

RouteTracker trackerFor(List<Point> route) {
  var distance = 0.0;
  final boundaries = <double>[];
  for (var i = 1; i < route.length; i++) {
    distance += length(route[i - 1], route[i]);
    boundaries.add(distance);
  }
  return RouteTracker(route, stepBoundariesM: boundaries);
}

List<Map<String, Object?>> simulate(bool detour) {
  var route = <Point>[
    (x: 0, y: 0),
    (x: 100, y: 0),
    (x: 100, y: 100),
    (x: 200, y: 100)
  ];
  var tracker = trackerFor(route);
  final travelled = detour
      ? [
          ...sample([(x: 0, y: 0), (x: 60, y: 0), (x: 60, y: -60)]),
          ...sample([
            (x: 60, y: -60),
            (x: 100, y: -60),
            (x: 100, y: 100),
            (x: 200, y: 100)
          ]).skip(1),
        ]
      : sample(route);
  final odometer = TripOdometer();
  odometer.start();
  final frames = <Map<String, Object?>>[];
  var recalculated = false, spoken = -1;
  for (var i = 0; i < travelled.length; i++) {
    final p = travelled[i];
    const rad = pi / 180;
    final lat = originLat + p.y / (earthRadiusM * rad);
    final lon = originLon + p.x / (earthRadiusM * rad * cos(originLat * rad));
    odometer.record(
        lat: lat,
        lon: lon,
        accuracy: 5,
        speed: 5,
        time: DateTime.utc(2026, 1, 1).add(Duration(seconds: i * 2)));
    var progress = tracker.update(p.x, p.y);
    var event = '';
    if (progress.offRoute && !recalculated) {
      recalculated = true;
      route = [p, (x: 100, y: -60), (x: 100, y: 100), (x: 200, y: 100)];
      tracker = trackerFor(route);
      progress = tracker.update(p.x, p.y);
      spoken = -1;
      event = 'Nouveau trajet calculé';
    }
    final step = progress.currentStepIndex;
    var code = 1;
    var distance = progress.remainingDistanceM;
    if (step + 2 < route.length) {
      final a = route[step], b = route[step + 1], c = route[step + 2];
      final cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
      code = cross > 0 ? 2 : 5;
      distance = progress.distanceToNextStepM;
      if (distance <= 30 && spoken != step + 1) {
        spoken = step + 1;
        event = code == 2 ? 'Tourner à gauche' : 'Tourner à droite';
      }
    }
    final packet = buildTelemetry(
        xMeters: p.x,
        yMeters: p.y,
        headingDeg: 90,
        mode: progress.arrived ? modeArrived : modeNav,
        turnCode: code,
        turnDistance: distance.round());
    if (packet.length != 15 || packet[0] != 1) {
      throw StateError('Paquet invalide');
    }
    if (progress.arrived) event = 'Arrivée';
    frames.add({
      'x': p.x,
      'y': p.y,
      'seconds': i * 2,
      'trip': odometer.tripMeters.round(),
      'remaining': progress.remainingDistanceM.round(),
      'distance': distance.round(),
      'code': code,
      'event': event,
      'arrived': progress.arrived,
      'route': [
        for (final v in route) [v.x, v.y]
      ],
    });
    if (progress.arrived) break;
  }
  odometer.finish();
  if (frames.last['arrived'] != true || recalculated != detour) {
    throw StateError('Simulation incomplète');
  }
  return frames;
}

void main() {
  final data = {'normal': simulate(false), 'detour': simulate(true)};
  final template =
      File('tool/navigation_simulation.template.html').readAsStringSync();
  File('../docs/navigation-simulation.html').writeAsStringSync(
      template.replaceFirst('/* SIMULATION_DATA */', jsonEncode(data)));
  for (final entry in data.entries) {
    stdout.writeln('${entry.key} : ${entry.value.length} positions, '
        '${entry.value.last['trip']} m, arrivée confirmée.');
  }
}
