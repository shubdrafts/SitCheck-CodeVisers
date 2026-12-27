import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sitcheck/src/services/directions_service.dart';

// The canonical example from Google's encoded-polyline documentation:
//   "_p~iF~ps|U_ulLnnqC_mqNvxq`@"
// decodes to (38.5, -120.2), (40.7, -120.95), (43.252, -126.453).
void main() {
  group('decodePolyline', () {
    test('matches the documented reference vector', () {
      final points = decodePolyline(r'_p~iF~ps|U_ulLnnqC_mqNvxq`@');

      expect(points.length, 3);
      _expectPoint(points[0], 38.5, -120.2);
      _expectPoint(points[1], 40.7, -120.95);
      _expectPoint(points[2], 43.252, -126.453);
    });

    test('round-trips a single point', () {
      // Deltas are relative to (0,0), so one point encodes its own value.
      final points = decodePolyline('_p~iF~ps|U');
      expect(points.length, 1);
      _expectPoint(points[0], 38.5, -120.2);
    });

    test('returns nothing for an empty string rather than throwing', () {
      expect(decodePolyline(''), isEmpty);
    });

    test('does not hang on a truncated payload', () {
      // A chunk with the continuation bit set but no following byte used to
      // be the obvious way to spin forever.
      expect(() => decodePolyline('_p~iF~ps|U_'), returnsNormally);
    });
  });
}

void _expectPoint(LatLng actual, double lat, double lng) {
  expect(actual.latitude, closeTo(lat, 1e-5));
  expect(actual.longitude, closeTo(lng, 1e-5));
}
