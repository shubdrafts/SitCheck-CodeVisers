import 'package:flutter/material.dart';

/// Shown by an owner screen when no restaurant can be resolved for the
/// signed-in owner.
///
/// OwnerShell normally routes to RestaurantSetupScreen before any of these
/// screens build, so this is a safety net rather than a routine state - it
/// exists because the owner screens used to fall back to a hardcoded
/// 'owner-1' id, which quietly loaded a different owner's restaurant.
class NoRestaurantPlaceholder extends StatelessWidget {
  const NoRestaurantPlaceholder({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.storefront_outlined, size: 56, color: Colors.black26),
              const SizedBox(height: 16),
              Text(
                message ?? 'No restaurant linked to this account yet.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
