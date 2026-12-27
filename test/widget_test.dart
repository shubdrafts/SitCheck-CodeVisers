import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:sitcheck/src/core/session/session_controller.dart';
import 'package:sitcheck/src/screens/common/role_selection_screen.dart';

// This used to pump SitCheckApp, which starts at SplashScreen and reads
// SessionController / RestaurantController from a MultiProvider that only
// exists in main.dart - so it failed with ProviderNotFoundException, and
// RestaurantController would have hit an uninitialised Supabase anyway.
// RoleSelectionScreen is the screen the test actually cared about, and it
// renders with just a SessionController above it.
void main() {
  testWidgets('Role selection renders both roles', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => SessionController(),
        child: const MaterialApp(home: RoleSelectionScreen()),
      ),
    );

    expect(find.text('SitCheck'), findsOneWidget);
    expect(find.text('Diner'), findsOneWidget);
    expect(find.text('Restaurant Owner'), findsOneWidget);
  });
}
