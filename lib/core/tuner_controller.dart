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
  final List<double> _sampleBuffer = [];
  final List<double> _recentFrequencies = [];

  TunerInstrument _instrument = TunerInstrument.guitar;
  bool _running = false;
  bool _autoString = true;
  int _manualStringIndex = 0;
  double? _frequency;
  double? _cents;
  String _detectedString = '--';
  String? _error;
  int _sampleRate = 22050;
  DateTime _lastAnalysis = DateTime.fromMillisecondsSinceEpoch(0);

  TunerInstrument get instrument => _instrument;
  bool get running => _running;
  bool get autoString => _autoString;
  int get manualStringIndex => _manualStringIndex;
  double? get frequency => _frequency;
  double? get cents => _cents;
  String get detectedString => _detectedString;
  String? get error => _error;
  List<TunerStringTarget> get currentTargets => targets[_instrument]!;

  void setInstrument(TunerInstrument value) {
    _instrument = value;
    _manualStringIndex = 0;
    _clearReading();
    notifyListeners();
  }

  void setAutoString(bool value) {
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
    final status = await Permission.microphone.request();
    if (!status.isGranted) {
      _error = 'Audio input permission is required for guitar/bass tuning.';
      notifyListeners();
      return;
    }

    _streamer.sampleRate = 22050;
    _sampleRate = await _streamer.actualSampleRate;
    _subscription = _streamer.audioStream.listen(
      _onAudio,
      onError: (Object error) {
        _error = 'Tuner input error: $error';
        _running = false;
        notifyListeners();
      },
      cancelOnError: true,
    );
    _running = true;
    notifyListeners();
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    _running = false;
    _sampleBuffer.clear();
    _recentFrequencies.clear();
    notifyListeners();
  }

  void _onAudio(List<double> buffer) {
    _sampleBuffer.addAll(buffer);
    const analysisWindow = 4096;
    if (_sampleBuffer.length < analysisWindow) return;

    final now = DateTime.now();
    if (now.difference(_lastAnalysis).inMilliseconds < 90) {
      if (_sampleBuffer.length > analysisWindow * 2) {
        _sampleBuffer.removeRange(0, _sampleBuffer.length - analysisWindow);
      }
      return;
    }
    _lastAnalysis = now;

    final window = _sampleBuffer.sublist(_sampleBuffer.length - analysisWindow);
    _sampleBuffer.clear();
    final detected = _estimatePitch(window, _sampleRate);
    if (detected == null) {
      _clearReading(notify: true);
      return;
    }

    final adjusted = _foldToInstrumentRange(detected);
    if (adjusted == null) {
      _clearReading(notify: true);
      return;
    }

    _recentFrequencies.add(adjusted);
    if (_recentFrequencies.length > 5) {
      _recentFrequencies.removeAt(0);
    }
    final sorted = [..._recentFrequencies]..sort();
    final stableFrequency = sorted[sorted.length ~/ 2];
    final target = _selectedTargetFor(stableFrequency);
    final cents = 1200 * (math.log(stableFrequency / target.frequency) / math.ln2);

    if (cents.abs() > 70) {
      _clearReading(notify: true);
      return;
    }

    _frequency = stableFrequency;
    _cents = cents.clamp(-50, 50).toDouble();
    _detectedString = target.label;
    notifyListeners();
  }

  TunerStringTarget _selectedTargetFor(double frequency) {
    if (!_autoString) return currentTargets[_manualStringIndex];
    return currentTargets.reduce((a, b) {
      final aDistance = _absoluteCents(frequency, a.frequency);
      final bDistance = _absoluteCents(frequency, b.frequency);
      return aDistance <= bDistance ? a : b;
    });
  }

  double _absoluteCents(double frequency, double target) {
    return (1200 * (math.log(frequency / target) / math.ln2)).abs();
  }

  double? _foldToInstrumentRange(double frequency) {
    final minTarget = currentTargets.first.frequency;
    final maxTarget = currentTargets.last.frequency;
    final candidates = <double>{frequency};
    for (var i = 1; i <= 3; i++) {
      candidates.add((frequency / math.pow(2, i)).toDouble());
      candidates.add((frequency * math.pow(2, i)).toDouble());
    }

    double? best;
    double bestDistance = double.infinity;
    for (final candidate in candidates) {
      if (candidate < minTarget * 0.82 || candidate > maxTarget * 1.2) continue;
      final target = _selectedTargetFor(candidate);
      final distance = _absoluteCents(candidate, target.frequency);
      if (distance < bestDistance) {
        bestDistance = distance;
        best = candidate;
      }
    }
    return bestDistance <= 100 ? best : null;
  }

  double? _estimatePitch(List<double> samples, int sampleRate) {
    final mean = samples.reduce((a, b) => a + b) / samples.length;
    final centered = samples.map((value) => value - mean).toList(growable: false);
    final rms = math.sqrt(
      centered.fold<double>(0, (sum, value) => sum + value * value) /
          centered.length,
    );
    if (rms < 0.008) return null;

    final minFrequency = _instrument == TunerInstrument.guitar ? 65.0 : 24.0;
    const maxFrequency = 420.0;
    final minLag = (sampleRate / maxFrequency).floor();
    final maxLag = math.min(
      (sampleRate / minFrequency).ceil(),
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
      final correlation = denominator == 0 ? 0.0 : sum / denominator;
      correlations[lag] = correlation;
      if (correlation > bestCorrelation) {
        bestCorrelation = correlation;
        bestLag = lag;
      }
    }

    if (bestLag <= 0 || bestCorrelation < 0.55) return null;
    final left = correlations[bestLag - 1] ?? bestCorrelation;
    final center = correlations[bestLag] ?? bestCorrelation;
    final right = correlations[bestLag + 1] ?? bestCorrelation;
    final denominator = left - 2 * center + right;
    final correction = denominator.abs() < 1e-9
        ? 0.0
        : 0.5 * (left - right) / denominator;
    final refinedLag = bestLag + correction.clamp(-1.0, 1.0);
    return sampleRate / refinedLag;
  }

  void _clearReading({bool notify = false}) {
    _frequency = null;
    _cents = null;
    _detectedString = '--';
    if (notify) notifyListeners();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
