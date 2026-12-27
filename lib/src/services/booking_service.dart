import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/booking.dart';

class BookingService {
  final SupabaseClient _client = Supabase.instance.client;
  final DateFormat _dateFormatter = DateFormat('yyyy-MM-dd');
  final DateFormat _timeFormatter = DateFormat('HH:mm');

  Future<String> createBooking({
    String? userId,
    required String restaurantId,
    required String tableId,
    required String guestName,
    required String guestPhone,
    required int partySize,
    required DateTime bookingDateTime,
    String? imagePath,
    String? notes,
    String? paymentId,
    String? paymentStatus,
    int? amountPaise,
  }) async {
    final date = _dateFormatter.format(bookingDateTime);
    final time = _timeFormatter.format(bookingDateTime);
    final slotKey = '$date|$time';

    try {
      // 1. Insert booking into Supabase
      final response = await _client.from('bookings').insert({
        'user_id': userId,
        'restaurant_id': restaurantId,
        'table_id': tableId,
        'guest_name': guestName,
        'guest_phone': guestPhone,
        'guest_count': partySize,
        'booking_date': date,
        'booking_time': time,
        'slot_key': slotKey,
        'status': BookingStatus.confirmed.name, // Auto-confirm for now
        'image_path': imagePath,
        'notes': notes,
        // Razorpay demo payment. 'unpaid' when the flow ran without a
        // gateway; amount is in paise (Rs.200 -> 20000).
        'payment_id': paymentId,
        'payment_status': paymentStatus ?? 'unpaid',
        'amount_paise': amountPaise,
      }).select().single();

      // 2. Update restaurant table status to 'occupied' in the JSON column
      // We need to fetch the current restaurant, find the table, update its status, and save back.
      final restaurantData = await _client
          .from('restaurants')
          .select('tables, occupancy_status')
          .eq('id', restaurantId)
          .single();

      // The tables column is the live, right-now status - a booking for
      // another day must not touch it.
      if (date != _dateFormatter.format(DateTime.now())) {
        return response['id'].toString();
      }

      final List<dynamic> tablesJson = restaurantData['tables'] ?? [];
      final updatedTables = tablesJson.map((t) {
        if (t['id'] == tableId || t['label'] == tableId) {
          return {
            ...t,
            'status': 'reserved',
            'last_updated': DateTime.now().toIso8601String(),
          };
        }
        return t;
      }).toList();

      await _client.from('restaurants').update({
        'tables': updatedTables,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', restaurantId);

      return response['id'].toString();
    } catch (e) {
      debugPrint('BookingService: Failed to create booking: $e');
      rethrow;
    }
  }

  Future<List<OwnerBooking>> fetchUpcomingBookings(String restaurantId) async {
    try {
      final now = DateTime.now();
      final today = _dateFormatter.format(now);
      
      final response = await _client
          .from('bookings')
          .select()
          .eq('restaurant_id', restaurantId)
          .gte('booking_date', today)
          .order('booking_date', ascending: true)
          .order('booking_time', ascending: true);

      return (response as List).map((row) => _mapToOwnerBooking(row)).toList();
    } catch (e) {
      debugPrint('BookingService: Failed to fetch upcoming bookings: $e');
      return [];
    }
  }

  Future<List<OwnerBooking>> fetchBookingHistory(String restaurantId) async {
    try {
      final now = DateTime.now();
      final today = _dateFormatter.format(now);

      final response = await _client
          .from('bookings')
          .select()
          .eq('restaurant_id', restaurantId)
          .lte('booking_date', today)
          .order('booking_date', ascending: false)
          .order('booking_time', ascending: false)
          .limit(50);

      final bookings = (response as List).map((row) => _mapToOwnerBooking(row)).toList();
      
      return bookings.where((b) => b.time.isBefore(now)).toList();
    } catch (e) {
      debugPrint('BookingService: Failed to fetch booking history: $e');
      return [];
    }
  }

  Future<void> updateBookingStatus(String bookingId, BookingStatus status) async {
    try {
      await _client.from('bookings').update({
        'status': status.name,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', bookingId);
    } catch (e) {
      debugPrint('BookingService: Failed to update booking status: $e');
      rethrow;
    }
  }

  Future<List<OwnerBooking>> fetchActiveBookings(String restaurantId) async {
    try {
      final now = DateTime.now();
      final today = _dateFormatter.format(now);
      
      // The bookings table returns every row to the owner but only their own
      // rows to a diner, so it is combined with the public view below rather
      // than used instead of it - otherwise a diner with a booking today would
      // stop seeing everyone else's.
      final bookings = <String, OwnerBooking>{};
      try {
        final response = await _client
            .from('bookings')
            .select()
            .eq('restaurant_id', restaurantId)
            .eq('booking_date', today)
            .inFilter('status', ['confirmed', 'reserved', 'occupied', 'checkedIn']);
        
        for (final row in response as List) {
          final booking = _mapToOwnerBooking(row);
          bookings[booking.id] = booking;
        }
      } catch (_) {
        // Ignore error and rely on the public view
      }

      // public_bookings view (works for everyone)
      final publicResponse = await _client
          .from('public_bookings')
          .select()
          .eq('restaurant_id', restaurantId)
          .eq('booking_date', today);

      for (final row in publicResponse as List) {
        final booking = _mapToOwnerBooking(row);
        bookings.putIfAbsent(booking.id, () => booking);
      }
      return bookings.values.toList();
    } catch (e) {
      debugPrint('BookingService: Failed to fetch active bookings: $e');
      return [];
    }
  }

  /// Table ids/labels already booked at [restaurantId] on [date]. Throws on
  /// failure so the caller never mistakes "unknown" for "everything is free".
  Future<Set<String>> fetchBookedTables(String restaurantId, DateTime date) async {
    final response = await _client
        .from('public_bookings')
        .select('table_label')
        .eq('restaurant_id', restaurantId)
        .eq('booking_date', _dateFormatter.format(date));
    return response.map((row) => row['table_label']).whereType<String>().toSet();
  }

  OwnerBooking _mapToOwnerBooking(Map<String, dynamic> row) {
    final date = row['booking_date'] as String? ?? '';
    final time = row['booking_time'] as String? ?? '00:00';
    final combined = '$date $time';
    final timestamp =
        DateFormat('yyyy-MM-dd HH:mm').tryParse(combined) ?? DateTime.now();

    return OwnerBooking(
      id: row['id'].toString(),
      guestName: row['guest_name'] as String? ?? 'Guest',
      partySize: (row['guest_count'] as int?) ?? 1,
      tableLabel: (row['table_label'] ?? row['table_id'] ?? '') as String,
      time: timestamp,
      status: _bookingStatusFromString(row['status'] as String? ?? 'pending'),
      guestPhone: row['guest_phone'] as String?,
      imagePath: row['image_path'] as String?,
    );
  }

  BookingStatus _bookingStatusFromString(String value) {
    switch (value) {
      case 'confirmed':
      case 'reserved':
        return BookingStatus.confirmed;
      case 'occupied':
      case 'checkedIn':
        return BookingStatus.checkedIn;
      case 'cancelled':
        return BookingStatus.cancelled;
      case 'completed':
        return BookingStatus.completed;
      default:
        return BookingStatus.pending;
    }
  }
}