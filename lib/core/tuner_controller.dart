import 'dart:async';
import 'dart:math' as math;

import 'package:audio_streamer/audio_streamer.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

enum TunerInstrument { guitar, bass4, bass5 }

class TunerStringTarget {
  const TunerStringTarget(this.label, this.frequency);

  final String label;
  final double frequency;
}

class TunerController extends ChangeNotifier {
  static const Map<TunerInstrument, List<TunerStringTarget>> targets = {
    TunerInstrument.guitar: [
      TunerStringTarget('E2', 82.4069),
      TunerStringTarget('A2', 110.0000),
      TunerStringTarget('D3', 146.8324),
      TunerStringTarget('G3', 195.9977),
      TunerStringTarget('B3', 246.9417),
      TunerStringTarget('E4', 329.6276),
    ],
    TunerInstrument.bass4: [
      TunerStringTarget('E1', 41.2034),
      TunerStringTarget('A1', 55.0000),
      TunerStringTarget('D2', 73.4162),
      TunerStringTarget('G2', 97.9989),
    ],
    TunerInstrument.bass5: [
      TunerStringTarget('B0', 30.8677),
      TunerStringTarget('E1', 41.2034),
      TunerStringTarget('A1', 55.0000),
      TunerStringTarget('D2', 73.4162),
      TunerStringTarget('G2', 97.9989),
    ],
  };

  final AudioStreamer _streamer = AudioStreamer();

  StreamSubscription<List<double>>? _subscription;

  final List<double> _sampleBuffer = <double>[];
  final List<double> _recentFrequencies = <double>[];

  TunerInstrument _instrument = TunerInstrument.guitar;

  bool _running = false;
  bool _autoString = true;

  int _manualStringIndex = 0;
  int _sampleRate = 44100;

  double? _frequency;
  double? _cents;

  String _detectedString = '--';
  String? _error;
  String _status = 'Tap Start, then pluck one open string.';

  DateTime _lastAnalysis = DateTime.fromMillisecondsSinceEpoch(0);

  TunerInstrument get instrument => _instrument;
  bool get running => _running;
  bool get autoString => _autoString;
  int get manualStringIndex => _manualStringIndex;
  double? get frequency => _frequency;
  double? get cents => _cents;
  String get detectedString => _detectedString;
  String? get error => _error;
  String get status => _status;
  List<TunerStringTarget> get currentTargets => targets[_instrument]!;

  void setInstrument(TunerInstrument value) {
    if (_instrument == value) return;

    _instrument = value;
    _manualStringIndex = 0;
    _clearReading();

    notifyListeners();
  }

  void setAutoString(bool value) {
    if (_autoString == value) return;

    _autoString = value;
    _clearReading();

    notifyListeners();
  }

  void setManualStringIndex(int index) {
    _manualStringIndex = index.clamp(0, currentTargets.length - 1).toInt();
    _clearReading();

    notifyListeners();
  }

  Future<void> start() async {
    if (_running) return;

    _error = null;
    _status = 'Checking microphone permission...';
    notifyListeners();

    final permission = await Permission.microphone.request();

    if (!permission.isGranted) {
      _running = false;
      _error =
          'Microphone permission is required. Please allow microphone access in Android app settings.';
      _status = 'Microphone permission denied.';
      notifyListeners();
      return;
    }

    try {
      await _subscription?.cancel();
      _subscription = null;

      _sampleBuffer.clear();
      _recentFrequencies.clear();

      _frequency = null;
      _cents = null;
      _detectedString = '--';

      _streamer.sampleRate = 44100;

      try {
        _sampleRate = await _streamer.actualSampleRate;
      } catch (_) {
        _sampleRate = 44100;
      }

      _subscription = _streamer.audioStream.listen(
        _onAudio,
        onError: (Object error) {
          _error = 'Tuner input error: $error';
          _status = 'Microphone stream stopped.';
          _running = false;
          notifyListeners();
        },
        cancelOnError: true,
      );

      _running = true;
      _status = 'Listening... pluck one string near the phone microphone.';
      notifyListeners();
    } catch (error) {
      _running = false;
      _error = 'Unable to start tuner: $error';
      _status = 'Unable to start microphone.';
      notifyListeners();
    }
  }

  Future<void> stop() async {
    await _subscription?.cancel();

    _subscription = null;
    _running = false;

    _sampleBuffer.clear();
    _recentFrequencies.clear();

    _status = 'Tuner stopped.';

    notifyListeners();
  }

  void _onAudio(List<double> buffer) {
    if (!_running) return;

    if (buffer.isEmpty) {
      return;
    }

    _sampleBuffer.addAll(buffer);

    final windowSize = _instrument == TunerInstrument.guitar ? 8192 : 16384;

    if (_sampleBuffer.length < windowSize) {
      return;
    }

    final now = DateTime.now();

    if (now.difference(_lastAnalysis).inMilliseconds < 70) {
      if (_sampleBuffer.length > windowSize * 2) {
        _sampleBuffer.removeRange(
          0,
          _sampleBuffer.length - windowSize,
        );
      }

      return;
    }

    _lastAnalysis = now;

    final window = _sampleBuffer.sublist(
      _sampleBuffer.length - windowSize,
    );

    _sampleBuffer.removeRange(
      0,
      _sampleBuffer.length - windowSize,
    );

    final detectedFrequency = _estimatePitch(
      samples: window,
      sampleRate: _sampleRate,
    );

    if (detectedFrequency == null) {
      _clearReading(
        notify: true,
        status: 'Listening... pluck louder and mute other strings.',
      );
      return;
    }

    final adjustedFrequency = _foldToInstrumentRange(detectedFrequency);

    if (adjustedFrequency == null) {
      _clearReading(
        notify: true,
        status: 'Sound detected, but not in ${_instrumentLabel()} range.',
      );
      return;
    }

    _recentFrequencies.add(adjustedFrequency);

    if (_recentFrequencies.length > 7) {
      _recentFrequencies.removeAt(0);
    }

    final stableFrequency = _median(_recentFrequencies);
    final target = _selectedTargetFor(stableFrequency);
    final cents = _centsBetween(stableFrequency, target.frequency);

    if (cents.abs() > 85) {
      _clearReading(
        notify: true,
        status: 'Nearest string is too far. Try another open string.',
      );
      return;
    }

    _frequency = stableFrequency;
    _cents = cents.clamp(-50.0, 50.0).toDouble();
    _detectedString = target.label;

    if (_cents!.abs() <= 3) {
      _status = '${target.label} is in tune.';
    } else if (_cents! < 0) {
      _status = '${target.label} is flat. Tighten slightly.';
    } else {
      _status = '${target.label} is sharp. Loosen slightly.';
    }

    notifyListeners();
  }

  double? _estimatePitch({
    required List<double> samples,
    required int sampleRate,
  }) {
    if (samples.length < 2048) {
      return null;
    }

    final centered = _centerSamples(samples);
    final rms = _rms(centered);

    if (rms < 0.0035) {
      return null;
    }

    final minFrequency = switch (_instrument) {
      TunerInstrument.guitar => 70.0,
      TunerInstrument.bass4 => 35.0,
      TunerInstrument.bass5 => 28.0,
    };

    const maxFrequency = 390.0;

    final minLag = (sampleRate / maxFrequency).floor().clamp(
          2,
          centered.length - 2,
        );

    final maxLag = (sampleRate / minFrequency).ceil().clamp(
          minLag + 1,
          centered.length ~/ 2,
        );

    var bestLag = -1;
    var bestCorrelation = 0.0;

    final correlations = <int, double>{};

    for (var lag = minLag; lag <= maxLag; lag++) {
      var sum = 0.0;
      var energyA = 0.0;
      var energyB = 0.0;

      final limit = centered.length - lag;

      for (var i = 0; i < limit; i += 2) {
        final a = centered[i];
        final b = centered[i + lag];

        sum += a * b;
        energyA += a * a;
        energyB += b * b;
      }

      final denominator = math.sqrt(energyA * energyB);

      if (denominator <= 0) {
        continue;
      }

      final correlation = sum / denominator;
      correlations[lag] = correlation;

      if (correlation > bestCorrelation) {
        bestCorrelation = correlation;
        bestLag = lag;
      }
    }

    if (bestLag <= 0 || bestCorrelation < 0.38) {
      return null;
    }

    final refinedLag = _refineLag(
      bestLag: bestLag,
      correlations: correlations,
      fallbackCorrelation: bestCorrelation,
    );

    final frequency = sampleRate / refinedLag;

    if (frequency.isNaN || frequency.isInfinite || frequency <= 0) {
      return null;
    }

    return frequency;
  }

  List<double> _centerSamples(List<double> samples) {
    final mean = samples.fold<double>(
          0,
          (sum, value) => sum + value,
        ) /
        samples.length;

    return samples
        .map(
          (value) => value - mean,
        )
        .toList(growable: false);
  }

  double _rms(List<double> samples) {
    final energy = samples.fold<double>(
      0,
      (sum, value) => sum + value * value,
    );

    return math.sqrt(energy / samples.length);
  }

  double _refineLag({
    required int bestLag,
    required Map<int, double> correlations,
    required double fallbackCorrelation,
  }) {
    final left = correlations[bestLag - 1] ?? fallbackCorrelation;
    final center = correlations[bestLag] ?? fallbackCorrelation;
    final right = correlations[bestLag + 1] ?? fallbackCorrelation;

    final denominator = left - 2 * center + right;

    if (denominator.abs() < 1e-9) {
      return bestLag.toDouble();
    }

    final correction = 0.5 * (left - right) / denominator;

    return bestLag + correction.clamp(-1.0, 1.0);
  }

  double? _foldToInstrumentRange(double frequency) {
    final minTarget = currentTargets.first.frequency;
    final maxTarget = currentTargets.last.frequency;

    final candidates = <double>[
      frequency,
      frequency / 2,
      frequency / 4,
      frequency / 8,
      frequency * 2,
      frequency * 4,
      frequency * 8,
    ];

    double? best;
    var bestDistance = double.infinity;

    for (final candidate in candidates) {
      if (candidate < minTarget * 0.75 || candidate > maxTarget * 1.35) {
        continue;
      }

      final target = _selectedTargetFor(candidate);
      final distance = _absoluteCents(candidate, target.frequency);

      if (distance < bestDistance) {
        bestDistance = distance;
        best = candidate;
      }
    }

    if (best == null || bestDistance > 120) {
      return null;
    }

    return best;
  }

  TunerStringTarget _selectedTargetFor(double frequency) {
    if (!_autoString) {
      return currentTargets[_manualStringIndex];
    }

    return currentTargets.reduce((a, b) {
      final aDistance = _absoluteCents(frequency, a.frequency);
      final bDistance = _absoluteCents(frequency, b.frequency);

      return aDistance <= bDistance ? a : b;
    });
  }

  double _absoluteCents(double frequency, double target) {
    return _centsBetween(frequency, target).abs();
  }

  double _centsBetween(double frequency, double target) {
    return 1200 * (math.log(frequency / target) / math.ln2);
  }

  double _median(List<double> values) {
    final sorted = List<double>.from(values)..sort();

    return sorted[sorted.length ~/ 2];
  }

  String _instrumentLabel() {
    switch (_instrument) {
      case TunerInstrument.guitar:
        return 'guitar';
      case TunerInstrument.bass4:
        return '4-string bass';
      case TunerInstrument.bass5:
        return '5-string bass';
    }
  }

  void _clearReading({
    bool notify = false,
    String? status,
  }) {
    _frequency = null;
    _cents = null;
    _detectedString = '--';

    if (status != null) {
      _status = status;
    }

    if (notify) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
