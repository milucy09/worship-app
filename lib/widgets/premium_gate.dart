import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/premium_controller.dart';
import '../screens/premium_screen.dart';

class PremiumGate {
  const PremiumGate._();

  static bool isUnlocked(BuildContext context) {
    return context.read<PremiumController>().premiumUnlocked;
  }

  static Future<bool> requirePremium(
    BuildContext context, {
    required PremiumFeature feature,
  }) async {
    final premium = context.read<PremiumController>();

    if (premium.premiumUnlocked) {
      return true;
    }

    final unlocked = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PremiumScreen(
          lockedFeature: feature,
        ),
      ),
    );

    if (!context.mounted) {
      return false;
    }

    return unlocked == true ||
        context.read<PremiumController>().premiumUnlocked;
  }
}

class PremiumBadge extends StatelessWidget {
  const PremiumBadge({
    super.key,
    this.compact = false,
  });

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Chip(
      visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
      avatar: const Icon(Icons.workspace_premium, size: 18),
      label: const Text('Premium'),
    );
  }
}

class PremiumLockedCard extends StatelessWidget {
  const PremiumLockedCard({
    super.key,
    required this.feature,
    this.message,
  });

  final PremiumFeature feature;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
        child: Column(
          children: [
            Icon(
              Icons.lock_outline,
              size: 54,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 10),
            Text(
              feature.title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              message ?? feature.description,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            const PremiumBadge(compact: true),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                PremiumGate.requirePremium(
                  context,
                  feature: feature,
                );
              },
              icon: const Icon(Icons.workspace_premium),
              label: const Text('Unlock Premium'),
            ),
          ],
        ),
      ),
    );
  }
}