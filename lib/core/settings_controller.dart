import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_compatibility_service.dart';

class SettingsController extends ChangeNotifier {
  SettingsController({
    bool autoLoad = true,
  }) {
    if (autoLoad) {
      unawaited(loadSettings());
    }
  }

  static const String _themeModeKey = 'themeMode';
  static const String _fontSizeKey = 'fontSize';
  static const String _chordColorKey = 'chordColor';
  static const String _preferFlatsKey = 'preferFlats';
  static const String _lowResourceModeKey = 'lowResourceMode';

  static const double minimumFontSize = 8.0;
  static const double maximumFontSize = 34.0;
  static const double defaultFontSize = 18.0;

  static const Color defaultChordColor = Color(
    0xFF8B5CF6,
  );

  ThemeMode _themeMode = ThemeMode.system;
  double _fontSize = defaultFontSize;
  Color _chordColor = defaultChordColor;
  bool _preferFlats = false;
  bool _lowResourceMode = DeviceCompatibilityService.detectStartupProfile()
      .lowResourceModeRecommended;
  bool _isLoaded = false;

  Future<void>? _loadFuture;

  ThemeMode get themeMode => _themeMode;

  double get fontSize => _fontSize;

  Color get chordColor => _chordColor;

  bool get preferFlats => _preferFlats;

  bool get lowResourceMode => _lowResourceMode;

  bool get isLoaded => _isLoaded;

  Future<void> loadSettings({bool? recommendedLowResourceMode}) {
    return _loadFuture ??= _loadSettingsInternal(
      recommendedLowResourceMode: recommendedLowResourceMode,
    );
  }

  Future<void> initialize({bool? recommendedLowResourceMode}) {
    return loadSettings(recommendedLowResourceMode: recommendedLowResourceMode);
  }

  // Compatibility alias in case main.dart uses settings.load().
  Future<void> load() {
    return loadSettings();
  }

  Future<void> _loadSettingsInternal({bool? recommendedLowResourceMode}) async {
    try {
      final SharedPreferences preferences =
          await SharedPreferences.getInstance();

      _themeMode = _themeModeFromString(
        preferences.getString(_themeModeKey),
      );

      _fontSize = (preferences.getDouble(_fontSizeKey) ?? defaultFontSize)
          .clamp(
            minimumFontSize,
            maximumFontSize,
          )
          .toDouble();

      final int? savedColor = preferences.getInt(
        _chordColorKey,
      );

      _chordColor = savedColor == null ? defaultChordColor : Color(savedColor);

      _preferFlats = preferences.getBool(_preferFlatsKey) ?? false;

      _lowResourceMode = preferences.getBool(_lowResourceModeKey) ??
          recommendedLowResourceMode ??
          DeviceCompatibilityService.detectStartupProfile()
              .lowResourceModeRecommended;
    } catch (error) {
      debugPrint(
        'Unable to load app settings: $error',
      );

      _themeMode = ThemeMode.system;
      _fontSize = defaultFontSize;
      _chordColor = defaultChordColor;
      _preferFlats = false;
      _lowResourceMode = recommendedLowResourceMode ??
          DeviceCompatibilityService.detectStartupProfile()
              .lowResourceModeRecommended;
    } finally {
      _isLoaded = true;
      notifyListeners();
    }
  }

  void setThemeMode(ThemeMode value) {
    if (_themeMode == value) {
      return;
    }

    _themeMode = value;
    notifyListeners();

    unawaited(_saveThemeMode(value));
  }

  void setFontSize(double value) {
    final double safeValue = value
        .clamp(
          minimumFontSize,
          maximumFontSize,
        )
        .toDouble();

    if (_fontSize == safeValue) {
      return;
    }

    _fontSize = safeValue;
    notifyListeners();

    unawaited(_saveFontSize(safeValue));
  }

  void increaseFontSize() {
    setFontSize(_fontSize + 1);
  }

  void decreaseFontSize() {
    setFontSize(_fontSize - 1);
  }

  void setChordColor(Color value) {
    if (_chordColor.toARGB32() == value.toARGB32()) {
      return;
    }

    _chordColor = value;
    notifyListeners();

    unawaited(_saveChordColor(value));
  }

  void setPreferFlats(bool value) {
    if (_preferFlats == value) {
      return;
    }

    _preferFlats = value;
    notifyListeners();

    unawaited(_savePreferFlats(value));
  }

  void setLowResourceMode(bool value) {
    if (_lowResourceMode == value) {
      return;
    }

    _lowResourceMode = value;
    notifyListeners();

    unawaited(_saveLowResourceMode(value));
  }

  Future<void> resetSettings() async {
    _themeMode = ThemeMode.system;
    _fontSize = defaultFontSize;
    _chordColor = defaultChordColor;
    _preferFlats = false;
    _lowResourceMode = DeviceCompatibilityService.detectStartupProfile()
        .lowResourceModeRecommended;

    notifyListeners();

    final SharedPreferences preferences = await SharedPreferences.getInstance();

    await Future.wait<void>([
      preferences.remove(_themeModeKey),
      preferences.remove(_fontSizeKey),
      preferences.remove(_chordColorKey),
      preferences.remove(_preferFlatsKey),
      preferences.remove(_lowResourceModeKey),
    ]);
  }

  Future<void> _saveThemeMode(
    ThemeMode value,
  ) async {
    try {
      final SharedPreferences preferences =
          await SharedPreferences.getInstance();

      await preferences.setString(
        _themeModeKey,
        value.name,
      );
    } catch (error) {
      debugPrint(
        'Unable to save theme setting: $error',
      );
    }
  }

  Future<void> _saveFontSize(
    double value,
  ) async {
    try {
      final SharedPreferences preferences =
          await SharedPreferences.getInstance();

      await preferences.setDouble(
        _fontSizeKey,
        value,
      );
    } catch (error) {
      debugPrint(
        'Unable to save font size: $error',
      );
    }
  }

  Future<void> _saveChordColor(
    Color value,
  ) async {
    try {
      final SharedPreferences preferences =
          await SharedPreferences.getInstance();

      await preferences.setInt(
        _chordColorKey,
        value.toARGB32(),
      );
    } catch (error) {
      debugPrint(
        'Unable to save chord color: $error',
      );
    }
  }

  Future<void> _savePreferFlats(
    bool value,
  ) async {
    try {
      final SharedPreferences preferences =
          await SharedPreferences.getInstance();

      await preferences.setBool(
        _preferFlatsKey,
        value,
      );
    } catch (error) {
      debugPrint(
        'Unable to save chord notation: $error',
      );
    }
  }

  Future<void> _saveLowResourceMode(
    bool value,
  ) async {
    try {
      final SharedPreferences preferences =
          await SharedPreferences.getInstance();

      await preferences.setBool(
        _lowResourceModeKey,
        value,
      );
    } catch (error) {
      debugPrint(
        'Unable to save Lite Mode setting: $error',
      );
    }
  }

  ThemeMode _themeModeFromString(
    String? value,
  ) {
    switch (value) {
      case 'light':
        return ThemeMode.light;

      case 'dark':
        return ThemeMode.dark;

      case 'system':
      default:
        return ThemeMode.system;
    }
  }
}
