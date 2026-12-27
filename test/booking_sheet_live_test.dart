import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sitcheck/src/controllers/restaurant_controller.dart';
import 'package:sitcheck/src/screens/user/widgets/booking_sheet.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// A stand-in server: `status` is what the owner has set on each table.
final status = {'t1': 'occupied', 't2': 'occupied', 't3': 'available'};
final posts = <String>[];
DateTime? demoAt;
final booked = <String>[];

Map<String, dynamic> _restaurant() => {
      'id': 'r',
      'owner_id': 'o',
      'name': 'Sim',
      'cuisine': 'x',
      'description': '',
      'price_range': r'$',
      'occupancy_status': 'partial',
      'specialties': [],
      'menu_images': [],
      'reviews': [],
      'tables': [
        for (final e in status.entries)
          {
            'id': e.key,
            'label': e.key.toUpperCase(),
            'seats': 4,
            'status': e.value,
            if (demoAt != null) ...{
              'demo_at': demoAt!.toUtc().toIso8601String(),
              'before_demo': 'available',
            },
          },
      ],
    };

Future<http.Response> _server(http.Request q) async {
  http.Response json(Object? o) => http.Response(jsonEncode(o), 200,
      headers: {'content-type': 'application/json'}, request: q);
  if (q.method == 'POST') posts.add(q.url.path);
  if (q.url.path.endsWith('/restaurants')) {
    final single = q.url.queryParameters.containsKey('id') &&
        (q.headers['Accept'] ?? '').contains('object');
    return json(single ? _restaurant() : [_restaurant()]);
  }
  if (q.url.path.endsWith('/public_bookings')) {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    return json([
      for (final t in booked)
        {
          'id': 1,
          'restaurant_id': 'r',
          'table_id': t,
          'table_label': t,
          'guest_name': 'G',
          'guest_count': 2,
          'booking_date': today,
          'booking_time': '16:00',
          'status': 'confirmed',
        },
    ]);
  }
  return json([]);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://sim.test',
      anonKey: 'sim',
      httpClient: MockClient(_server),
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
    );
  });

  testWidgets('open booking sheet follows changes made by the owner',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 2340);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    late RestaurantController controller;
    await tester.runAsync(() async {
      controller = RestaurantController();
      await Future<void>.delayed(const Duration(milliseconds: 2500));
    });
    expect(controller.getByIdOrNull('r'), isNotNull);

    Future<void> ownerSets(Map<String, String> change) async {
      status.addAll(change);
      await tester.runAsync(() => controller.refreshRestaurant('r'));
      await tester.pumpAndSettle();
    }

    Color colourOf(String label) => (tester
            .widget<Container>(find
                .ancestor(of: find.text(label), matching: find.byType(Container))
                .first)
            .decoration! as BoxDecoration)
        .color!;

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: controller,
      child: MaterialApp(
        home: Scaffold(
          body: BookingSheet(
            tables: controller.getById('r').tables,
            restaurantId: 'r',
            userId: 'u',
          ),
        ),
      ),
    ));
    await tester.enterText(find.byType(TextFormField).at(0), 'Test');
    await tester.enterText(find.byType(TextFormField).at(1), '9999999999');
    await tester.enterText(find.byType(TextFormField).at(2), '2');
    await tester.tap(find.text('Select tables'));
    await tester.pumpAndSettle();

    final red = colourOf('T1');
    final green = colourOf('T3');
    expect(red, isNot(green));

    // The owner frees T1 and reserves T2 while the sheet is open.
    await ownerSets({'t1': 'available', 't2': 'reserved'});
    expect(colourOf('T1'), green);
    expect(colourOf('T2'), isNot(anyOf(red, green)));

    // A selection survives updates that do not affect it.
    await tester.tap(find.text('T1'));
    await tester.pumpAndSettle();
    await ownerSets({'t2': 'available'});
    expect(find.text('Confirm booking (1 selected)'), findsOneWidget);

    // It is dropped, with a message, once the owner takes that table.
    await ownerSets({'t1': 'occupied'});
    expect(find.textContaining('T1 just became unavailable'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('selected)'), findsNothing);
    expect(colourOf('T1'), red);

    // Taken between the last update and Confirm: caught before any payment.
    await tester.tap(find.text('T3'));
    await tester.pumpAndSettle();
    status['t3'] = 'occupied';
    await tester.runAsync(() async {
      await tester.tap(find.text('Confirm booking (1 selected)'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('T3 just became unavailable'), findsOneWidget);
    expect(posts.where((p) => p.endsWith('/bookings')), isEmpty);

    // A booked table shows the video's value while the demo plays, and is
    // reserved again when the video stops, even if it stopped abruptly.
    String t2() => controller.getById('r').tables[1].status.name;
    booked.add('t2');
    status['t2'] = 'available';
    await tester.runAsync(() => controller.refreshRestaurant('r'));
    expect(t2(), 'reserved');
    demoAt = DateTime.now();
    await tester.runAsync(() => controller.refreshRestaurant('r'));
    expect(t2(), 'available');
    demoAt = DateTime.now().subtract(const Duration(minutes: 1));
    await tester.runAsync(() => controller.refreshRestaurant('r'));
    expect(t2(), 'reserved');
    // Every other table is back to how it was before the video as well.
    expect(status['t1'], 'occupied');
    expect(controller.getById('r').tables[0].status.name, 'available');

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
