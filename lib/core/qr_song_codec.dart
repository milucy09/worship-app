import 'dart:convert';
import 'dart:io';

import '../models/song.dart';

class QrSongCodec {
  static const prefix = 'WTC1:';

  static String encode(WorshipSong song) {
    final json = jsonEncode(song.toJson(includeLocalAudioPath: false));
    final compressed = ZLibEncoder(level: 9).convert(utf8.encode(json));
    return '$prefix${base64UrlEncode(compressed)}';
  }

  static WorshipSong decode(String payload) {
    if (!payload.startsWith(prefix)) {
      throw const FormatException('This QR code is not a Worship Team song.');
    }
    final compressed = base64Url.decode(payload.substring(prefix.length));
    final json = utf8.decode(zlib.decode(compressed));
    return WorshipSong.fromJson(jsonDecode(json) as Map<String, dynamic>);
  }
}
