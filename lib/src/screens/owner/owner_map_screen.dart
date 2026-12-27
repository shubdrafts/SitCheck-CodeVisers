import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../controllers/restaurant_controller.dart';
import '../../core/session/session_controller.dart';
import '../../models/geo_point.dart';
import '../../models/restaurant.dart';
import '../../theme/app_theme.dart';

import 'widgets/no_restaurant_placeholder.dart';

class OwnerMapScreen extends StatefulWidget {
  const OwnerMapScreen({super.key});

  @override
  State<OwnerMapScreen> createState() => _OwnerMapScreenState();
}

/// Owner map on flutter_map + OpenStreetMap tiles - no API key, no billing.
class _OwnerMapScreenState extends State<OwnerMapScreen> {
  final MapController _controller = MapController();
  bool _mapReady = false;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionController>().state;
    final ownerId = session.profile?.id;
    final restaurant = ownerId == null
        ? null
        : context.watch<RestaurantController>().getByOwnerIdOrNull(ownerId);
    if (restaurant == null) return const NoRestaurantPlaceholder();

    final centre = _toLatLng(restaurant.location);

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                // See the note in user_map_screen: a zero-sized map yields
                // NaN camera bounds, which flutter_map's own assertions then
                // reject on every frame.
                if (!constraints.maxWidth.isFinite ||
                    !constraints.maxHeight.isFinite ||
                    constraints.maxWidth <= 0 ||
                    constraints.maxHeight <= 0) {
                  return const SizedBox.shrink();
                }
                return FlutterMap(
              mapController: _controller,
              options: MapOptions(
                initialCenter: centre,
                initialZoom: 15,
                // flutter_map's camera is UNCONSTRAINED by default, so zooming
                // out far enough makes the visible bounds run past the pole -
                // LatLngBounds then asserts "north latitude can't be bigger
                // than 90" on every frame and floods the console. Constraining
                // the camera edges to +/-90, plus a minZoom floor, keeps the
                // viewport inside the world at any window size.
                cameraConstraint: const CameraConstraint.containLatitude(),
                minZoom: 3,
                maxZoom: 19,
                onMapReady: () => _mapReady = true,
                onLongPress: (_, point) => _updateLocation(restaurant.id, point),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.example.sitcheck',
                  maxZoom: 19,
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: centre,
                      width: 44,
                      height: 44,
                      alignment: Alignment.topCenter,
                      child: const Icon(Icons.location_on,
                          size: 44, color: AppColors.primaryRed),
                    ),
                  ],
                ),
              ],
                );
              },
            ),
            // OSM requires visible attribution.
            Positioned(
              bottom: 4,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                color: Colors.white70,
                child: const Text('© OpenStreetMap contributors',
                    style: TextStyle(fontSize: 9, color: Colors.black87)),
              ),
            ),
            Positioned(
              top: 24,
              left: 24,
              right: 24,
              child: _OwnerMapPanel(
                restaurant: restaurant,
                onRecenter: () => _recenter(centre),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _recenter(LatLng target) {
    if (!_mapReady) return;
    _controller.move(target, 15);
  }

  Future<void> _updateLocation(String restaurantId, LatLng position) async {
    var message = 'Location updated for diners';
    try {
      await context.read<RestaurantController>().updateLocation(
            restaurantId,
            GeoPoint(latitude: position.latitude, longitude: position.longitude),
          );
    } catch (e) {
      message = 'Failed to update location: $e';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  LatLng _toLatLng(GeoPoint point) => LatLng(point.latitude, point.longitude);
}

class _OwnerMapPanel extends StatelessWidget {
  const _OwnerMapPanel({required this.restaurant, required this.onRecenter});

  final Restaurant restaurant;
  final VoidCallback onRecenter;

  @override
  Widget build(BuildContext context) {
    return Material(
      borderRadius: BorderRadius.circular(24),
      elevation: 12,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              restaurant.name,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'Press & hold on the map to move your pin. This updates user maps instantly.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Lat: ${restaurant.location.latitude.toStringAsFixed(4)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        'Lng: ${restaurant.location.longitude.toStringAsFixed(4)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: onRecenter,
                  icon: const Icon(Icons.my_location),
                  label: const Text('Recenter'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryRed,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

