import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PremiumController extends ChangeNotifier {
  static const String _premiumKey = 'premium_unlocked';

  bool _ready = false;
  bool _premiumUnlocked = false;

  bool get ready => _ready;
  bool get premiumUnlocked => _premiumUnlocked;

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    _premiumUnlocked = prefs.getBool(_premiumKey) ?? false;
    _ready = true;
    notifyListeners();
  }

  Future<void> unlockPremiumForTesting() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_premiumKey, true);
    _premiumUnlocked = true;
    notifyListeners();
  }

  Future<void> lockPremiumForTesting() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_premiumKey, false);
    _premiumUnlocked = false;
    notifyListeners();
  }

  Future<void> restorePurchase() async {
    // Later: connect this to Google Play Billing restore purchase.
    await unlockPremiumForTesting();
  }
}

enum PremiumFeature {
  youtubePractice,
  videoPractice,
  singerKeyFinder,
  timeline,
  qrShare,
  backupRestore,
  unlimitedSongs,
  unlimitedLineups,
}

extension PremiumFeatureInfo on PremiumFeature {
  String get title {
    switch (this) {
      case PremiumFeature.youtubePractice:
        return 'YouTube Video Link';
      case PremiumFeature.videoPractice:
        return 'Video Practice Recording';
      case PremiumFeature.singerKeyFinder:
        return 'Singer Key Finder';
      case PremiumFeature.timeline:
        return 'Timeline / Audio Tools';
      case PremiumFeature.qrShare:
        return 'QR Share';
      case PremiumFeature.backupRestore:
        return 'Backup / Restore';
      case PremiumFeature.unlimitedSongs:
        return 'Unlimited Songs';
      case PremiumFeature.unlimitedLineups:
        return 'Unlimited Lineups';
    }
  }

  String get description {
    switch (this) {
      case PremiumFeature.youtubePractice:
        return 'Save and open YouTube video links inside the song screen.';
      case PremiumFeature.videoPractice:
        return 'Record practice video while reading lyrics and chords.';
      case PremiumFeature.singerKeyFinder:
        return 'Find the safest worship key for the singer range.';
      case PremiumFeature.timeline:
        return 'Use practice audio timeline and future chord detection tools.';
      case PremiumFeature.qrShare:
        return 'Share songs and lineups using QR code.';
      case PremiumFeature.backupRestore:
        return 'Export and restore songs, lineups, and settings.';
      case PremiumFeature.unlimitedSongs:
        return 'Remove the free song limit.';
      case PremiumFeature.unlimitedLineups:
        return 'Remove the free lineup limit.';
    }
  }
}
