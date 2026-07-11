import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

class DeviceCompatibilityProfile {
  const DeviceCompatibilityProfile({
    required this.shortestSide,
    required this.logicalSize,
    required this.isAndroid,
    required this.isCompactPhone,
    required this.lowResourceModeRecommended,
  });

  final double shortestSide;
  final Size logicalSize;
  final bool isAndroid;
  final bool isCompactPhone;
  final bool lowResourceModeRecommended;

  int get songListInitialLimit => lowResourceModeRecommended ? 80 : 300;

  int get songListStep => lowResourceModeRecommended ? 80 : 250;

  int get startupVisibleSongCap => lowResourceModeRecommended ? 1500 : 5000;

  int get gs3ScanBatchSize => lowResourceModeRecommended ? 25 : 80;

  int get gs3RetainedPreviewLimit => lowResourceModeRecommended ? 600 : 1800;

  String get label {
    if (lowResourceModeRecommended) {
      return 'Lite Mode';
    }
    if (isCompactPhone) {
      return 'Compact Phone';
    }
    return 'Standard';
  }
}

class DeviceCompatibilityService {
  const DeviceCompatibilityService._();

  static DeviceCompatibilityProfile detectStartupProfile() {
    final view = ui.PlatformDispatcher.instance.views.isNotEmpty
        ? ui.PlatformDispatcher.instance.views.first
        : null;

    final devicePixelRatio = view?.devicePixelRatio ?? 1.0;
    final physicalSize = view?.physicalSize ?? Size.zero;
    final logicalSize = physicalSize == Size.zero
        ? Size.zero
        : Size(
            physicalSize.width / devicePixelRatio,
            physicalSize.height / devicePixelRatio,
          );

    final shortestSide = logicalSize == Size.zero
        ? 0.0
        : (logicalSize.width < logicalSize.height
            ? logicalSize.width
            : logicalSize.height);

    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final isCompactPhone = shortestSide > 0 && shortestSide <= 390;
    final isVerySmallPhone = shortestSide > 0 && shortestSide <= 360;

    // Without adding a native RAM plugin, the safest Android heuristic is based
    // on compact low-resolution phones. TECNO / OPPO / Infinix 3GB devices are
    // usually in this class and need smaller batches and less startup work.
    final lowResourceModeRecommended =
        isAndroid && (isCompactPhone || isVerySmallPhone);

    return DeviceCompatibilityProfile(
      shortestSide: shortestSide,
      logicalSize: logicalSize,
      isAndroid: isAndroid,
      isCompactPhone: isCompactPhone,
      lowResourceModeRecommended: lowResourceModeRecommended,
    );
  }
}
