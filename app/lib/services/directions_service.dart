import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'recent_places_service.dart';

/// Decodes the standard Google encoded-polyline format, retained for
/// compatibility with existing route data and tests.
List<LatLng> decodePolyline(String encoded) {
  final points = <LatLng>[];
  var index = 0, lat = 0, lng = 0;
  while (index < encoded.length) {
    int read() {
      var result = 0;
      var shift = 0;
      late int byte;
      do {
        byte = encoded.codeUnitAt(index++) - 63;
        result |= (byte & 0x1f) << shift;
        shift += 5;
      } while (byte >= 0x20);
      return (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    }

    lat += read();
    lng += read();
    points.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return points;
}

String cleanInstruction(String instruction) {
  final clean = instruction
      .replaceAll(RegExp(r'<div.*?>'), '. ')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .trim();
  if (clean.isEmpty || clean.endsWith('.')) return clean;
  return '$clean.';
}

class DirectionsStep {
  final LatLng startLocation;
  final LatLng endLocation;
  final List<LatLng> polylinePoints;
  final double distanceMeters;
  final String instruction;
  final int turnCode;

  const DirectionsStep(
      {required this.startLocation,
      required this.endLocation,
      required this.polylinePoints,
      required this.distanceMeters,
      required this.instruction,
      this.turnCode = 0});
}

class DirectionsRoute {
  final String modeId;
  final String modeLabel;
  final List<DirectionsStep> steps;
  final List<LatLng> polylinePoints;
  final double totalDistanceMeters;
  final double totalDurationSeconds;

  const DirectionsRoute(
      {this.modeId = '',
      this.modeLabel = 'Itinéraire vélo',
      required this.steps,
      required this.polylinePoints,
      required this.totalDistanceMeters,
      required this.totalDurationSeconds});

  List<double> get stepBoundariesMeters {
    var cumulative = 0.0;
    return steps.map((s) {
      cumulative += s.distanceMeters;
      return cumulative;
    }).toList();
  }
}

class DirectionsMode {
  final String id;
  final String label;
  final String profile;
  final Map<String, String> parameters;

  const DirectionsMode(this.id, this.label, this.profile,
      {this.parameters = const {}});
}

/// Recherche OpenStreetMap et calculs de trajet BRouter, sans clé ni compte.
class DirectionsService {
  static const _userAgent = 'BikeNavigationGrenoble/1.0';
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<String, List<SelectedPlace>> _searchCache = {};
  String? lastSearchError;

  static const routeModes = <DirectionsMode>[
    DirectionsMode('fast', 'Rapide', 'fastbike-lowtraffic'),
    DirectionsMode('quiet', 'Évite les grands axes', 'fastbike-verylowtraffic'),
    DirectionsMode('cycle_routes', 'Véloroutes balisées', 'trekking',
        parameters: {'profile:stick_to_cycleroutes': '1'}),
    DirectionsMode('no_steps', 'Sans escaliers', 'trekking-nosteps'),
    DirectionsMode('trekking', 'Parcours tranquille', 'trekking'),
  ];

  Future<void> _respectRateLimit() async {
    final wait =
        const Duration(seconds: 1) - DateTime.now().difference(_lastRequest);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    _lastRequest = DateTime.now();
  }

  Future<List<SelectedPlace>> searchPlaces(String input) async {
    final query = input.trim();
    if (query.length < 2) return [];
    final key = query.toLowerCase();
    if (_searchCache.containsKey(key)) {
      lastSearchError = null;
      return _searchCache[key]!;
    }
    lastSearchError = null;
    await _respectRateLimit();
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'format': 'jsonv2',
      'q': query,
      'countrycodes': 'fr',
      'limit': '6',
      'addressdetails': '0',
      'accept-language': 'fr',
    });
    try {
      final response = await http.get(uri, headers: {
        'User-Agent': _userAgent,
        'Accept-Language': 'fr'
      }).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        debugPrint('[DirectionsService] search HTTP ${response.statusCode}');
        lastSearchError =
            'Le service de recherche ne répond pas pour le moment.';
        return [];
      }
      final rows = jsonDecode(response.body) as List<dynamic>;
      final results = rows
          .map((row) => SelectedPlace(
                description:
                    (row['display_name'] as String?) ?? 'Lieu sans nom',
                lat: double.parse(row['lat'] as String),
                lng: double.parse(row['lon'] as String),
              ))
          .toList();
      _searchCache[key] = results;
      return results;
    } catch (e) {
      debugPrint('[DirectionsService] search failed: $e');
      lastSearchError =
          'Connexion impossible au service de recherche. Vérifiez Internet puis réessayez.';
      return [];
    }
  }

  Future<List<DirectionsRoute>> fetchRoutes(
      {required LatLng origin, required LatLng destination}) async {
    final routes = <DirectionsRoute>[];
    for (final mode in routeModes) {
      final route = await _fetchRouteForMode(origin, destination, mode);
      if (route != null) routes.add(route);
    }
    return routes;
  }

  Future<DirectionsRoute?> fetchRoute(
      {required LatLng origin,
      required LatLng destination,
      required String modeId}) async {
    final mode = routeModes.firstWhere(
      (candidate) => candidate.id == modeId,
      orElse: () => routeModes.first,
    );
    return _fetchRouteForMode(origin, destination, mode);
  }

  Future<DirectionsRoute?> _fetchRouteForMode(
      LatLng origin, LatLng destination, DirectionsMode mode) async {
    await _respectRateLimit();
    final uri = Uri.https('brouter.de', '/brouter', {
      'lonlats': '${origin.longitude},${origin.latitude}|'
          '${destination.longitude},${destination.latitude}',
      'profile': mode.profile,
      'alternativeidx': '0',
      'format': 'geojson',
      'timode': '1',
      ...mode.parameters,
    });
    try {
      final response = await http.get(uri, headers: {
        'User-Agent': _userAgent
      }).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        debugPrint(
            '[DirectionsService] ${mode.id} route HTTP ${response.statusCode}');
        return null;
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final features = data['features'] as List<dynamic>?;
      if (features == null || features.isEmpty) return null;
      return _parseBRouterRoute(features.first as Map<String, dynamic>, mode);
    } catch (e) {
      debugPrint('[DirectionsService] ${mode.id} route failed: $e');
      return null;
    }
  }

  DirectionsRoute? _parseBRouterRoute(
      Map<String, dynamic> feature, DirectionsMode mode) {
    final properties = feature['properties'] as Map<String, dynamic>? ?? {};
    final points = _geoPoints(feature['geometry']);
    if (points.length < 2) return null;

    final rawHints = properties['voicehints'] as List<dynamic>? ?? [];
    final hints = <int, List<dynamic>>{};
    for (final rawHint in rawHints) {
      if (rawHint is! List || rawHint.length < 5) continue;
      final index = (rawHint[0] as num).toInt().clamp(0, points.length - 1);
      hints[index] = rawHint;
    }

    final startIndices = <int>{0, ...hints.keys, points.length - 1}.toList()
      ..sort();
    final steps = <DirectionsStep>[];
    var cumulative = 0.0;
    final cumulativeDistances = <double>[0];
    for (var i = 1; i < points.length; i++) {
      cumulative +=
          const Distance().as(LengthUnit.Meter, points[i - 1], points[i]);
      cumulativeDistances.add(cumulative);
    }

    for (var i = 0; i < startIndices.length - 1; i++) {
      final startIndex = startIndices[i];
      final endIndex = startIndices[i + 1];
      if (endIndex <= startIndex) continue;
      final hint = hints[startIndex];
      final code = hint == null ? 0 : (hint[1] as num).toInt();
      final exit = hint == null ? 0 : (hint[2] as num).toInt();
      final stepPoints = points.sublist(startIndex, endIndex + 1);
      steps.add(DirectionsStep(
        startLocation: points[startIndex],
        endLocation: points[endIndex],
        polylinePoints: stepPoints,
        distanceMeters:
            cumulativeDistances[endIndex] - cumulativeDistances[startIndex],
        instruction: _brouterInstruction(code, exit),
        turnCode: code,
      ));
    }
    if (steps.isEmpty) {
      steps.add(DirectionsStep(
        startLocation: points.first,
        endLocation: points.last,
        polylinePoints: points,
        distanceMeters: cumulativeDistances.last,
        instruction: 'Suivre l’itinéraire vélo.',
      ));
    }
    return DirectionsRoute(
        modeId: mode.id,
        modeLabel: mode.label,
        steps: steps,
        polylinePoints: points,
        totalDistanceMeters: double.tryParse('${properties['track-length']}') ??
            cumulativeDistances.last,
        totalDurationSeconds:
            double.tryParse('${properties['total-time']}') ?? 0);
  }

  List<LatLng> _geoPoints(dynamic geometry) {
    final coords =
        geometry is Map<String, dynamic> ? geometry['coordinates'] : null;
    if (coords is! List) return [];
    return coords
        .whereType<List>()
        .where((p) => p.length >= 2)
        .map((p) => LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()))
        .toList();
  }

  String _brouterInstruction(int code, int exit) {
    switch (code) {
      case 1:
        return 'Continuer tout droit.';
      case 2:
        return 'Tourner à gauche.';
      case 3:
        return 'Tourner légèrement à gauche.';
      case 4:
        return 'Tourner franchement à gauche.';
      case 5:
        return 'Tourner à droite.';
      case 6:
        return 'Tourner légèrement à droite.';
      case 7:
        return 'Tourner franchement à droite.';
      case 8:
        return 'Rester à gauche.';
      case 9:
        return 'Rester à droite.';
      case 10:
      case 15:
        return 'Faire demi-tour.';
      case 11:
        return 'Faire demi-tour à droite.';
      case 13:
        return exit > 0
            ? 'Au rond-point, prendre la $exitᵉ sortie.'
            : 'Au rond-point, continuer.';
      case 14:
        return 'Au rond-point, prendre la sortie à gauche.';
      case 17:
        return 'Prendre la sortie à gauche.';
      case 18:
        return 'Prendre la sortie à droite.';
      case 16:
        return 'Continuer tout droit.';
      case 100:
        return 'Vous êtes arrivé à destination.';
      default:
        return 'Continuer tout droit.';
    }
  }
}
