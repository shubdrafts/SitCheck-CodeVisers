import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/restaurant_controller.dart';
import '../../core/session/session_controller.dart';
import '../../models/booking.dart';
import '../../models/restaurant.dart';
import '../../models/table_slot.dart';
import '../../models/user_role.dart';
import '../../services/booking_service.dart';
import '../auth/auth_decision_screen.dart';
import 'booking_history_screen.dart';
import 'widgets/booking_list.dart';
import 'widgets/occupancy_cards.dart';
import 'widgets/table_overview.dart';

import 'widgets/no_restaurant_placeholder.dart';

class OwnerDashboardScreen extends StatefulWidget {
  const OwnerDashboardScreen({super.key});

  @override
  State<OwnerDashboardScreen> createState() => _OwnerDashboardScreenState();
}

class _OwnerDashboardScreenState extends State<OwnerDashboardScreen> {
  final BookingService _bookingService = BookingService();
  List<OwnerBooking> _bookings = const [];
  bool _isRefreshing = false;
  Timer? _bookingsTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadBookings();
    });
    // Tables update live, so new bookings should appear without a tap too.
    _bookingsTimer =
        Timer.periodic(const Duration(seconds: 5), (_) => _loadBookings());
  }

  @override
  void dispose() {
    _bookingsTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadBookings() async {
    final restaurant = _currentRestaurant();
    if (restaurant == null) return;
    try {
      final bookings = await _bookingService.fetchUpcomingBookings(restaurant.id);
      if (!mounted) return;
      setState(() {
        _bookings = bookings;
      });
    } catch (e) {
      debugPrint('OwnerDashboard: Failed to load bookings: $e');
      if (!mounted) return;
      setState(() => _bookings = const []);
    }
  }

  void _ensureOwner(BuildContext context) {
    final session = context.read<SessionController>().state;
    if (session.isGuest || session.role != UserRole.owner) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthDecisionScreen(role: UserRole.owner)),
        (_) => false,
      );
    }
  }

  Future<void> _handleTableChange(TableSlot table, TableStatus next) async {
    final restaurant = _currentRestaurant();
    if (restaurant == null) return;
    final controller = context.read<RestaurantController>();

    // Only the tapped table matters here. Same rule as RestaurantController:
    // any active booking today holds the table.
    final now = DateTime.now();
    OwnerBooking? activeBooking;
    for (final b in _bookings) {
      final isActive = b.status == BookingStatus.confirmed ||
          b.status == BookingStatus.checkedIn;
      final isThisTable = b.tableLabel == table.label || b.tableLabel == table.id;
      if (isActive && isThisTable && DateUtils.isSameDay(b.time, now)) {
        activeBooking = b;
        break;
      }
    }

    try {
      if (activeBooking != null) {
        final shouldResolve = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Active Booking'),
            content: Text(
              'Table ${table.label} has an active booking for ${activeBooking!.guestName}. '
              'Do you want to complete this booking to free up the table?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Complete Booking'),
              ),
            ],
          ),
        );

        if (shouldResolve != true) {
          // Revert change locally (UI will rebuild with old state)
          if (mounted) setState(() {});
          return;
        }

        await _bookingService.updateBookingStatus(
            activeBooking.id, BookingStatus.completed);
        await _loadBookings();
        await controller.updateTableStatus(
            restaurant.id, table.id, TableStatus.available);
        return;
      }

      await controller.updateTableStatus(restaurant.id, table.id, next);
    } catch (e) {
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update table: $e')),
      );
    }
  }

  /// The signed-in owner's restaurant, or null if there isn't one yet.
  /// Previously this fell back to the id 'owner-1', which resolved to some
  /// other owner's restaurant and made every write silently target it.
  Restaurant? _currentRestaurant() {
    final ownerId = context.read<SessionController>().state.profile?.id;
    if (ownerId == null) return null;
    return context.read<RestaurantController>().getByOwnerIdOrNull(ownerId);
  }

  Future<void> _quickUpdateOccupancy() async {
    setState(() => _isRefreshing = true);

    try {
      final restaurant = _currentRestaurant();
      if (restaurant == null) return;
      final controller = context.read<RestaurantController>();

      // Refresh bookings
      await _loadBookings();

      // Refresh restaurant data from server to get latest table status
      await controller.refreshRestaurant(restaurant.id);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Occupancy updated')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Update failed: ${e.toString()}')),
      );
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _ensureOwner(context);
    final session = context.watch<SessionController>().state;
    final ownerId = session.profile?.id;
    final restaurant = ownerId == null
        ? null
        : context.watch<RestaurantController>().getByOwnerIdOrNull(ownerId);
    if (restaurant == null) return const NoRestaurantPlaceholder();

    return Scaffold(
      appBar: AppBar(
        title: Text(restaurant.name),
        actions: [
          IconButton(
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Profile settings coming soon')),
              );
            },
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Occupancy overview',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          OccupancyCards(restaurant: restaurant),
          const SizedBox(height: 24),
          TableOverview(
            // Bookings are already merged in by RestaurantController, so this
            // always agrees with the cards above. A fresh list each build lets
            // a cancelled tap revert.
            tables: List.of(restaurant.tables),
            onChanged: _handleTableChange,
          ),
          const SizedBox(height: 24),
          BookingList(
            bookings: _bookings
                .map((b) => b.copyWith(tableLabel: restaurant.labelFor(b.tableLabel)))
                .toList(),
            onStatusChanged: (id, status) async {
              try {
                await _bookingService.updateBookingStatus(id, status);
                
                // Auto-update table occupancy when booking is confirmed
                if (status == BookingStatus.confirmed) {
                  final booking = _bookings.firstWhere((b) => b.id == id);
                  final restaurant = _currentRestaurant();
                  if (restaurant == null) return;
                  final controller = context.read<RestaurantController>();

                  final updatedTables = restaurant.tables.map((table) {
                    if (table.id == booking.tableLabel || table.label == booking.tableLabel) {
                      return table.copyWith(
                        status: TableStatus.occupied,
                        lastUpdated: DateTime.now(),
                      );
                    }
                    return table;
                  }).toList();
                  
                  await controller.updateTables(restaurant.id, updatedTables);
                }
                
                await _loadBookings();
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Failed to update booking: ${e.toString()}')),
                );
              }
            },
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => BookingHistoryScreen(restaurantId: restaurant.id),
                ),
              );
            },
            icon: const Icon(Icons.history),
            label: const Text('View booking history'),
          ),
          const SizedBox(height: 48),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isRefreshing ? null : _quickUpdateOccupancy,
        icon: _isRefreshing
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh),
        label: Text(_isRefreshing ? 'Updating...' : 'Quick update'),
      ),
    );
  }
}