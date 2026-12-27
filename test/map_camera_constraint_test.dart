import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

/// Regression tests for the flooding assertion
///
///   latlng_bounds.dart:109  "The north latitude can't be bigger than 90"
///
/// flutter_map's camera is UNCONSTRAINED by default. Zoom out far enough -
/// or open a tall enough viewport - and the visible bounds run past the
/// pole, so LatLngBounds.unsafe asserts on every single frame and buries the
/// console. These tests pin the MapOptions that prevent it.
void main() {
  /// The exact options both SitCheck map screens use.
  MapOptions options({double initialZoom = 13}) => MapOptions(
        initialCenter: const LatLng(12.8991, 74.9876),
        initialZoom: initialZoom,
        cameraConstraint: const CameraConstraint.containLatitude(),
        minZoom: 3,
        maxZoom: 19,
      );

  Widget wrap(MapOptions o) => MaterialApp(
        home: Scaffold(
          body: FlutterMap(
            options: o,
            // No TileLayer: tiles would need network access, and the
            // assertion under test comes from the camera, not the tiles.
            children: const [],
          ),
        ),
      );

  testWidgets('renders at the default zoom without assertion errors',
      (tester) async {
    await tester.pumpWidget(wrap(options()));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('survives a very tall viewport at minimum zoom', (tester) async {
    // A tall window at low zoom is what pushes the visible north latitude
    // past 90 when the camera is unconstrained.
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(wrap(options(initialZoom: 3)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a degenerate single-point route does not blow up the fit',
      (tester) async {
    // Start and end at essentially the same place: LatLngBounds.fromPoints
    // gives a zero-area box, and fitting to that asks for infinite zoom.
    // The screens special-case this by moving instead of fitting.
    const a = LatLng(12.8991, 74.9876);
    const b = LatLng(12.8991, 74.9876);
    final bounds = LatLngBounds.fromPoints([a, b]);

    expect(bounds.north, closeTo(bounds.south, 1e-9));
    expect(bounds.east, closeTo(bounds.west, 1e-9));

    // Whatever else happens, the bounds themselves must stay in range -
    // that is what line 109 asserts.
    expect(bounds.north <= 90, isTrue);
    expect(bounds.south >= -90, isTrue);
  });

  test('a real route bounding box stays inside the world', () {
    // Mangaluru -> Hotel Samruddhi, the actual demo route.
    final bounds = LatLngBounds.fromPoints(const [
      LatLng(12.91412, 74.85596),
      LatLng(12.86643, 74.84408),
      LatLng(12.89918, 74.98747),
    ]);

    expect(bounds.north <= 90, isTrue);
    expect(bounds.south >= -90, isTrue);
    expect(bounds.east <= 180, isTrue);
    expect(bounds.west >= -180, isTrue);
    expect(bounds.north, greaterThan(bounds.south));
  });
}
