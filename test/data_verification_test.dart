import 'package:flutter_test/flutter_test.dart';
import 'package:sitcheck/src/data/mock_restaurants.dart';
import 'package:sitcheck/src/models/profile.dart';
import 'package:sitcheck/src/models/table_slot.dart';
import 'package:sitcheck/src/models/user_role.dart';

// NOTE: this file used to instantiate RestaurantController directly, which
// reaches Supabase.instance in a field initializer and therefore threw
// "You must initialize the supabase instance" in every test run. It also
// asserted restaurants[0].id == 'village-restaurant', while the mock data
// uses UUIDs - so that expectation could never have held either. Those two
// tests are replaced below with ones that exercise real logic without
// needing a live Supabase client.

void main() {
  test('mock restaurant names and addresses line up', () {
    expect(mockRestaurants[0].name, 'Village Restaurant');
    expect(mockRestaurants[1].name, 'Naadu Restaurant');
    expect(mockRestaurants[2].name, 'Hotel Sai Palace');

    expect(mockRestaurants[0].address, contains('Village Restaurant'));
    expect(mockRestaurants[1].address, contains('Naadu Restaurant'));
    expect(mockRestaurants[2].address, contains('Hotel Sai Palace'));
  });

  group('Profile.fromJson', () {
    test('survives null email and name', () {
      // profiles.email / .name are nullable columns; the sign-up trigger can
      // insert a row before either is known. Unconditional casts here used to
      // throw a TypeError and break sign-in.
      final profile = Profile.fromJson({
        'id': 'e6b1c2d4-0000-4000-8000-000000000001',
        'email': null,
        'name': null,
        'role': null,
      });

      expect(profile.email, '');
      expect(profile.name, '');
      expect(profile.role, UserRole.user);
    });

    test('reads the owner role', () {
      final profile = Profile.fromJson({
        'id': 'e6b1c2d4-0000-4000-8000-000000000002',
        'email': 'owner@example.com',
        'name': 'Owner',
        'role': 'owner',
      });

      expect(profile.role, UserRole.owner);
    });

    test('round-trips through toJson with the camelCase column names', () {
      const profile = Profile(
        id: 'e6b1c2d4-0000-4000-8000-000000000003',
        email: 'diner@example.com',
        name: 'Diner',
        role: UserRole.user,
        phoneNumber: '555',
        profilePhoto: 'https://example.com/a.jpg',
      );

      final json = profile.toJson();
      // These keys are quoted camelCase in Postgres; renaming them here
      // silently breaks profile saves.
      expect(json.containsKey('phoneNumber'), isTrue);
      expect(json.containsKey('profilePhoto'), isTrue);
      expect(Profile.fromJson(json).phoneNumber, '555');
    });
  });

  test('restaurant table counters agree with the table list', () {
    final restaurant = mockRestaurants[0];
    expect(
      restaurant.availableTables + restaurant.reservedTables + restaurant.occupiedTables,
      restaurant.totalTables,
    );
    expect(restaurant.totalTables, restaurant.tables.length);
  });

  test('TableSlot.copyWith only changes what it is given', () {
    const slot = TableSlot(
      id: 't1',
      label: 'T1',
      seats: 4,
      status: TableStatus.available,
    );

    final updated = slot.copyWith(status: TableStatus.occupied);
    expect(updated.status, TableStatus.occupied);
    expect(updated.id, 't1');
    expect(updated.label, 'T1');
    expect(updated.seats, 4);
  });
}
