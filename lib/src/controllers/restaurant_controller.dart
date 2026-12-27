import 'dart:async';
import 'package:flutter/foundation.dart';

import '../models/geo_point.dart';
import '../models/restaurant.dart';
import '../models/review.dart';
import '../models/table_slot.dart';
import '../models/booking.dart';
import '../services/booking_service.dart';
import '../services/restaurant_service.dart';

class RestaurantController extends ChangeNotifier {
  RestaurantController() {
    _loadRestaurants();
  }

  final RestaurantService _service = RestaurantService();
  final List<Restaurant> _restaurants = [];
  bool _isLoading = true;

  StreamSubscription<List<Restaurant>>? _subscription;
  Timer? _pollTimer;

  /// How often to re-read restaurants as a backstop.
  ///
  /// The primary path is Supabase Realtime, but that only broadcasts for
  /// tables in the supabase_realtime publication - easy to miss when setting
  /// up a fresh project, and the symptom (live occupancy silently not
  /// updating) is exactly the thing you don't want to discover mid-demo.
  /// One lightweight query on the detector's own 2s cadence makes the camera
  /// feed visible either way, and keeps the app in step with the numbers
  /// printed in the detector console.
  static const _pollInterval = Duration(seconds: 2);

  List<Restaurant> get restaurants => List.unmodifiable(_restaurants);
  bool get isLoading => _isLoading;

  @override
  void dispose() {
    _subscription?.cancel();
    _pollTimer?.cancel();
    super.dispose();
  }

  /// Re-reads restaurants and merges bookings + ratings, without touching the
  /// realtime subscription.
  Future<void> _poll() async {
    try {
      final fetched = await _service.fetchRestaurants();
      if (fetched.isEmpty) return;
      await _applyFetched(fetched);
    } catch (e) {
      debugPrint('RestaurantController: poll failed: $e');
    }
  }

  Future<void> _applyFetched(List<Restaurant> fetched) async {
    final ratings = await _service.fetchRatings();
    final merged = <Restaurant>[];
    for (final restaurant in fetched) {
      final withBookings = await _mergeBookingsIntoRestaurant(restaurant);
      final stats = ratings[restaurant.id];
      // List/stream rows never carry reviews, so keep the ones already loaded
      // by refreshRestaurant() - otherwise every poll would blank them.
      final withReviews = withBookings.copyWith(
        reviews: getByIdOrNull(restaurant.id)?.reviews,
      );
      merged.add(stats == null
          ? withReviews
          : withReviews.copyWith(rating: stats.rating, reviewCount: stats.count));
    }
    _restaurants
      ..clear()
      ..addAll(merged);
    _isLoading = false;
    notifyListeners();
  }

  Future<void> _loadRestaurants() async {
    _isLoading = true;
    notifyListeners();

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _poll());

    _subscription?.cancel();
    _subscription = _service.getRestaurantsStream().listen(
      (fetched) async {
        // NOTE: this used to try to auto-seed mockRestaurants whenever the
        // table came back empty. That could never succeed - the mock rows
        // carry owner_ids like 'owner-1', which are neither valid uuids nor
        // real auth.users - and because the branch never cleared _isLoading
        // an empty restaurants table left both shells spinning forever.
        // An empty list is now just an empty list: OwnerShell shows the
        // setup screen, and the diner feed shows its empty state.
        try {
          await _applyFetched(fetched);
        } catch (e) {
          debugPrint('RestaurantController: Failed to merge bookings: $e');
          _isLoading = false;
          notifyListeners();
        }
      },
      onError: (e) {
        debugPrint('RestaurantController: Stream error: $e');
        _isLoading = false;
        notifyListeners();
      },
    );
  }

  Future<Restaurant> _mergeBookingsIntoRestaurant(Restaurant restaurant) async {
    try {
      final bookingService = BookingService();
      final activeBookings = await bookingService.fetchActiveBookings(restaurant.id);
      
      if (activeBookings.isEmpty) return restaurant;

      final updatedTables = restaurant.tables.map((table) {
        if (table.isDemoLive) return table;

        // Find if there's an active booking for this table
        final booking = activeBookings.firstWhere(
          (b) => b.tableLabel == table.id || b.tableLabel == table.label,
          orElse: () => OwnerBooking(
            id: '',
            guestName: '',
            partySize: 0,
            tableLabel: '',
            time: DateTime.now(),
            status: BookingStatus.pending,
          ),
        );

        if (booking.id.isNotEmpty) {
          // Map booking status to table status
          TableStatus newStatus;
          if (booking.status == BookingStatus.checkedIn) {
            newStatus = TableStatus.occupied;
          } else if (booking.status == BookingStatus.confirmed) {
            newStatus = TableStatus.reserved;
          } else {
            newStatus = table.status;
          }
          
          return table.copyWith(
            status: newStatus,
            lastUpdated: DateTime.now(),
          );
        }
        return table;
      }).toList();

      return restaurant.copyWith(tables: updatedTables);
    } catch (e) {
      debugPrint('RestaurantController: Failed to merge bookings: $e');
      return restaurant;
    }
  }

  /// Manually refresh restaurant data from the server
  Future<void> refresh() async {
    await _loadRestaurants();
  }

  /// Refresh a specific restaurant from the server
  Future<void> refreshRestaurant(String restaurantId) async {
    try {
      final updated = await _service.fetchRestaurantById(restaurantId);
      if (updated != null) {
        final withBookings = await _mergeBookingsIntoRestaurant(updated);
        _updateRestaurant(restaurantId, (_) => withBookings);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('RestaurantController: Failed to refresh restaurant: $e');
      rethrow;
    }
  }

  // Both lookups used to fall back to _restaurants.first on a miss. That
  // silently handed the caller SOMEBODY ELSE'S restaurant - which is how an
  // owner with no venue ended up editing another owner's row, and why banner
  // uploads then failed: the storage path was built from a restaurant id the
  // uploader doesn't own, so the RLS check rejected it.
  Restaurant? getByIdOrNull(String id) {
    for (final restaurant in _restaurants) {
      if (restaurant.id == id) return restaurant;
    }
    return null;
  }

  Restaurant getById(String id) {
    final match = getByIdOrNull(id);
    if (match == null) {
      throw StateError('No restaurant with id "$id"');
    }
    return match;
  }

  Restaurant getByOwnerId(String ownerId) {
    final match = getByOwnerIdOrNull(ownerId);
    if (match == null) {
      throw StateError('No restaurant owned by "$ownerId"');
    }
    return match;
  }

  Restaurant? getByOwnerIdOrNull(String ownerId) {
    for (final restaurant in _restaurants) {
      if (restaurant.ownerId == ownerId) return restaurant;
    }
    return null;
  }

  Future<void> updateTables(String restaurantId, List<TableSlot> tables) async {
    // Optimistic update
    _updateRestaurant(restaurantId, (r) => r.copyWith(tables: tables));

    try {
      await _service.updateRestaurantTables(restaurantId, tables);
      await refreshRestaurant(restaurantId);
    } catch (e) {
      debugPrint('RestaurantController: Failed to update tables: $e');
      // Revert optimistic update on failure (optional, but good practice)
      // For now, we rely on the next refresh to fix it, or we could fetch the old state.
      // Since we don't have the old state easily here without fetching, we'll just rethrow.
      // A more robust solution would be to pass the old tables or fetch them before update.
      rethrow;
    }
  }

  Future<void> addTable(String restaurantId, TableSlot table) async {
    final currentRestaurant = getById(restaurantId);
    final optimisticTables = [...currentRestaurant.tables, table];
    _updateRestaurant(restaurantId, (r) => r.copyWith(tables: optimisticTables));
    
    try {
      final freshRestaurant = await _service.fetchRestaurantById(restaurantId);
      if (freshRestaurant == null) throw Exception('Restaurant not found');
      
      final updatedTables = [...freshRestaurant.tables, table];
      await _service.updateRestaurantTables(restaurantId, updatedTables);
      
      // Refresh to merge bookings
      await refreshRestaurant(restaurantId);
    } catch (e) {
      _updateRestaurant(restaurantId, (r) => r.copyWith(tables: currentRestaurant.tables));
      rethrow;
    }
  }

  Future<void> removeTable(String restaurantId, String tableId) async {
    final currentRestaurant = getById(restaurantId);
    final optimisticTables =
        currentRestaurant.tables.where((table) => table.id != tableId).toList();
    _updateRestaurant(restaurantId, (r) => r.copyWith(tables: optimisticTables));

    try {
      final freshRestaurant = await _service.fetchRestaurantById(restaurantId);
      if (freshRestaurant == null) throw Exception('Restaurant not found');

      final updatedTables =
          freshRestaurant.tables.where((table) => table.id != tableId).toList();

      await _service.updateRestaurantTables(restaurantId, updatedTables);
      
      // Refresh to merge bookings
      await refreshRestaurant(restaurantId);
    } catch (e) {
      _updateRestaurant(restaurantId, (r) => r.copyWith(tables: currentRestaurant.tables));
      rethrow;
    }
  }

  Future<void> updateLocation(String restaurantId, GeoPoint location) async {
    try {
      await _service.updateRestaurantLocation(restaurantId, location);
      await refreshRestaurant(restaurantId);
    } catch (e) {
      debugPrint('RestaurantController: Failed to update location: $e');
      rethrow;
    }
  }

  Future<void> updateDetails(
    String restaurantId, {
    String? name,
    String? cuisine,
    String? description,
    String? priceRange,
    String? bannerImage,
    List<String>? menuImages,
    List<String>? specialties,
    String? address,
  }) async {
    try {
      await _service.updateRestaurantDetails(
        restaurantId,
        name: name,
        cuisine: cuisine,
        description: description,
        priceRange: priceRange,
        bannerImage: bannerImage,
        menuImages: menuImages,
        specialties: specialties,
        address: address,
      );
      
      await refreshRestaurant(restaurantId);
    } catch (e) {
      debugPrint('RestaurantController: Failed to update details: $e');
      rethrow;
    }
  }

  Future<void> addReview(String restaurantId, Review review) async {
    try {
      await _service.addReview(restaurantId, review);
      await refreshRestaurant(restaurantId);
    } catch (e) {
      debugPrint('RestaurantController: Failed to add review: $e');
      rethrow;
    }
  }

  Future<void> updateTableStatus(
    String restaurantId,
    String tableId,
    TableStatus newStatus,
  ) {
    return _updateSingleTable(
      restaurantId,
      tableId,
      (table) => table.copyWith(
        status: newStatus,
        lastUpdated: DateTime.now(),
        // The owner has the last word: a change made while the demo video
        // plays is what stays once it stops.
        beforeDemo: table.isDemoLive ? newStatus : null,
      ),
    );
  }

  /// Changes one table and leaves the others exactly as the server has them.
  ///
  /// The in-memory tables have booking statuses merged on top, so writing that
  /// whole list back would store "reserved" on tables nobody touched.
  Future<void> _updateSingleTable(
    String restaurantId,
    String tableId,
    TableSlot Function(TableSlot table) change,
  ) async {
    List<TableSlot> apply(List<TableSlot> tables) =>
        tables.map((t) => t.id == tableId ? change(t) : t).toList();

    _updateRestaurant(restaurantId, (r) => r.copyWith(tables: apply(r.tables)));
    try {
      final fresh = await _service.fetchRestaurantById(restaurantId);
      if (fresh == null) throw Exception('Restaurant not found');
      await _service.updateRestaurantTables(restaurantId, apply(fresh.tables));
    } finally {
      await refreshRestaurant(restaurantId);
    }
  }

  Future<void> updateTableMetadata(
    String restaurantId, {
    required String tableId,
    String? label,
    int? seats,
  }) {
    return _updateSingleTable(
      restaurantId,
      tableId,
      (table) => table.copyWith(label: label, seats: seats),
    );
  }

  void _updateRestaurant(
    String restaurantId,
    Restaurant Function(Restaurant restaurant) transform,
  ) {
    final index =
        _restaurants.indexWhere((restaurant) => restaurant.id == restaurantId);
    if (index == -1) return;
    final updated = transform(_restaurants[index]);
    _restaurants[index] = updated;
    notifyListeners();
  }
}

