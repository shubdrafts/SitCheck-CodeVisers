import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/geo_point.dart';
import '../models/occupancy_status.dart';
import '../models/restaurant.dart';
import '../models/review.dart';
import '../models/table_slot.dart';

class RestaurantService {
  final SupabaseClient _client = Supabase.instance.client;

  /// Fetch all restaurants from Supabase
  Future<List<Restaurant>> fetchRestaurants() async {
    try {
      final response = await _client
          .from('restaurants')
          .select()
          .order('updated_at', ascending: false);

      return (response as List)
          .map((json) => _restaurantFromJson(json))
          .toList();
    } catch (e) {
      debugPrint('RestaurantService: Failed to fetch restaurants: $e');
      return [];
    }
  }

  /// Fetch a single restaurant by ID
  Future<Restaurant?> fetchRestaurantById(String id) async {
    try {
      final response = await _client
          .from('restaurants')
          .select('*, reviews(*)')
          .eq('id', id)
          .maybeSingle();

      if (response == null) return null;
      await _attachReviewAuthors(response);
      return _restaurantFromJson(response);
    } catch (e) {
      debugPrint('RestaurantService: Failed to fetch restaurant $id: $e');
      return null;
    }
  }

  /// Fetch restaurant by owner ID
  Future<Restaurant?> fetchRestaurantByOwnerId(String ownerId) async {
    try {
      final response = await _client
          .from('restaurants')
          .select('*, reviews(*)')
          .eq('owner_id', ownerId)
          .maybeSingle();

      if (response == null) return null;
      await _attachReviewAuthors(response);
      return _restaurantFromJson(response);
    } catch (e) {
      debugPrint('RestaurantService: Failed to fetch restaurant for owner $ownerId: $e');
      return null;
    }
  }

  /// Fills in each review's author name.
  ///
  /// reviews.user_id references auth.users, not public.profiles, so PostgREST
  /// cannot embed `profiles(name)` inside `reviews(...)` - asking for it fails
  /// the whole restaurant query. The names are looked up separately instead,
  /// from the review_authors view: profiles itself is private to its owner.
  Future<void> _attachReviewAuthors(Map<String, dynamic> restaurant) async {
    final reviews = (restaurant['reviews'] as List?) ?? const [];
    final userIds =
        reviews.map((r) => r['user_id']).whereType<String>().toSet().toList();
    if (userIds.isEmpty) return;
    try {
      final profiles = await _client
          .from('review_authors')
          .select('id, name')
          .inFilter('id', userIds);
      final names = {for (final p in profiles) p['id']: p['name']};
      for (final review in reviews) {
        review['profiles'] = <String, dynamic>{'name': names[review['user_id']]};
      }
    } catch (e) {
      // Non-fatal: the reviews still show, as 'Anonymous'.
      debugPrint('RestaurantService: Failed to fetch review authors: $e');
    }
  }

  /// Create a new restaurant and return the id Postgres assigned it.
  ///
  /// The 'id' column is `uuid default gen_random_uuid()`, so we deliberately
  /// do NOT send one - the caller has no way to mint a valid UUID and any
  /// home-made string (e.g. a millisecondsSinceEpoch value) is rejected by
  /// Postgres with "invalid input syntax for type uuid".
  Future<String> createRestaurant(Restaurant restaurant) async {
    try {
      final payload = _restaurantToJson(restaurant)..remove('id');
      final inserted =
          await _client.from('restaurants').insert(payload).select('id').single();
      return inserted['id'] as String;
    } catch (e) {
      debugPrint('RestaurantService: Failed to create restaurant: $e');
      rethrow;
    }
  }

  /// Update an existing restaurant
  Future<void> updateRestaurant(String id, Restaurant restaurant) async {
    try {
      await _client
          .from('restaurants')
          .update(_restaurantToJson(restaurant))
          .eq('id', id);
    } catch (e) {
      debugPrint('RestaurantService: Failed to update restaurant: $e');
      rethrow;
    }
  }

  /// Update restaurant tables
  Future<void> updateRestaurantTables(String id, List<TableSlot> tables) async {
    try {
      await _client.from('restaurants').update({
        'tables': tables.map((t) => _tableToJson(t)).toList(),
        'occupancy_status': _deriveOccupancyStatus(tables).name,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', id);
    } catch (e) {
      debugPrint('RestaurantService: Failed to update tables: $e');
      rethrow;
    }
  }

  /// Update restaurant location
  Future<void> updateRestaurantLocation(String id, GeoPoint location) async {
    try {
      await _client.from('restaurants').update({
        'location_lat': location.latitude,
        'location_lng': location.longitude,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', id);
    } catch (e) {
      debugPrint('RestaurantService: Failed to update location: $e');
      rethrow;
    }
  }

  /// Update restaurant details
  Future<void> updateRestaurantDetails(
    String id, {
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
      final Map<String, dynamic> updates = {
        'updated_at': DateTime.now().toIso8601String(),
      };

      if (name != null) updates['name'] = name;
      if (cuisine != null) updates['cuisine'] = cuisine;
      if (description != null) updates['description'] = description;
      if (priceRange != null) updates['price_range'] = priceRange;
      if (bannerImage != null) updates['banner_image'] = bannerImage;
      if (menuImages != null) updates['menu_images'] = menuImages;
      if (specialties != null) updates['specialties'] = specialties;
      if (address != null) updates['address'] = address;

      await _client.from('restaurants').update(updates).eq('id', id);
    } catch (e) {
      debugPrint('RestaurantService: Failed to update details: $e');
      rethrow;
    }
  }

  /// Add a review
  Future<void> addReview(String restaurantId, Review review) async {
    try {
      final json = review.toJson();
      json['restaurant_id'] = restaurantId;
      await _client.from('reviews').insert(json);
    } catch (e) {
      debugPrint('RestaurantService: Failed to add review: $e');
      rethrow;
    }
  }

  // Helper methods for JSON conversion
  Restaurant _restaurantFromJson(Map<String, dynamic> json) {
    List<TableSlot> parseTables(dynamic tablesJson) {
      if (tablesJson == null) return [];
      if (tablesJson is String) {
        try {
          final decoded = jsonDecode(tablesJson) as List;
          return decoded
              .map((t) => _tableFromJson(t as Map<String, dynamic>))
              .toList();
        } catch (e) {
          debugPrint('Error parsing tables JSON: $e');
          return [];
        }
      }
      if (tablesJson is List) {
        return tablesJson
            .map((t) => _tableFromJson(t as Map<String, dynamic>))
            .toList();
      }
      return [];
    }

    List<String> parseStringList(dynamic listJson) {
      if (listJson == null) return [];
      if (listJson is String) {
        try {
          return (jsonDecode(listJson) as List).cast<String>();
        } catch (e) {
          debugPrint('Error parsing string list JSON: $e');
          return [];
        }
      }
      if (listJson is List) {
        return listJson.cast<String>();
      }
      return [];
    }

    final parsedReviews = (json['reviews'] as List?)
            ?.map((r) => Review.fromJson(r as Map<String, dynamic>))
            .toList() ??
        const <Review>[];

    return Restaurant(
      id: json['id'] as String,
      ownerId: json['owner_id'] as String,
      name: json['name'] as String,
      cuisine: json['cuisine'] as String? ?? '',
      description: json['description'] as String? ?? '',
      priceRange: json['price_range'] as String? ?? '',
      address: json['address'] as String? ?? '',
      location: GeoPoint(
        latitude: (json['location_lat'] as num?)?.toDouble() ?? 0.0,
        longitude: (json['location_lng'] as num?)?.toDouble() ?? 0.0,
      ),
      bannerImage: json['banner_image'] as String? ?? '',
      menuImages: parseStringList(json['menu_images']),
      specialties: parseStringList(json['specialties']),
      tables: parseTables(json['tables']),
      occupancyStatus: OccupancyStatus.values.firstWhere(
        (e) => e.name == (json['occupancy_status'] as String? ?? 'empty'),
        orElse: () => OccupancyStatus.empty,
      ),
      // distanceKm is filled in by the UI from the device's location
      // (UserHomeScreen -> LocationUtils), so it starts at zero here.
      distanceKm: 0.0,
      rating: _averageRating(parsedReviews),
      reviewCount: parsedReviews.length,
      reviews: parsedReviews,
    );
  }

  Map<String, dynamic> _restaurantToJson(Restaurant restaurant) {
    return {
      'id': restaurant.id,
      'owner_id': restaurant.ownerId,
      'name': restaurant.name,
      'cuisine': restaurant.cuisine,
      'description': restaurant.description,
      'price_range': restaurant.priceRange,
      'address': restaurant.address,
      'location_lat': restaurant.location.latitude,
      'location_lng': restaurant.location.longitude,
      'banner_image': restaurant.bannerImage,
      'menu_images': restaurant.menuImages,
      'specialties': restaurant.specialties,
      'tables': restaurant.tables.map((t) => _tableToJson(t)).toList(),
      'occupancy_status': restaurant.occupancyStatus.name,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  static TableStatus? _statusFromName(Object? name) {
    for (final status in TableStatus.values) {
      if (status.name == name) return status;
    }
    return null;
  }

  TableSlot _tableFromJson(Map<String, dynamic> json) {
    final table = TableSlot(
      id: json['id'] as String,
      label: json['label'] as String,
      seats: json['seats'] as int,
      status: _statusFromName(json['status']) ?? TableStatus.available,
      lastUpdated: json['last_updated'] != null
          ? DateTime.parse(json['last_updated'] as String)
          : DateTime.now(),
      demoAt: DateTime.tryParse(json['demo_at'] as String? ?? ''),
      beforeDemo: _statusFromName(json['before_demo']),
    );
    if (table.demoAt == null || table.isDemoLive) return table;
    // The video was closed without a clean stop: it is over all the same.
    return TableSlot(
      id: table.id,
      label: table.label,
      seats: table.seats,
      status: table.beforeDemo ?? table.status,
      lastUpdated: table.lastUpdated,
    );
  }

  Map<String, dynamic> _tableToJson(TableSlot table) {
    return {
      'id': table.id,
      'label': table.label,
      'seats': table.seats,
      'status': table.status.name,
      'last_updated': table.lastUpdated?.toIso8601String() ?? DateTime.now().toIso8601String(),
      if (table.demoAt != null)
        'demo_at': table.demoAt!.toUtc().toIso8601String(),
      if (table.beforeDemo != null) 'before_demo': table.beforeDemo!.name,
    };
  }

  /// Mean of the joined reviews. Returns 0 when there are none, so the UI
  /// can show "no reviews yet" instead of an invented score - the previous
  /// code hardcoded 4.5 for every restaurant regardless of its reviews.
  double _averageRating(List<Review> reviews) {
    if (reviews.isEmpty) return 0;
    final sum = reviews.fold<double>(0, (total, r) => total + r.rating);
    return sum / reviews.length;
  }

  OccupancyStatus _deriveOccupancyStatus(List<TableSlot> tables) {
    if (tables.isEmpty) return OccupancyStatus.empty;
    final occupied =
        tables.where((table) => table.status == TableStatus.occupied).length;
    final ratio = occupied / tables.length;
    if (ratio < 0.3) return OccupancyStatus.empty;
    if (ratio < 0.7) return OccupancyStatus.partial;
    return OccupancyStatus.full;
  }

  /// Aggregated review stats for every restaurant, keyed by restaurant id.
  ///
  /// The realtime .stream() below delivers RAW `restaurants` rows - it cannot
  /// carry a joined reviews[] array the way fetchRestaurantById() does - so
  /// the home feed had no way to know a restaurant's rating and showed
  /// "0.0 (0)" for all of them. The controller merges this in per stream
  /// event. Backed by the restaurant_ratings view in supabase/01_setup.sql.
  Future<Map<String, ({double rating, int count})>> fetchRatings() async {
    try {
      final response = await _client
          .from('restaurant_ratings')
          .select('restaurant_id, avg_rating, review_count');

      final result = <String, ({double rating, int count})>{};
      for (final row in (response as List)) {
        final id = row['restaurant_id'] as String?;
        if (id == null) continue;
        result[id] = (
          rating: (row['avg_rating'] as num?)?.toDouble() ?? 0,
          count: (row['review_count'] as num?)?.toInt() ?? 0,
        );
      }
      return result;
    } catch (e) {
      // Non-fatal: the feed still renders, just without aggregate ratings.
      debugPrint('RestaurantService: Failed to fetch ratings: $e');
      return const {};
    }
  }

  /// Stream of all restaurants for real-time updates
  Stream<List<Restaurant>> getRestaurantsStream() {
    return _client
        .from('restaurants')
        .stream(primaryKey: ['id'])
        .order('updated_at', ascending: false)
        .map((data) => data.map((json) => _restaurantFromJson(json)).toList());
  }
}
