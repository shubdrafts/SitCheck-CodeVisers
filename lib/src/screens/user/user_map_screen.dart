import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../controllers/restaurant_controller.dart';
import '../../models/geo_point.dart';
import '../../models/occupancy_status.dart';
import '../../models/restaurant.dart';
import '../../services/directions_service.dart';
// NOTE: there are two AppColors classes in this project - app_colors.dart
// and app_theme.dart. primaryRed is defined in the latter.
import '../../theme/app_theme.dart';
import '../../utils/location_utils.dart';
import '../user/restaurant_detail_screen.dart';
import 'widgets/restaurant_card.dart';

/// Map built on flutter_map + OpenStreetMap tiles.
///
/// Replaces google_maps_flutter, which renders a blank grey map unless
/// billing is enabled on the Google Cloud project. OSM tiles need no API
/// key, no billing and no account, so the map works everywhere with nothing
/// to configure. Routing still comes from the backend, which falls back to
/// the keyless OSRM router when Google is unavailable.
class UserMapScreen extends StatefulWidget {
  const UserMapScreen({super.key, this.focusRestaurant});

  /// When set, the screen opens with a back button and immediately routes to
  /// this restaurant. Used by the Directions button on the detail screen; the
  /// map tab inside UserShell passes nothing.
  final Restaurant? focusRestaurant;

  @override
  State<UserMapScreen> createState() => _UserMapScreenState();
}

class _UserMapScreenState extends State<UserMapScreen> {
  final MapController _mapController = MapController();
  final _directionsService = DirectionsService();

  /// Falls back to the Mangaluru area while the restaurant list is loading,
  /// so the map never opens on the wrong continent.
  static const _fallbackCentre = LatLng(12.8991, 74.9876);

  List<LatLng> _routePoints = const [];
  RouteResult? _route;
  Restaurant? _routeTo;
  GeoPoint? _origin;
  bool _loadingRoute = false;
  bool _mapReady = false;
  bool _autoRouted = false;

  @override
  Widget build(BuildContext context) {
    final restaurants = context.watch<RestaurantController>().restaurants;
    final centre = restaurants.isEmpty
        ? _fallbackCentre
        : _toLatLng(restaurants.first.location);

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                // A zero-sized (or non-finite) map makes camera.visibleBounds
                // NaN. PolylineLayer then clamps with math.min(90, NaN) = NaN
                // and trips its own "north <= 90" assertion every frame,
                // flooding the console. This screen sits inside an
                // IndexedStack, where an inactive tab can be laid out at zero
                // size, so just don't build the map until it has real space.
                if (!constraints.maxWidth.isFinite ||
                    !constraints.maxHeight.isFinite ||
                    constraints.maxWidth <= 0 ||
                    constraints.maxHeight <= 0) {
                  return const SizedBox.shrink();
                }
                return FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: centre,
                initialZoom: restaurants.isEmpty ? 12 : 13,
                // flutter_map's camera is UNCONSTRAINED by default, so zooming
                // out far enough makes the visible bounds run past the pole -
                // LatLngBounds then asserts "north latitude can't be bigger
                // than 90" on every frame and floods the console. Constraining
                // the camera edges to +/-90, plus a minZoom floor, keeps the
                // viewport inside the world at any window size.
                cameraConstraint: const CameraConstraint.containLatitude(),
                minZoom: 3,
                maxZoom: 19,
                onMapReady: () {
                  _mapReady = true;
                  final focus = widget.focusRestaurant;
                  if (focus != null && !_autoRouted) {
                    _autoRouted = true;
                    _showRoute(focus);
                  }
                },
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  // OSM's tile usage policy requires identifying the client.
                  userAgentPackageName: 'com.example.sitcheck',
                  maxZoom: 19,
                ),
                if (_routePoints.length >= 2)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: _routePoints,
                        color: AppColors.primaryRed,
                        strokeWidth: 5,
                      ),
                    ],
                  ),
                MarkerLayer(markers: _buildMarkers(restaurants)),
              ],
                );
              },
            ),
            Positioned(
              top: 24,
              left: 24,
              right: 24,
              child: _MapHeader(
                total: restaurants.length,
                showBack: widget.focusRestaurant != null,
                onRecenter: () => _recenter(centre),
              ),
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
            if (_loadingRoute)
              const Positioned(
                bottom: 32,
                left: 24,
                right: 24,
                child: _RouteBanner.loading(),
              )
            else if (_route != null && _routeTo != null)
              Positioned(
                bottom: 32,
                left: 24,
                right: 24,
                child: _RouteBanner(
                  restaurantName: _routeTo!.name,
                  distance: _route!.distanceLabel,
                  duration: _route!.durationLabel,
                  onClear: _clearRoute,
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Marker> _buildMarkers(List<Restaurant> restaurants) {
    final markers = <Marker>[
      for (final restaurant in restaurants)
        Marker(
          point: _toLatLng(restaurant.location),
          width: 44,
          height: 44,
          alignment: Alignment.topCenter,
          child: GestureDetector(
            onTap: () => _openSheet(restaurant),
            child: Icon(Icons.location_on,
                size: 44, color: _markerColour(restaurant.occupancyStatus)),
          ),
        ),
    ];

    final origin = _origin;
    if (origin != null) {
      markers.add(Marker(
        point: _toLatLng(origin),
        width: 30,
        height: 30,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.blue,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
          ),
        ),
      ));
    }
    return markers;
  }

  /// Fetches a route and draws it on THIS map, rather than handing the user
  /// off to an external maps app.
  Future<void> _showRoute(Restaurant restaurant) async {
    setState(() {
      _loadingRoute = true;
      _route = null;
      _routeTo = restaurant;
      _routePoints = const [];
    });

    final origin = await LocationUtils.getCurrentLocation();
    if (!mounted) return;

    if (origin == null) {
      setState(() {
        _loadingRoute = false;
        _routeTo = null;
      });
      _complain('Could not get your location. Check that location is turned on '
          'and the permission is granted.');
      return;
    }

    try {
      final route = await _directionsService.fetchRoute(
        origin: origin,
        destination: restaurant.location,
      );
      if (!mounted) return;

      setState(() {
        _origin = origin;
        _route = route;
        _routePoints = route.points;
        _loadingRoute = false;
      });

      _fitToRoute(route.points);
    } on DirectionsFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingRoute = false;
        _routeTo = null;
      });
      _complain(e.message);
    }
  }

  void _clearRoute() {
    setState(() {
      _route = null;
      _routeTo = null;
      _routePoints = const [];
      _origin = null;
    });
  }

  /// Zooms out far enough to show the whole route, not just its first point.
  void _fitToRoute(List<LatLng> points) {
    if (points.length < 2 || !_mapReady) return;

    final bounds = LatLngBounds.fromPoints(points);

    // A route whose start and end are essentially the same point has a
    // zero-area box; fitting to that asks for infinite zoom. Just centre on it.
    const epsilon = 1e-6;
    if ((bounds.north - bounds.south).abs() < epsilon ||
        (bounds.east - bounds.west).abs() < epsilon) {
      // A box with no height OR no width makes the fit divide by zero and
      // hand back a NaN zoom, which poisons every later bounds calculation.
      _mapController.move(points.first, 15);
      return;
    }

    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.all(56),
        // Clamp both ends: an unbounded fit is the other way to end up with
        // a nonsense zoom.
        minZoom: 3,
        maxZoom: 17,
      ),
    );
  }

  void _complain(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _recenter(LatLng target) {
    if (!_mapReady) return;
    _mapController.move(target, 13);
  }

  void _openSheet(Restaurant restaurant) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      builder: (sheetContext) => _RestaurantBottomSheet(
        restaurant: restaurant,
        onDirections: () {
          // Close the sheet first, or the route and its banner sit behind it.
          Navigator.of(sheetContext).pop();
          _showRoute(restaurant);
        },
        onViewDetails: () {
          Navigator.of(sheetContext).pop();
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RestaurantDetailScreen(restaurant: restaurant),
            ),
          );
        },
      ),
    );
  }

  Color _markerColour(OccupancyStatus status) {
    switch (status) {
      case OccupancyStatus.empty:
        return Colors.green;
      case OccupancyStatus.partial:
        return Colors.orange;
      case OccupancyStatus.full:
        return Colors.red;
    }
  }

  LatLng _toLatLng(GeoPoint point) => LatLng(point.latitude, point.longitude);
}

class _RouteBanner extends StatelessWidget {
  const _RouteBanner({
    required this.restaurantName,
    required this.distance,
    required this.duration,
    required this.onClear,
  }) : isLoading = false;

  const _RouteBanner.loading()
      : restaurantName = '',
        distance = '',
        duration = '',
        onClear = null,
        isLoading = true;

  final String restaurantName;
  final String distance;
  final String duration;
  final VoidCallback? onClear;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        child: isLoading
            ? const Row(
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                  SizedBox(width: 16),
                  Text('Finding the best route...'),
                ],
              )
            : Row(
                children: [
                  const Icon(Icons.directions_car, color: AppColors.primaryRed),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$duration  ·  $distance',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'to $restaurantName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onClear,
                    icon: const Icon(Icons.close),
                    tooltip: 'Clear route',
                  ),
                ],
              ),
      ),
    );
  }
}

class _MapHeader extends StatelessWidget {
  const _MapHeader({
    required this.total,
    required this.onRecenter,
    this.showBack = false,
  });

  final int total;
  final VoidCallback onRecenter;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        padding: EdgeInsets.fromLTRB(showBack ? 8 : 20, 16, 20, 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            if (showBack)
              IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back),
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Live map',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text('$total restaurants nearby'),
              ],
            ),
            const Spacer(),
            IconButton(
              onPressed: onRecenter,
              icon: const Icon(Icons.my_location),
            ),
          ],
        ),
      ),
    );
  }
}

class _RestaurantBottomSheet extends StatelessWidget {
  const _RestaurantBottomSheet({
    required this.restaurant,
    required this.onDirections,
    required this.onViewDetails,
  });

  final Restaurant restaurant;
  final VoidCallback onDirections;
  final VoidCallback onViewDetails;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      restaurant.name,
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      restaurant.cuisine,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: Colors.black54),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.star, size: 18, color: Colors.amber),
                        const SizedBox(width: 4),
                        Text(restaurant.reviewCount == 0
                            ? 'New'
                            : '${restaurant.rating.toStringAsFixed(1)} (${restaurant.reviewCount})'),
                      ],
                    ),
                  ],
                ),
              ),
              OccupancyBadge(status: restaurant.occupancyStatus),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onDirections,
                  icon: const Icon(Icons.navigation_outlined),
                  label: const Text('Directions'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: onViewDetails,
                  icon: const Icon(Icons.info_outline),
                  label: const Text('View details'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
