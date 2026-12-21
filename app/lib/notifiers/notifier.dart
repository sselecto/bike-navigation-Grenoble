import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/ble_protocol.dart';
import '../services/ble_service.dart';
import '../services/directions_service.dart';
import '../services/route_tracker.dart';
import '../services/trip_odometer.dart';
import '../services/recent_places_service.dart';

enum NavMode { home, navigating, arrived }

/// Single source of truth for BLE, GPS, and navigation state — every screen
/// reads and drives the app through this instead of each page keeping its
/// own copy (which is what the old app did, and why its BLE connection kept
/// dropping between screens).
///
/// Telemetry (position + heading) streams to the wearable continuously
/// whenever a location fix and a BLE connection both exist, independent of
/// whether a route is active — the wearable's map should track you the
/// moment it's connected, not only once you've picked a destination. Route
/// data layers on top of that only while [navMode] is [NavMode.navigating].
class Notifier with ChangeNotifier, WidgetsBindingObserver {
  Notifier() {
    WidgetsBinding.instance.addObserver(this);
    _notifications.setMethodCallHandler(_handleNotificationCall);
    _media.setMethodCallHandler(_handleMediaCall);
    _directionsService = DirectionsService();
    _bleService = BleService(onMediaCommand: _onMediaCommand);
    _bleService.statusStream.listen(_onBleStatusChanged);
    _init();
  }

  late final DirectionsService _directionsService;
  late final BleService _bleService;
  RouteTracker? _routeTracker;
  RouteProgress? _routeProgress;
  final TripOdometer _odometer = TripOdometer();
  SharedPreferences? _preferences;
  int _lastSavedTotal = -1;
  int _lastSaveSecond = 0;
  Future<void> _saveQueue = Future<void>.value();
  bool _sendingTelemetry = false;
  int _lastSpokenStep = -1;
  int _navigationGeneration = 0;
  static const _voice = MethodChannel('navigation_velo/voice');
  static const _notifications = MethodChannel('navigation_velo/notifications');
  static const _media = MethodChannel('navigation_velo/media');
  bool _notificationAccessGranted = false;
  bool _mediaPlaying = false;
  int _mediaVolume = 50;
  String _mediaTitle = '';
  String _mediaArtist = '';
  String _mediaSource = '';

  LatLng? _userLocation;
  double _heading = 0.0;
  // Sticky once true — mirrors what the wearable itself does (a triangle
  // once it's ever had a real heading, a plain dot before that; see
  // firmware/src/MapRenderer.h's hasHeading param) rather than flipping back
  // to "unknown" every time you stop moving.
  bool _hasHeading = false;
  bool _cycleRoute = true; // a bike computer defaults to bicycling directions
  int _screenTimeoutSeconds = 20;

  StreamSubscription<Position>? _positionSub;
  Timer? _telemetryTimer;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refreshNotificationAccess());
      unawaited(_returnBleToApp());
    } else if (state == AppLifecycleState.paused) {
      // Hand the ESP32 connection to Android before this Flutter activity is
      // stopped. The foreground service keeps media buttons and BLE alive.
      unawaited(_handBleToBackgroundMedia());
    }
  }

  Future<void> _handBleToBackgroundMedia() async {
    try {
      // When the app leaves the foreground, the native service keeps BLE
      // connected for media controls. Clear navigation first so the ESP32
      // returns to its waiting map and can use the configured idle timeout.
      if (_navMode != NavMode.home) {
        final position = _userLocation;
        final local = position == null
            ? (x: 0.0, y: 0.0)
            : projectLatLon(position.latitude, position.longitude);
        await _bleService.clearRoute();
        await _bleService.sendTelemetry(
          xMeters: local.x,
          yMeters: local.y,
          headingDeg: _heading,
          mode: modeHome,
        );
        await _bleService.sendTripStats(
          tripMeters: 0,
          totalMeters: _odometer.totalMeters.round(),
          elapsedSeconds: 0,
          arrivalMinute: 65535,
        );
        _endNavigation(clearWearable: false);
      }
      await _bleService.stop();
      await _media.invokeMethod<void>('backgroundConnection', true);
    } on PlatformException {
      // The foreground UI remains usable if Android refuses background start.
    } on MissingPluginException {
      // Android-only bridge.
    }
  }

  Future<void> _returnBleToApp() async {
    try {
      await _media.invokeMethod<void>('backgroundConnection', false);
    } on PlatformException {
      // Continue with the in-app reconnect supervisor.
    } on MissingPluginException {
      // Android-only bridge.
    }
    _bleService.start();
  }

  Future<void> refreshNotificationAccess() async {
    try {
      final granted =
          await _notifications.invokeMethod<bool>('hasAccess') ?? false;
      if (_notificationAccessGranted != granted) {
        _notificationAccessGranted = granted;
        notifyListeners();
      }
    } on MissingPluginException {
      _notificationAccessGranted = false;
    } on PlatformException {
      _notificationAccessGranted = false;
    }
  }

  Future<void> openNotificationAccessSettings() =>
      _notifications.invokeMethod<void>('openSettings');

  Future<void> _handleNotificationCall(MethodCall call) async {
    if (call.method != 'incomingNotification' || !_notificationAccessGranted) {
      return;
    }
    final values = call.arguments;
    if (values is! Map) return;
    final source = values['source']?.toString().trim() ?? '';
    final contact = values['contact']?.toString().trim() ?? '';
    final message = values['message']?.toString().trim() ?? '';
    if ((source != 'SMS' && source != 'WhatsApp') || message.isEmpty) return;
    final title = '$source · ${contact.isEmpty ? 'Inconnu' : contact}';
    await _bleService.sendNotification(title, message);
  }

  Future<void> _refreshMediaState() async {
    try {
      final values = await _media.invokeMapMethod<String, dynamic>('getState');
      if (values != null) await _updateMediaState(values);
    } on MissingPluginException {
      // The media bridge is Android-only.
    } on PlatformException {
      // Notification access may be disabled or Android may still be starting.
    }
  }

  Future<void> _handleMediaCall(MethodCall call) async {
    if (call.method != 'mediaChanged' || call.arguments is! Map) return;
    await _updateMediaState(Map<String, dynamic>.from(call.arguments as Map));
  }

  Future<void> _updateMediaState(Map<String, dynamic> values) async {
    _mediaPlaying = values['playing'] == true;
    final volume = values['volume'];
    if (volume is num) _mediaVolume = volume.toInt().clamp(0, 100);
    _mediaTitle = values['title']?.toString() ?? '';
    _mediaArtist = values['artist']?.toString() ?? '';
    _mediaSource = values['source']?.toString() ?? '';
    if (_bleService.isConnected) await _sendMediaState();
    notifyListeners();
  }

  Future<void> _sendMediaState() => _bleService.sendMediaState(
        playing: _mediaPlaying,
        volume: _mediaVolume,
        title: _mediaTitle,
        artist: _mediaArtist,
        source: _mediaSource,
      );

  void _onMediaCommand(int command) {
    if (command == 6) {
      unawaited(_voice.invokeMethod<void>('launchAssistant'));
      return;
    }
    final name = switch (command) {
      1 => 'toggle',
      2 => 'previous',
      3 => 'next',
      4 => 'volumeDown',
      5 => 'volumeUp',
      _ => null,
    };
    if (name != null) unawaited(_media.invokeMethod<bool>('control', name));
  }

  // Below this speed, GPS course-over-ground is too noisy to trust, so we
  // hold the last known heading instead of updating it.
  static const double _minHeadingSpeedMps = 1.5;

  NavMode _navMode = NavMode.home;
  DirectionsRoute? _previewRoute; // fetched but not yet started
  DirectionsRoute? _activeRoute;
  String _destinationName = '';
  double? _distanceRemainingM;
  bool _isFetchingRoute = false;

  // The pin dropped on the map for a selected-but-not-yet-navigating
  // destination. Derived from the preview route's own last step rather than
  // a separate lookup — the selected OpenStreetMap search result already
  // provides the exact destination coordinates.
  LatLng? _selectedDestinationLatLng;

  // The selected bicycle route. Kept in a list because the map view supports
  // route badges and route selection.
  List<DirectionsRoute> _routeOptions = [];
  List<bool> _routeOptionIsCycling = [];
  int _selectedRouteOptionIndex = 0;
  String _selectedRouteModeId = 'fast';

  // GETTERS
  BleStatus get bleStatus => _bleService.status;
  bool get bleConnected => _bleService.isConnected;
  LatLng? get userLocation => _userLocation;
  double get heading => _heading;
  bool get hasHeading => _hasHeading;
  bool get cycleRoute => _cycleRoute;
  int get screenTimeoutSeconds => _screenTimeoutSeconds;
  bool get notificationAccessGranted => _notificationAccessGranted;
  String? get searchError => _directionsService.lastSearchError;
  bool get mediaPlaying => _mediaPlaying;
  int get mediaVolume => _mediaVolume;
  String get mediaTitle => _mediaTitle;
  String get mediaArtist => _mediaArtist;
  String get mediaSource => _mediaSource;
  NavMode get navMode => _navMode;
  DirectionsRoute? get previewRoute => _previewRoute;
  DirectionsRoute? get activeRoute => _activeRoute;
  String get destinationName => _destinationName;
  LatLng? get selectedDestinationLatLng => _selectedDestinationLatLng;
  double? get distanceRemainingM => _distanceRemainingM;
  bool get isFetchingRoute => _isFetchingRoute;
  List<DirectionsRoute> get routeOptions => _routeOptions;
  List<bool> get routeOptionIsCycling => _routeOptionIsCycling;
  int get selectedRouteOptionIndex => _selectedRouteOptionIndex;
  DirectionsRoute? get selectedRouteOption =>
      _routeOptions.isEmpty ? null : _routeOptions[_selectedRouteOptionIndex];

  /// Nudges the background scan/connect loop to try immediately instead of
  /// waiting for its next scheduled attempt. Safe to call anytime — a no-op
  /// if already connected.
  void retryBleConnection() => _bleService.start();

  Future<void> _init() async {
    final preferences = await SharedPreferences.getInstance();
    _preferences = preferences;
    unawaited(refreshNotificationAccess());
    unawaited(_refreshMediaState());
    _odometer.totalMeters = preferences.getDouble('odometer_meters') ?? 0;
    _screenTimeoutSeconds = preferences.getInt('screen_timeout_seconds') ?? 20;
    _bleService.start();
    _startTelemetryTimer();
    final allowed = await _requestLocationPermission();
    if (!allowed) return;
    await _refreshUserLocation();
    await _listenToLocation();
    _startTelemetryTimer();
  }

  // The ESP32's route buffer is RAM-only, so a fresh connection always starts
  // with no route loaded — this covers both "start navigation before the
  // wearable finished connecting" (sendRoute in startNavigation() silently
  // no-ops if not connected yet, nothing else retried it) and "BLE dropped and
  // reconnected mid-ride" (the device comes back with an empty route buffer
  // regardless of what it had before).
  void _onBleStatusChanged(BleStatus status) {
    if (status == BleStatus.connected) unawaited(_configureWearable());
    notifyListeners();
  }

  Future<void> _configureWearable() async {
    await _bleService.sendScreenTimeout(_screenTimeoutSeconds);
    await _sendMediaState();
    if (_navMode == NavMode.navigating && _activeRoute != null) {
      await _bleService.sendRoute(_projectRoute(_activeRoute!));
    }
  }

  Future<bool> _requestLocationPermission() async {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return permission != LocationPermission.denied &&
        permission != LocationPermission.deniedForever;
  }

  Future<void> _refreshUserLocation() async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.best),
      );
      _userLocation = LatLng(pos.latitude, pos.longitude);
      notifyListeners();
    } catch (e) {
      if (kDebugMode) print('getCurrentPosition failed: $e');
    }
  }

  Future<void> _listenToLocation() async {
    await _positionSub?.cancel();
    final LocationSettings settings;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final navigating = _navMode == NavMode.navigating;
      settings = AndroidSettings(
        accuracy: navigating ? LocationAccuracy.best : LocationAccuracy.low,
        distanceFilter: navigating ? 5 : 50,
        foregroundNotificationConfig: navigating
            ? const ForegroundNotificationConfig(
                notificationTitle: 'Navigation vélo',
                notificationText: 'Guidage du trajet en cours',
              )
            : null,
      );
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 5,
        activityType: ActivityType.fitness,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    } else {
      settings = const LocationSettings(
          accuracy: LocationAccuracy.best, distanceFilter: 5);
    }
    _positionSub = Geolocator.getPositionStream(locationSettings: settings)
        .listen(_onPosition);
  }

  void _startTelemetryTimer() {
    _telemetryTimer?.cancel();
    _telemetryTimer =
        Timer.periodic(const Duration(seconds: 1), (_) => _sendTelemetry());
  }

  void _onPosition(Position pos) {
    _odometer.record(
        lat: pos.latitude,
        lon: pos.longitude,
        accuracy: pos.accuracy,
        speed: pos.speed,
        time: pos.timestamp);
    _userLocation = LatLng(pos.latitude, pos.longitude);
    if (pos.speed >= _minHeadingSpeedMps) {
      _heading = pos.heading;
      _hasHeading = true;
    }

    if (_navMode == NavMode.navigating && _routeTracker != null) {
      final local = projectLatLon(pos.latitude, pos.longitude);
      final progress = _routeTracker!.update(local.x, local.y);
      _routeProgress = progress;
      _announceNextTurn();
      _distanceRemainingM = progress.remainingDistanceM;

      if (progress.arrived) {
        _navMode = NavMode.arrived;
        _odometer.finish();
        _saveOdometer();
        _keepPhoneScreenOn(false);
        _listenToLocation();
      } else if (progress.offRoute && !_isFetchingRoute) {
        unawaited(_recalculateRoute());
      }
    }
    notifyListeners();
  }

  void _saveOdometer() {
    final prefs = _preferences;
    final meters = _odometer.totalMeters;
    if (prefs == null || meters.round() == _lastSavedTotal) return;
    _lastSavedTotal = meters.round();
    _saveQueue = _saveQueue.then((_) async {
      await prefs.setDouble('odometer_meters', meters);
    }).catchError((Object _) {
      _lastSavedTotal = -1;
    });
  }

  void _sendTelemetry() {
    if (_odometer.running && _odometer.elapsedSeconds - _lastSaveSecond >= 15) {
      _lastSaveSecond = _odometer.elapsedSeconds;
      _saveOdometer();
    }
    final loc = _userLocation;
    if (_sendingTelemetry || !_bleService.isConnected) return;
    if (loc == null) {
      unawaited(_bleService.sendHeartbeat());
      return;
    }
    final local = projectLatLon(loc.latitude, loc.longitude);
    final mode = switch (_navMode) {
      NavMode.home => modeHome,
      NavMode.navigating => modeNav,
      NavMode.arrived => modeArrived,
    };
    final turn = _nextTurn();
    final route = _activeRoute;
    var arrivalMinute = 65535;
    if (_navMode != NavMode.home &&
        route != null &&
        route.totalDistanceMeters > 0 &&
        route.totalDurationSeconds > 0) {
      final fraction = ((_distanceRemainingM ?? route.totalDistanceMeters) /
              route.totalDistanceMeters)
          .clamp(0.0, 1.0);
      final arrival = DateTime.now().add(
          Duration(seconds: (route.totalDurationSeconds * fraction).round()));
      arrivalMinute = arrival.hour * 60 + arrival.minute;
    }
    _sendingTelemetry = true;
    unawaited(() async {
      try {
        await _bleService.sendTelemetry(
            xMeters: local.x,
            yMeters: local.y,
            headingDeg: _heading,
            mode: mode,
            turnCode: turn?.code ?? 0,
            turnDistance: turn?.distance.round() ?? 0);
        await _bleService.sendTripStats(
            tripMeters:
                _navMode == NavMode.home ? 0 : _odometer.tripMeters.round(),
            totalMeters: _odometer.totalMeters.round(),
            elapsedSeconds:
                _navMode == NavMode.home ? 0 : _odometer.elapsedSeconds,
            arrivalMinute: arrivalMinute);
      } finally {
        _sendingTelemetry = false;
      }
    }());
  }

  // BRouter instructions describe the maneuver at the start of each step.
  ({int code, double distance, int step, String instruction})? _nextTurn() {
    final route = _activeRoute;
    final progress = _routeProgress;
    if (_navMode != NavMode.navigating || route == null || progress == null) {
      return null;
    }
    final current = progress.currentStepIndex;
    var distance = progress.distanceToNextStepM;
    for (var i = current + 1; i < route.steps.length; i++) {
      final step = route.steps[i];
      if (((step.turnCode >= 2 && step.turnCode <= 15) ||
              step.turnCode == 17 ||
              step.turnCode == 18) &&
          step.turnCode != 12) {
        return (
          code: step.turnCode,
          distance: distance,
          step: i,
          instruction: step.instruction
        );
      }
      distance += step.distanceMeters;
    }
    return (
      code: 1,
      distance: progress.remainingDistanceM,
      step: -1,
      instruction: 'Continuez tout droit.'
    );
  }

  void _keepPhoneScreenOn(bool enabled) {
    unawaited(_voice
        .invokeMethod<void>('keepScreenOn', enabled)
        .catchError((Object _) {}));
  }

  void _announceNextTurn() {
    final turn = _nextTurn();
    if (turn == null ||
        turn.step < 0 ||
        turn.distance > 30 ||
        turn.step == _lastSpokenStep) {
      return;
    }
    _lastSpokenStep = turn.step;
    unawaited(_voice
        .invokeMethod<void>('speak', turn.instruction)
        .catchError((Object _) {}));
  }

  Future<List<SelectedPlace>> searchPlaces(String input) {
    return _directionsService.searchPlaces(input);
  }

  void setCycleRoute(bool cycling) {
    _cycleRoute = cycling;
    notifyListeners();
  }

  Future<void> setScreenTimeoutSeconds(int seconds) async {
    if (![5, 10, 15, 20, 30, 40].contains(seconds)) return;
    _screenTimeoutSeconds = seconds;
    notifyListeners();
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt('screen_timeout_seconds', seconds);
    if (_bleService.isConnected) {
      await _bleService.sendScreenTimeout(seconds);
    }
  }

  /// Fetches a route to preview (distance/ETA) without starting navigation,
  /// and drops a pin at the resolved destination (see [_selectedDestinationLatLng]).
  Future<bool> fetchPreviewRoute(SelectedPlace destination) async {
    if (_userLocation == null) await _refreshUserLocation();
    final origin = _userLocation;
    if (origin == null) return false;

    _isFetchingRoute = true;
    _destinationName = destination.description;
    _selectedDestinationLatLng = LatLng(destination.lat, destination.lng);
    _routeOptions = [];
    _routeOptionIsCycling = [];
    _selectedRouteOptionIndex = 0;
    notifyListeners();

    final routes = await _directionsService.fetchRoutes(
        origin: origin, destination: _selectedDestinationLatLng!);
    _routeOptions = routes;
    _previewRoute = routes.isEmpty ? null : routes.first;
    if (routes.isNotEmpty) _selectedRouteModeId = routes.first.modeId;
    _routeOptionIsCycling = List<bool>.filled(routes.length, true);
    _isFetchingRoute = false;
    notifyListeners();
    return routes.isNotEmpty;
  }

  /// Refreshes the currently selected route from the user's latest position.
  Future<bool> fetchRouteOptions() async {
    final origin = _userLocation;
    if (origin == null || _destinationName.isEmpty) return false;

    _isFetchingRoute = true;
    notifyListeners();

    final destination = _selectedDestinationLatLng;
    if (destination == null) {
      _isFetchingRoute = false;
      notifyListeners();
      return false;
    }
    final routes = await _directionsService.fetchRoutes(
        origin: origin, destination: destination);
    _routeOptions = routes;
    _routeOptionIsCycling = List<bool>.filled(routes.length, true);
    _previewRoute = routes.isEmpty ? null : routes.first;
    if (routes.isNotEmpty) _selectedRouteModeId = routes.first.modeId;
    _selectedRouteOptionIndex = 0;
    _isFetchingRoute = false;
    notifyListeners();
    return routes.isNotEmpty;
  }

  /// Swaps which fetched route option is currently selected (tap-to-compare).
  void selectRouteOption(int index) {
    if (index < 0 || index >= _routeOptions.length) return;
    _selectedRouteOptionIndex = index;
    _cycleRoute = _routeOptionIsCycling[index];
    _selectedRouteModeId = _routeOptions[index].modeId;
    notifyListeners();
  }

  /// Clears a selected-but-not-started destination (e.g. the search field's
  /// clear button) — lighter than [stopNavigation]/[_endNavigation], which
  /// are for actually cancelling an in-progress ride.
  void clearSelectedDestination() {
    _destinationName = '';
    _previewRoute = null;
    _selectedDestinationLatLng = null;
    _routeOptions = [];
    _routeOptionIsCycling = [];
    _selectedRouteOptionIndex = 0;
    _selectedRouteModeId = 'fast';
    notifyListeners();
  }

  Future<void> startNavigation() async {
    final route = selectedRouteOption ?? _previewRoute;
    if (route == null) return;

    _navigationGeneration++;
    _activeRoute = route;
    _odometer.start();
    _lastSaveSecond = 0;
    final location = _userLocation;
    if (location != null) {
      _odometer.record(
          lat: location.latitude,
          lon: location.longitude,
          accuracy: 10,
          speed: -1,
          time: DateTime.now());
    }
    _selectedRouteModeId = route.modeId;
    _previewRoute = null;
    _routeOptions = [];
    _routeOptionIsCycling = [];
    _navMode = NavMode.navigating;
    _keepPhoneScreenOn(true);
    _listenToLocation();
    notifyListeners();

    _setupRouteTracker(route);
    await _bleService.sendRoute(_projectRoute(route));
  }

  void _setupRouteTracker(DirectionsRoute route) {
    _routeTracker = RouteTracker(_projectRoute(route),
        stepBoundariesM: route.stepBoundariesMeters);
    _lastSpokenStep = -1;
    final location = _userLocation;
    if (location != null) {
      final p = projectLatLon(location.latitude, location.longitude);
      _routeProgress = _routeTracker!.update(p.x, p.y);
    } else {
      _routeProgress = null;
    }
  }

  List<({double x, double y})> _projectRoute(DirectionsRoute route) {
    return route.polylinePoints
        .map((p) => projectLatLon(p.latitude, p.longitude))
        .toList();
  }

  Future<void> _recalculateRoute() async {
    if (_isFetchingRoute || _userLocation == null || _destinationName.isEmpty) {
      return;
    }
    _isFetchingRoute = true;
    notifyListeners();

    final destination = _selectedDestinationLatLng;
    if (destination == null) {
      _isFetchingRoute = false;
      notifyListeners();
      return;
    }
    final generation = _navigationGeneration;
    final route = await _directionsService.fetchRoute(
        origin: _userLocation!,
        destination: destination,
        modeId: _activeRoute?.modeId ?? _selectedRouteModeId);
    if (route != null &&
        generation == _navigationGeneration &&
        _navMode == NavMode.navigating) {
      _activeRoute = route;
      _setupRouteTracker(route);
      await _bleService.sendRoute(_projectRoute(route));
    }
    if (generation == _navigationGeneration) {
      _isFetchingRoute = false;
      notifyListeners();
    }
  }

  /// Cancels navigation before arrival (user-initiated).
  void stopNavigation() {
    _endNavigation();
  }

  /// Called once the user acknowledges the arrival screen.
  void acknowledgeArrival() {
    _endNavigation();
  }

  void _endNavigation({bool clearWearable = true}) {
    _navigationGeneration++;
    _isFetchingRoute = false;
    _odometer.finish();
    _saveOdometer();
    _navMode = NavMode.home;
    _keepPhoneScreenOn(false);
    _listenToLocation();
    _activeRoute = null;
    _previewRoute = null;
    _routeTracker = null;
    _routeProgress = null;
    _lastSpokenStep = -1;
    unawaited(_voice.invokeMethod<void>('stop').catchError((Object _) {}));
    _distanceRemainingM = null;
    _destinationName = '';
    _selectedDestinationLatLng = null;
    _routeOptions = [];
    _routeOptionIsCycling = [];
    _selectedRouteOptionIndex = 0;
    _selectedRouteModeId = 'fast';
    if (clearWearable) unawaited(_bleService.clearRoute());
    notifyListeners();
  }

  @override
  void dispose() {
    _odometer.finish();
    _saveOdometer();
    WidgetsBinding.instance.removeObserver(this);
    _notifications.setMethodCallHandler(null);
    _positionSub?.cancel();
    _telemetryTimer?.cancel();
    _bleService.dispose();
    super.dispose();
  }
}
