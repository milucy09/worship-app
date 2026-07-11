import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/premium_controller.dart';

class PremiumScreen extends StatelessWidget {
  const PremiumScreen({
    super.key,
    this.lockedFeature,
  });

  final PremiumFeature? lockedFeature;

  @override
  Widget build(BuildContext context) {
    final premium = context.watch<PremiumController>();

    final features = const [
      PremiumFeature.youtubePractice,
      PremiumFeature.videoPractice,
      PremiumFeature.singerKeyFinder,
      PremiumFeature.timeline,
      PremiumFeature.qrShare,
      PremiumFeature.backupRestore,
      PremiumFeature.unlimitedSongs,
      PremiumFeature.unlimitedLineups,
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Premium Unlock'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
              child: Column(
                children: [
                  Icon(
                    premium.premiumUnlocked
                        ? Icons.verified
                        : Icons.workspace_premium,
                    size: 64,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    premium.premiumUnlocked
                        ? 'Premium is unlocked'
                        : 'Unlock Premium Features',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    premium.premiumUnlocked
                        ? 'All premium worship tools are available on this device.'
                        : 'Best for worship teams who use practice video, YouTube video links, QR sharing, backup, and advanced tools.',
                    textAlign: TextAlign.center,
                  ),
                  if (lockedFeature != null && !premium.premiumUnlocked) ...[
                    const SizedBox(height: 14),
                    Chip(
                      avatar: const Icon(Icons.lock, size: 18),
                      label: Text('${lockedFeature!.title} is Premium'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Included Premium Features',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          ...features.map(
            (feature) => Card(
              child: ListTile(
                leading: Icon(
                  premium.premiumUnlocked
                      ? Icons.check_circle
                      : Icons.lock_outline,
                  color: premium.premiumUnlocked
                      ? Colors.green
                      : Theme.of(context).colorScheme.primary,
                ),
                title: Text(feature.title),
                subtitle: Text(feature.description),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (!premium.premiumUnlocked)
            FilledButton.icon(
              onPressed: () async {
                await premium.unlockPremiumForTesting();

                if (!context.mounted) return;

                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Premium unlocked for testing.'),
                  ),
                );

                Navigator.of(context).pop(true);
              },
              icon: const Icon(Icons.workspace_premium),
              label: const Text('Unlock Premium for Testing'),
            )
          else
            FilledButton.icon(
              onPressed: () {
                Navigator.of(context).pop(true);
              },
              icon: const Icon(Icons.check_circle),
              label: const Text('Continue'),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              await premium.restorePurchase();

              if (!context.mounted) return;

              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Purchase restored for testing.'),
                ),
              );
            },
            icon: const Icon(Icons.restore),
            label: const Text('Restore Purchase'),
          ),
          const SizedBox(height: 8),
          if (premium.premiumUnlocked)
            TextButton.icon(
              onPressed: () async {
                await premium.lockPremiumForTesting();

                if (!context.mounted) return;

                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Premium locked for testing.'),
                  ),
                );
              },
              icon: const Icon(Icons.lock_reset),
              label: const Text('Lock Premium for Testing'),
            ),
          const SizedBox(height: 12),
          const Text(
            'Note: This is a local test unlock. Later we will connect this to Google Play Billing for real payments.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
