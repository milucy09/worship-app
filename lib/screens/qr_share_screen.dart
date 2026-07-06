import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/qr_song_codec.dart';
import '../models/song.dart';

class QrShareScreen extends StatelessWidget {
  const QrShareScreen({super.key, required this.song});

  final WorshipSong song;

  @override
  Widget build(BuildContext context) {
    final data = QrSongCodec.encode(song);
    final tooLarge = data.length > 2200;
    return Scaffold(
      appBar: AppBar(title: const Text('Share Song by QR')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            song.title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(
            'Key ${song.originalKey} • ${song.bpm} BPM',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          if (tooLarge)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'This song is too long for reliable QR transfer. Use Settings → Export backup instead.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
            )
          else
            Center(
              child: Card(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: QrImageView(
                    data: data,
                    version: QrVersions.auto,
                    size: 300,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 20),
          const Text(
            'On the other device, open Songs and tap the QR scanner. Lyrics, chords, key, BPM and tags are transferred. MP3 files are transferred through a full backup, not QR.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
