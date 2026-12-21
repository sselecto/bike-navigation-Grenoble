import 'dart:async';
import 'dart:math';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ble_protocol.dart';
import 'route_simplifier.dart';

enum BleStatus { disconnected, scanning, connecting, connected }

/// Owns the ESP32 BLE connection end to end — scanning, connecting, staying
/// connected, and sending protocol packets. A single instance of this lives
/// in [Notifier] and is shared by every screen, so (unlike the old app) the
/// connection genuinely persists across navigation instead of each page
/// reconnecting from scratch.
class BleService {
  BleService({this.onMediaCommand});

  final void Function(int command)? onMediaCommand;
  BluetoothDevice? _device;
  BluetoothCharacteristic? _characteristic;
  StreamSubscription<List<int>>? _characteristicValueSub;
  StreamSubscription<BluetoothConnectionState>? _connectionStateSub;
  Timer? _supervisorTimer;
  Future<void> _writeQueue = Future<void>.value();
  int _routeGeneration = 0;
  bool _disposed = false;
  bool _busy = false; // guards against overlapping scan/connect attempts

  final _statusController = StreamController<BleStatus>.broadcast();
  BleStatus _status = BleStatus.disconnected;

  Stream<BleStatus> get statusStream => _statusController.stream;
  BleStatus get status => _status;
  bool get isConnected => _status == BleStatus.connected;
  int get mtu => _device?.mtuNow ?? 23;

  void _setStatus(BleStatus s) {
    _status = s;
    if (!_disposed) _statusController.add(s);
  }

  /// Starts the scan/connect/reconnect supervisor loop. Safe to call
  /// repeatedly — subsequent calls just reset the timer.
  void start() {
    if (_disposed) return;
    _supervisorTimer?.cancel();
    _supervisorTimer =
        Timer.periodic(const Duration(seconds: 3), (_) => _tick());
    _tick();
  }

  /// Stops the supervisor loop and disconnects, if connected.
  Future<void> stop() async {
    _supervisorTimer?.cancel();
    _supervisorTimer = null;
    final device = _device;
    _teardown();
    if (device != null) {
      try {
        await device.disconnect();
      } catch (_) {
        // already gone — fine
      }
    }
    _setStatus(BleStatus.disconnected);
  }

  Future<void> _tick() async {
    if (_busy || _status == BleStatus.connected) return;
    _busy = true;
    try {
      await _scanAndConnect();
    } finally {
      _busy = false;
    }
  }

  Future<void> _scanAndConnect() async {
    _setStatus(BleStatus.scanning);
    BluetoothDevice? found;
    final completer = Completer<void>();
    final sub = FlutterBluePlus.scanResults.listen((results) {
      if (results.isNotEmpty && !completer.isCompleted) {
        found = results.first.device;
        completer.complete();
      }
    });

    try {
      // Filter on the service UUID, then verify the characteristic after connecting.
      await FlutterBluePlus.startScan(
        withServices: [Guid(bleServiceUuid)],
        timeout: const Duration(seconds: 8),
      );
      await completer.future
          .timeout(const Duration(seconds: 8), onTimeout: () {});
    } catch (_) {
      // The supervisor retries if scanning fails.
    } finally {
      await sub.cancel();
      if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
    }

    if (_disposed) return;
    if (found == null) {
      _setStatus(BleStatus.disconnected);
      return;
    }
    await _connect(found!);
  }

  Future<void> _connect(BluetoothDevice device) async {
    _setStatus(BleStatus.connecting);
    try {
      await device.connect(timeout: const Duration(seconds: 10), mtu: 512);

      _connectionStateSub?.cancel();
      _connectionStateSub = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) {
          _teardown();
          _setStatus(BleStatus.disconnected);
        }
      });

      final services = await device.discoverServices();
      BluetoothCharacteristic? characteristic;
      for (final s in services) {
        for (final c in s.characteristics) {
          if (c.uuid == Guid(bleCharacteristicUuid)) {
            characteristic = c;
            break;
          }
        }
      }

      if (characteristic == null) {
        await device.disconnect();
        _teardown();
        _setStatus(BleStatus.disconnected);
        return;
      }

      if (_disposed || !device.isConnected) {
        await device.disconnect();
        _teardown();
        _setStatus(BleStatus.disconnected);
        return;
      }
      _device = device;
      _characteristic = characteristic;
      if (characteristic.properties.notify) {
        await characteristic.setNotifyValue(true);
        _characteristicValueSub =
            characteristic.onValueReceived.listen((value) {
          if (value.length >= 2 && value[0] == kPacketMediaCommand) {
            onMediaCommand?.call(value[1]);
          }
        });
      }
      _setStatus(BleStatus.connected);
    } catch (_) {
      try {
        await device.disconnect();
      } catch (_) {
        // already gone
      }
      _teardown();
      _setStatus(BleStatus.disconnected);
    }
  }

  void _teardown() {
    _routeGeneration++;
    _connectionStateSub?.cancel();
    _connectionStateSub = null;
    _characteristicValueSub?.cancel();
    _characteristicValueSub = null;
    _device = null;
    _characteristic = null;
  }

  // Android GATT operations must be serialized, including writes without
  // response. Capture the characteristic so old writes cannot reach a new link.
  Future<bool> _write(List<int> bytes, {required bool withoutResponse}) {
    final characteristic = _characteristic;
    if (characteristic == null) return Future<bool>.value(false);
    final operation = _writeQueue.then((_) async {
      if (!identical(characteristic, _characteristic)) return false;
      try {
        await characteristic.write(bytes, withoutResponse: withoutResponse);
        return true;
      } catch (_) {
        return false;
      }
    });
    _writeQueue = operation.then<void>((_) {});
    return operation;
  }

  Future<void> sendTelemetry({
    required double xMeters,
    required double yMeters,
    required double headingDeg,
    required int mode,
    int turnCode = 0,
    int turnDistance = 0,
  }) async {
    await _write(
      buildTelemetry(
          xMeters: xMeters,
          yMeters: yMeters,
          headingDeg: headingDeg,
          mode: mode,
          turnCode: turnCode,
          turnDistance: turnDistance),
      withoutResponse: true,
    );
  }

  Future<void> sendNotification(String title, String message) async {
    if (!isConnected) return;
    await _write(buildNotificationPacket(title, message),
        withoutResponse: false);
  }

  Future<void> clearNotification() async {
    await _write(buildNotificationClearPacket(), withoutResponse: false);
  }

  Future<void> sendMediaState({
    required bool playing,
    required int volume,
    required String title,
    required String artist,
    required String source,
  }) async {
    if (!isConnected) return;
    await _write(
      buildMediaStatePacket(
        playing: playing,
        volume: volume,
        title: title,
        artist: artist,
        source: source,
      ),
      withoutResponse: false,
    );
  }

  Future<void> sendTripStats({
    required int tripMeters,
    required int totalMeters,
    required int elapsedSeconds,
    required int arrivalMinute,
  }) async {
    await _write(
        buildTripStats(
            tripMeters: tripMeters,
            totalMeters: totalMeters,
            elapsedSeconds: elapsedSeconds,
            arrivalMinute: arrivalMinute),
        withoutResponse: true);
  }

  /// Sends a full route as ROUTE_START, N ROUTE_CHUNKs sized to the connection's
  /// actual negotiated MTU, then ROUTE_END. Chunks are written with response
  /// (sequential, awaited) since this is a one-off transfer where reliability
  /// matters more than raw speed.
  Future<void> sendRoute(List<({double x, double y})> points) async {
    if (!isConnected || points.isEmpty) return;
    final generation = ++_routeGeneration;
    points = simplifyRoute(points);
    // Each point is 8 bytes; leave 3 bytes of ATT overhead and 4 bytes for our
    // own chunk header (type+seq+count) out of the negotiated MTU.
    final chunkPoints = (((mtu - 3) - 4) / 8).floor().clamp(1, 255);

    if (!await _write(buildRouteStart(points.length), withoutResponse: false)) {
      return;
    }
    var seq = 0;
    for (var i = 0; i < points.length; i += chunkPoints) {
      if (generation != _routeGeneration) return;
      final chunk = points.sublist(i, min(i + chunkPoints, points.length));
      if (!await _write(buildRouteChunk(seq, chunk), withoutResponse: false)) {
        return;
      }
      seq++;
    }
    if (generation == _routeGeneration) {
      await _write(buildRouteEnd(), withoutResponse: false);
    }
  }

  Future<void> sendHeartbeat() async {
    await _write([0x08], withoutResponse: true);
  }

  Future<void> clearRoute() async {
    _routeGeneration++;
    await _write(buildRouteClear(), withoutResponse: false);
  }

  Future<void> sendScreenTimeout(int seconds) async {
    await _write(buildScreenTimeout(seconds), withoutResponse: false);
  }

  void dispose() {
    _disposed = true;
    unawaited(stop());
    _statusController.close();
  }
}
