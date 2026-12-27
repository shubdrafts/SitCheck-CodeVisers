import 'dart:convert';

import 'package:flutter/foundation.dart';
// latlong2, not google_maps_flutter: the map renders with flutter_map
// (OpenStreetMap tiles), which needs no API key and no billing.
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;

import '../models/geo_point.dart';

/// A route between two points, ready to draw.
class RouteResult {
  const RouteResult({
    required this.points,
    required this.distanceLabel,
    required this.durationLabel,
  });

  final List<LatLng> points;
  final String distanceLabel;
  final String durationLabel;
}

/// Fetches a drivable route from the Spring Boot backend, which proxies
/// Google's Routes API.
///
/// The app deliberately does NOT call Google directly:
///   * Google sends no CORS headers on the Routes REST endpoint, so a direct
///     call from Flutter web is blocked by the browser.
///   * A web-service key can't be restricted to an Android package + SHA-1,
///     so shipping one in the APK would leave it usable by anyone.
///
/// Base URL matches the occupancy screens: 'localhost' works on desktop/web
/// and on a physical device with `adb reverse tcp:3000 tcp:3000`. On the
/// Android emulator use 10.0.2.2 instead.
class DirectionsService {
  DirectionsService({String? baseUrl}) : _baseUrl = baseUrl ?? 'http://localhost:3000';

  final String _baseUrl;

  /// Returns the route, or throws [DirectionsFailure] with a message fit to
  /// show the user.
  Future<RouteResult> fetchRoute({
    required GeoPoint origin,
    required GeoPoint destination,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/directions').replace(queryParameters: {
      'originLat': '${origin.latitude}',
      'originLng': '${origin.longitude}',
      'destLat': '${destination.latitude}',
      'destLng': '${destination.longitude}',
      'mode': 'DRIVE',
    });

    http.Response response;
    try {
      response = await http.get(uri).timeout(const Duration(seconds: 12));
    } catch (e) {
      debugPrint('DirectionsService: $uri failed - $e');
      throw const DirectionsFailure(
        'Could not reach the SitCheck backend. Is it running on port 3000?',
      );
    }

    Map<String, dynamic> body;
    try {
      body = json.decode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw const DirectionsFailure('The backend returned an unreadable response.');
    }

    if (response.statusCode != 200 || body['success'] != true) {
      // The backend's error envelope carries a message worth surfacing -
      // e.g. "Routes API is not enabled for this key".
      throw DirectionsFailure(
        (body['error'] as String?) ?? 'Could not fetch directions.',
      );
    }

    final data = body['data'] as Map<String, dynamic>?;
    final encoded = data?['encodedPolyline'] as String?;
    if (data == null || encoded == null || encoded.isEmpty) {
      throw const DirectionsFailure('No route was returned.');
    }

    // Drop anything non-finite or out of range before it reaches the map.
    // flutter_map's polyline culling clamps the camera bounds with
    // math.min(90, x) - and min(90, NaN) is NaN, which then fails its own
    // "north <= 90" assertion on every frame. One bad point is enough.
    final points = decodePolyline(encoded)
        .where((p) =>
            p.latitude.isFinite &&
            p.longitude.isFinite &&
            p.latitude.abs() <= 90 &&
            p.longitude.abs() <= 180)
        .toList(growable: false);

    if (points.length < 2) {
      throw const DirectionsFailure('The returned route was empty.');
    }

    // Log the decoded extent. If the drawn line ever disagrees with this,
    // the problem is rendering/camera, not the data - which is otherwise
    // very hard to tell apart by eye.
    var minLat = points.first.latitude, maxLat = points.first.latitude;
    var minLng = points.first.longitude, maxLng = points.first.longitude;
    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    debugPrint('DirectionsService: ${points.length} points, '
        'lat ${minLat.toStringAsFixed(4)}..${maxLat.toStringAsFixed(4)}, '
        'lng ${minLng.toStringAsFixed(4)}..${maxLng.toStringAsFixed(4)}');

    return RouteResult(
      points: points,
      distanceLabel: (data['distanceLabel'] as String?) ?? '',
      durationLabel: (data['durationLabel'] as String?) ?? '',
    );
  }
}

class DirectionsFailure implements Exception {
  const DirectionsFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Decodes Google's encoded-polyline format into map points.
///
/// The algorithm: each coordinate is a *delta* from the previous one, stored
/// as a zig-zag-encoded signed integer split into 5-bit chunks, each chunk
/// offset by 63 and with bit 0x20 set on every chunk except the last.
/// Implemented here rather than pulled in as a dependency - it's ~25 lines
/// and avoids another package for the demo.
@visibleForTesting
List<LatLng> decodePolyline(String encoded) {
    final points = <LatLng>[];
    int index = 0;
    int lat = 0;
    int lng = 0;

    while (index < encoded.length) {
      lat += _nextDelta(encoded, index, (i) => index = i);
      lng += _nextDelta(encoded, index, (i) => index = i);
      points.add(LatLng(lat / 1e5, lng / 1e5));
    }
    return points;
}

int _nextDelta(String encoded, int start, void Function(int) setIndex) {
  int index = start;
  int shift = 0;
  int result = 0;
  int byte;

  do {
    if (index >= encoded.length) break;
    byte = encoded.codeUnitAt(index++) - 63;
    result |= (byte & 0x1f) << shift;
    shift += 5;
  } while (byte >= 0x20);

  setIndex(index);
  // Zig-zag: the low bit is the sign. Written as arithmetic, not `~`: on the
  // web `~` yields an unsigned 32-bit number, so negative deltas came out as
  // ~4 billion and the route lost all its points.
  final magnitude = result >> 1;
  return (result & 1) != 0 ? -magnitude - 1 : magnitude;
}
