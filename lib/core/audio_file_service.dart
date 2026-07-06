import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AudioFileService {
  static const XTypeGroup _audioTypeGroup = XTypeGroup(
    label: 'Audio files',
    extensions: <String>[
      'mp3',
      'm4a',
      'aac',
      'wav',
    ],
  );

  Future<String?> pickAndStoreMp3(String songUid) async {
    final XFile? selectedFile = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[
        _audioTypeGroup,
      ],
    );

    if (selectedFile == null) {
      return null;
    }

    final String sourcePath = selectedFile.path;

    if (sourcePath.isEmpty) {
      throw StateError(
        'The selected audio file did not expose a local path.',
      );
    }

    final Directory appDirectory =
        await getApplicationDocumentsDirectory();

    final Directory audioDirectory = Directory(
      p.join(appDirectory.path, 'audio'),
    );

    await audioDirectory.create(recursive: true);

    final String extension = p.extension(sourcePath).toLowerCase();

    final String destinationPath = p.join(
      audioDirectory.path,
      '${songUid}_${DateTime.now().millisecondsSinceEpoch}$extension',
    );

    await File(sourcePath).copy(destinationPath);

    return destinationPath;
  }

  Future<void> deleteStoredAudio(String? path) async {
    if (path == null || path.isEmpty) {
      return;
    }

    final File file = File(path);

    if (await file.exists()) {
      await file.delete();
    }
  }
}