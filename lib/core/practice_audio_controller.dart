import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'chord_transposer.dart';

class MetronomeController extends ChangeNotifier {
  final AudioPlayer _accentPlayer = AudioPlayer();
  final AudioPlayer _clickPlayer = AudioPlayer();
  Timer? _timer;
  int _bpm = 72;
  int _beatsPerBar = 4;
  int _beat = 0;
  bool _running = false;

  int get bpm => _bpm;
  int get beatsPerBar => _beatsPerBar;
  int get beat => _beat;
  bool get running => _running;

  void setBpm(int value) {
    _bpm = value.clamp(30, 240).toInt();
    if (_running) {
      stop();
      start();
    }
    notifyListeners();
  }

  void setBeatsPerBar(int value) {
    _beatsPerBar = value.clamp(2, 12).toInt();
    _beat = 0;
    notifyListeners();
  }

  void start() {
    if (_running) return;
    _running = true;
    _beat = 0;
    _tick();
    final interval = Duration(milliseconds: (60000 / _bpm).round());
    _timer = Timer.periodic(interval, (_) => _tick());
    notifyListeners();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
    _beat = 0;
    notifyListeners();
  }

  Future<void> _tick() async {
    final accent = _beat == 0;
    final player = accent ? _accentPlayer : _clickPlayer;
    await player.stop();
    await player.play(
      AssetSource(accent ? 'audio/click_high.wav' : 'audio/click_low.wav'),
      mode: PlayerMode.lowLatency,
    );
    _beat = (_beat + 1) % _beatsPerBar;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _accentPlayer.dispose();
    _clickPlayer.dispose();
    super.dispose();
  }
}

enum AccompanimentInstrument { keyboard, guitar }

class AccompanimentController extends ChangeNotifier {
  final AudioPlayer _kickPlayer = AudioPlayer();
  final AudioPlayer _snarePlayer = AudioPlayer();
  final AudioPlayer _hatPlayer = AudioPlayer();
  final AudioPlayer _chordPlayer = AudioPlayer();
  Timer? _timer;

  int _bpm = 72;
  bool _running = false;
  bool _drumsEnabled = true;
  AccompanimentInstrument _instrument = AccompanimentInstrument.keyboard;
  List<String> _progression = const ['C', 'G', 'Am', 'F'];
  int _beat = 0;
  int _bar = 0;

  int get bpm => _bpm;
  bool get running => _running;
  bool get drumsEnabled => _drumsEnabled;
  AccompanimentInstrument get instrument => _instrument;
  List<String> get progression => List.unmodifiable(_progression);
  int get currentBar => _bar;
  int get currentBeat => _beat;

  void setBpm(int value) {
    _bpm = value.clamp(40, 180).toInt();
    if (_running) {
      stop();
      start();
    }
    notifyListeners();
  }

  void setDrumsEnabled(bool value) {
    _drumsEnabled = value;
    notifyListeners();
  }

  void setInstrument(AccompanimentInstrument value) {
    _instrument = value;
    notifyListeners();
  }

  void setProgressionFromText(String value) {
    final parsed = value
        .split(RegExp(r'[\s,|]+'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    _progression = parsed.isEmpty ? const ['C'] : parsed;
    _bar = 0;
    notifyListeners();
  }

  void start() {
    if (_running) return;
    _running = true;
    _beat = 0;
    _bar = 0;
    _tick();
    final interval = Duration(milliseconds: (60000 / _bpm).round());
    _timer = Timer.periodic(interval, (_) => _tick());
    notifyListeners();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
    _beat = 0;
    _bar = 0;
    notifyListeners();
  }

  Future<void> _tick() async {
    if (_drumsEnabled) {
      await _hatPlayer.stop();
      await _hatPlayer.play(
        AssetSource('audio/hihat.wav'),
        mode: PlayerMode.lowLatency,
      );
      if (_beat == 0 || _beat == 2) {
        await _kickPlayer.stop();
        await _kickPlayer.play(
          AssetSource('audio/kick.wav'),
          mode: PlayerMode.lowLatency,
        );
      } else {
        await _snarePlayer.stop();
        await _snarePlayer.play(
          AssetSource('audio/snare.wav'),
          mode: PlayerMode.lowLatency,
        );
      }
    }

    if (_beat == 0 && _progression.isNotEmpty) {
      final chord = _progression[_bar % _progression.length];
      final normalized = ChordTransposer.normalizeForSample(chord);
      final folder = _instrument == AccompanimentInstrument.keyboard
          ? 'keyboard'
          : 'guitar';
      await _chordPlayer.stop();
      await _chordPlayer.play(
        AssetSource('audio/$folder/$normalized.wav'),
      );
    }

    _beat++;
    if (_beat >= 4) {
      _beat = 0;
      _bar = (_bar + 1) % _progression.length;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _kickPlayer.dispose();
    _snarePlayer.dispose();
    _hatPlayer.dispose();
    _chordPlayer.dispose();
    super.dispose();
  }
}
