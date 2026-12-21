import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../notifiers/notifier.dart';
import '../services/ble_protocol.dart';
import '../services/directions_service.dart';
import '../services/offline_map_data.dart';
import '../services/recent_places_service.dart';
import '../widgets/ble_status_badge.dart';
import '../widgets/offline_map_view.dart';
import 'navigating_page.dart';
import 'search_page.dart';

// Matches the route line's orange (see offline_map_view.dart's _routeOrange).
const Color _pinColor = Color(0xFFFF9811);
const double _pinIconSize = 40.0;

String _formatDistance(double meters) => meters >= 1000
    ? '${(meters / 1000).toStringAsFixed(1)} km'
    : '${meters.round()} m';

String _formatDuration(double seconds) {
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final remaining = minutes % 60;
  return remaining == 0 ? '$hours h' : '$hours h $remaining min';
}

// The public router returns a route using its bicycle profile.
// The cycling profile supplies the route's duration estimate. This fallback
// remains for any direct route options that may be added later.
const double _fallbackCyclingSpeedMps = 15000 / 3600; // ~15 km/h

double _cyclingSpeedMps(
    List<DirectionsRoute> routeOptions, List<bool> isCycling) {
  final i = isCycling.indexOf(true);
  if (i < 0 ||
      i >= routeOptions.length ||
      routeOptions[i].totalDurationSeconds <= 0) {
    return _fallbackCyclingSpeedMps;
  }
  return routeOptions[i].totalDistanceMeters /
      routeOptions[i].totalDurationSeconds;
}

double _displayDurationSeconds(
        DirectionsRoute route, bool cycling, double cyclingSpeedMps) =>
    cycling
        ? route.totalDurationSeconds
        : route.totalDistanceMeters / cyclingSpeedMps;

/// The app's home screen: a full-screen, freely pannable map (the same
/// offline map data/style the wearable renders) with a destination search
/// search-pin-directions flow layered on top. Replaces the old
/// text-form home page + separate route-preview page.
class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  late final Future<OfflineMapData> _mapDataFuture;
  final _controller =
      MapViewController(centerX: 0, centerY: 0, metersPerPixel: 2.0);
  bool _hasCenteredOnUser = false;

  @override
  void initState() {
    super.initState();
    _mapDataFuture = OfflineMapData.load();
  }

  Future<void> _openSearch() async {
    final place = await Navigator.push<SelectedPlace>(
        context, MaterialPageRoute(builder: (_) => const SearchPage()));
    if (place == null || !mounted) return;
    final notifier = context.read<Notifier>();
    final ok = await notifier.fetchPreviewRoute(place);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Aucun itinéraire trouvé vers cette destination.')),
      );
      return;
    }
    _fitToRoute(notifier);
  }

  Future<void> _openSettings() => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Consumer<Notifier>(
              builder: (context, notifier, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Image.asset('assets/branding/navigation_velo_mark.png',
                        width: 42, height: 42),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text('Réglages de l’écran du vélo',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w600)),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  const Text(
                      'Choisis le délai avant extinction automatique. Pendant un trajet, l’écran reste allumé. Le toucher le rallume.'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [5, 10, 15, 20, 30, 40].map((seconds) {
                      final selected = notifier.screenTimeoutSeconds == seconds;
                      return ChoiceChip(
                        label: Text('$seconds s'),
                        selected: selected,
                        onSelected: (_) =>
                            notifier.setScreenTimeoutSeconds(seconds),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    notifier.bleConnected
                        ? 'Réglage envoyé à l’écran.'
                        : 'Le réglage sera envoyé à la prochaine connexion Bluetooth.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const Divider(height: 24),
                  Text(
                    'Notifications sur l’écran du vélo',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Android demande un accès aux notifications. L’application transmet uniquement les aperçus des SMS et de WhatsApp, sans les enregistrer.',
                  ),
                  const SizedBox(height: 6),
                  FilledButton.tonalIcon(
                    onPressed: notifier.openNotificationAccessSettings,
                    icon: Icon(notifier.notificationAccessGranted
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_outlined),
                    label: Text(notifier.notificationAccessGranted
                        ? 'Accès aux notifications activé'
                        : 'Autoriser les notifications'),
                  ),
                  Text(
                    notifier.notificationAccessGranted
                        ? 'Les aperçus s’affichent brièvement si Bluetooth est connecté.'
                        : 'Active « Navigation vélo » dans les accès aux notifications Android.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Future<void> _start(Notifier notifier) async {
    await notifier.startNavigation();
    if (!mounted) return;
    Navigator.push(
        context, MaterialPageRoute(builder: (_) => const NavigatingPage()));
  }

  void _fitToRoute(Notifier notifier) {
    final user = notifier.userLocation;
    final dest = notifier.selectedDestinationLatLng;
    if (user == null || dest == null) return;

    final a = projectLatLon(user.latitude, user.longitude);
    final b = projectLatLon(dest.latitude, dest.longitude);
    final size = MediaQuery.sizeOf(context);
    final spanXM = (b.x - a.x).abs();
    final spanYM = (b.y - a.y).abs();
    // Leave headroom around the two points (0.6 of the viewport actually
    // used) and around the bottom card, rather than filling edge-to-edge.
    final mpp = max(spanXM / (size.width * 0.6), spanYM / (size.height * 0.4))
        .clamp(5.0, 2000.0);
    _controller.setView(
        centerX: (a.x + b.x) / 2,
        centerY: (a.y + b.y) / 2,
        metersPerPixel: mpp);
  }

  void _maybeCenterOnUser(Notifier notifier) {
    if (_hasCenteredOnUser) return;
    final user = notifier.userLocation;
    if (user == null) return;
    _hasCenteredOnUser = true;
    final local = projectLatLon(user.latitude, user.longitude);
    _controller.setView(centerX: local.x, centerY: local.y);
  }

  @override
  Widget build(BuildContext context) {
    final notifier = context.watch<Notifier>();
    _maybeCenterOnUser(notifier);

    final markers = <MapMarker>[];
    final user = notifier.userLocation;
    if (user != null) {
      final local = projectLatLon(user.latitude, user.longitude);
      markers.add(MapMarker(x: local.x, y: local.y));
    }

    final routeOptions = notifier.routeOptions;
    final routes = <MapRoute>[
      for (var i = 0; i < routeOptions.length; i++)
        MapRoute(
          points: routeOptions[i]
              .polylinePoints
              .map((p) => projectLatLon(p.latitude, p.longitude))
              .toList(),
          selected: i == notifier.selectedRouteOptionIndex,
        ),
    ];

    return Scaffold(
      body: FutureBuilder<OfflineMapData>(
        future: _mapDataFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
                child:
                    Text('Impossible de charger la carte : ${snapshot.error}'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return Stack(
            children: [
              OfflineMapView(
                  data: snapshot.data!,
                  controller: _controller,
                  markers: markers,
                  routes: routes),
              if (notifier.selectedDestinationLatLng != null)
                _buildDestinationPin(notifier),
              _buildTopBar(notifier),
              if (routeOptions.isNotEmpty)
                _buildRouteBadges(routeOptions, notifier),
              if (notifier.destinationName.isNotEmpty)
                _buildBottomCard(notifier),
              if (notifier.destinationName.isEmpty)
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Align(
                    alignment: Alignment.bottomRight,
                    child: _buildAttribution(),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildDestinationPin(Notifier notifier) {
    final dest = notifier.selectedDestinationLatLng;
    if (dest == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final size = MediaQuery.sizeOf(context);
        final local = projectLatLon(dest.latitude, dest.longitude);
        final screenX = size.width / 2 +
            (local.x - _controller.centerX) / _controller.metersPerPixel;
        final screenY = size.height / 2 -
            (local.y - _controller.centerY) / _controller.metersPerPixel;
        // location_on's glyph point sits at the bottom-center of its bounding
        // box, so that's what should land on the actual coordinate.
        return Positioned(
          left: screenX - _pinIconSize / 2,
          top: screenY - _pinIconSize,
          child: const Icon(
            Icons.location_on,
            color: _pinColor,
            size: _pinIconSize,
            shadows: [
              Shadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2))
            ],
          ),
        );
      },
    );
  }

  Widget _buildAttribution() => DefaultTextStyle(
        style: TextStyle(
          fontSize: 9,
          color: Colors.black87,
          shadows: [
            Shadow(
              color: Colors.white.withValues(alpha: 0.9),
              blurRadius: 3,
            ),
          ],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          InkWell(
            onTap: () => launchUrl(
              Uri.parse('https://www.openstreetmap.org/copyright'),
              mode: LaunchMode.externalApplication,
            ),
            child: const Text('© OpenStreetMap'),
          ),
          const Text(' · '),
          InkWell(
            onTap: () => launchUrl(
              Uri.parse('https://brouter.de/brouter-web/'),
              mode: LaunchMode.externalApplication,
            ),
            child: const Text('Routage BRouter'),
          ),
        ]),
      );

  Widget _buildTopBar(Notifier notifier) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Material(
                  elevation: 3,
                  borderRadius: BorderRadius.circular(28),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(28),
                    onTap: _openSearch,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
                      child: Row(
                        children: [
                          const Icon(Icons.search),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              notifier.destinationName.isEmpty
                                  ? 'Rechercher une destination'
                                  : notifier.destinationName,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: notifier.destinationName.isEmpty
                                      ? Colors.grey.shade600
                                      : null),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              BleStatusBadge(
                  status: notifier.bleStatus,
                  onRetry: notifier.retryBleConnection),
              const SizedBox(width: 4),
              Material(
                color: Colors.white,
                elevation: 3,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Réglages',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: _openSettings,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRouteBadges(
      List<DirectionsRoute> routeOptions, Notifier notifier) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final size = MediaQuery.sizeOf(context);
        final index = notifier.selectedRouteOptionIndex;
        final points = routeOptions[index].polylinePoints;
        if (points.isEmpty) return const SizedBox.shrink();
        final point = points[points.length ~/ 2];
        final center = _worldToScreen(
            projectLatLon(point.latitude, point.longitude), size);
        return Stack(children: [
          _buildRouteBadge(routeOptions, index, notifier, center),
        ]);
      },
    );
  }

  Offset _worldToScreen(({double x, double y}) local, Size size) {
    return Offset(
      size.width / 2 +
          (local.x - _controller.centerX) / _controller.metersPerPixel,
      size.height / 2 -
          (local.y - _controller.centerY) / _controller.metersPerPixel,
    );
  }

  Widget _buildRouteBadge(List<DirectionsRoute> routeOptions, int index,
      Notifier notifier, Offset center) {
    final route = routeOptions[index];
    final cycling = notifier.routeOptionIsCycling[index];
    final speedMps =
        _cyclingSpeedMps(routeOptions, notifier.routeOptionIsCycling);
    final selected = index == notifier.selectedRouteOptionIndex;
    final textColor = selected ? Colors.white : Colors.black87;

    return Positioned(
      left: center.dx - 48,
      top: center.dy - 22,
      child: Material(
        elevation: 3,
        color: selected ? const Color(0xFFFF9811) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => notifier.selectRouteOption(index),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  route.modeLabel,
                  style: TextStyle(
                      fontSize: 10, color: textColor.withValues(alpha: 0.85)),
                ),
                Text(
                  _formatDuration(
                      _displayDurationSeconds(route, cycling, speedMps)),
                  style:
                      TextStyle(fontWeight: FontWeight.bold, color: textColor),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomCard(Notifier notifier) {
    final route = notifier.selectedRouteOption ?? notifier.previewRoute;
    final showingOptions = notifier.routeOptions.isNotEmpty;
    final cycling = showingOptions
        ? notifier.routeOptionIsCycling[notifier.selectedRouteOptionIndex]
        : notifier.cycleRoute;
    final speedMps =
        _cyclingSpeedMps(notifier.routeOptions, notifier.routeOptionIsCycling);

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Material(
        elevation: 6,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.55),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            notifier.destinationName,
                            style: Theme.of(context).textTheme.titleMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: notifier.clearSelectedDestination),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (notifier.isFetchingRoute)
                      const Center(
                          child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: CircularProgressIndicator()))
                    else if (route == null)
                      const Text('Aucun itinéraire trouvé.')
                    else ...[
                      if (notifier.routeOptions.length > 1) ...[
                        SizedBox(
                          height: 74,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: notifier.routeOptions.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, index) {
                              final option = notifier.routeOptions[index];
                              final selected =
                                  index == notifier.selectedRouteOptionIndex;
                              return ChoiceChip(
                                selected: selected,
                                onSelected: (_) =>
                                    notifier.selectRouteOption(index),
                                label: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(option.modeLabel),
                                    Text(
                                        _formatDuration(
                                            option.totalDurationSeconds),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Text(
                        '${showingOptions ? '${route.modeLabel} · ' : ''}'
                        '${_formatDistance(route.totalDistanceMeters)} · ${_formatDuration(_displayDurationSeconds(route, cycling, speedMps))} · '
                        '${route.steps.length} étapes',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: () => _start(notifier),
                        style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48)),
                        child: const Text('Démarrer'),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: _buildAttribution(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
