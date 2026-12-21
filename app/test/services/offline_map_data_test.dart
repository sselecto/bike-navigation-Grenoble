import 'dart:typed_data';

import 'package:bike_navigation/services/offline_map_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OfflineMapData.load (real asset)', () {
    // Loads the actual bundled maps/map.bin — this doubles as a check that
    // the pubspec.yaml asset path (declared outside the app/ directory) is
    // valid, not just that the parser logic is correct in isolation.
    test('parses the real map.bin with the expected way/polygon counts', () async {
      final data = await OfflineMapData.load();

      // Check coverage and geometry without coupling tests to a particular OSM extract.
      expect(data.ways.length, greaterThan(20000));
      expect(data.polygons, isNotEmpty);
      expect(data.polygons.any((p) => p.cls == 0), isTrue);
      expect(data.polygons.any((p) => p.cls == 1), isTrue);
      expect(data.ways.any((w) => w.cx.abs() > 32767 || w.cy.abs() > 32767), isTrue);

      // Every way/polygon should have at least the minimum valid geometry.
      for (final way in data.ways) {
        expect(way.points.length, greaterThanOrEqualTo(4)); // >= 2 points
        expect(way.points.length % 2, 0);
        expect(way.cls, inInclusiveRange(0, 10));
      }
      for (final poly in data.polygons) {
        expect(poly.triangleVertices.length, greaterThanOrEqualTo(6)); // >= 1 triangle
        expect(poly.triangleVertices.length % 6, 0); // whole triangles
        expect(poly.cls, inInclusiveRange(0, 1));
      }
    });
  });

  test('decodes outer ways in two-meter units', () {
    final bytes = ByteData(25);
    bytes.setUint32(0, 0, Endian.little);
    bytes.setUint32(4, 1, Endian.little);
    bytes.setUint8(8, 0x80 | 3);
    bytes.setInt16(9, 25000, Endian.little);
    bytes.setInt16(11, -20000, Endian.little);
    bytes.setUint16(13, 30, Endian.little);
    bytes.setUint16(15, 2, Endian.little);
    bytes.setInt16(17, 25000, Endian.little);
    bytes.setInt16(19, -20000, Endian.little);
    bytes.setInt16(21, 25001, Endian.little);
    bytes.setInt16(23, -20001, Endian.little);
    final way = OfflineMapData.parse(bytes).ways.single;
    expect(way.cls, 3);
    expect(way.cx, 50000);
    expect(way.cy, -40000);
    expect(way.radius, 60);
    expect(way.points, [50000, -40000, 50002, -40002]);
  });

  group('MapCulling.isVisibleFrom', () {
    final fixturePoints = Float32List.fromList([0, 0, 1, 1]);

    test('visible when the view circle overlaps the shape\'s bounding circle', () {
      final way = MapWay(cls: 0, cx: 100, cy: 0, radius: 10, points: fixturePoints);
      expect(way.isVisibleFrom(0, 0, 91), isTrue);
    });

    test('not visible when the view circle falls well short', () {
      final way = MapWay(cls: 0, cx: 100, cy: 0, radius: 10, points: fixturePoints);
      expect(way.isVisibleFrom(0, 0, 50), isFalse);
    });

    test('boundary: reach exactly equal to distance counts as visible (<=)', () {
      final way = MapWay(cls: 0, cx: 100, cy: 0, radius: 10, points: fixturePoints);
      expect(way.isVisibleFrom(0, 0, 90), isTrue); // dist=100, reach=90+10=100
    });
  });
}
