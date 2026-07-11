import '../models/song.dart';

class YoutubeVideoLinkHelper {
  const YoutubeVideoLinkHelper._();

  static final RegExp _youtubeUrlPattern = RegExp(
    r'(https?:\/\/(?:(?:www\.)?youtube\.com\/watch\?v=|(?:www\.)?youtube\.com\/shorts\/|(?:www\.)?youtu\.be\/|m\.youtube\.com\/watch\?v=)[^\s<>\]\)]+)',
    caseSensitive: false,
  );

  static final RegExp _metadataLinePattern = RegExp(
    r'^\s*(?:@youtube|@youtube_video|@youtubeVideo|YouTube\s*(?:Video\s*)?(?:Link|URL)|YouTube\s*Practice\s*(?:Link|URL)|\[\s*YouTube\s*\])\s*:?\s*(\S+)\s*$',
    caseSensitive: false,
    multiLine: true,
  );

  static String? extract(String content) {
    final metadataMatch = _metadataLinePattern.firstMatch(content);
    final metadataUrl = metadataMatch?.group(1)?.trim();
    if (_looksLikeYoutubeUrl(metadataUrl)) return metadataUrl;

    final urlMatch = _youtubeUrlPattern.firstMatch(content);
    final detectedUrl = urlMatch?.group(1)?.trim();
    if (_looksLikeYoutubeUrl(detectedUrl)) return detectedUrl;

    return null;
  }

  static String removeMetadataLines(String content) {
    return content
        .replaceAll(_metadataLinePattern, '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trimLeft();
  }

  static String upsert({
    required String content,
    required String youtubeUrl,
  }) {
    final cleanedUrl = youtubeUrl.trim();
    final cleanContent = removeMetadataLines(content).trim();
    if (cleanContent.isEmpty) {
      return '@youtube: $cleanedUrl';
    }
    return '@youtube: $cleanedUrl\n\n$cleanContent';
  }

  static String? extractFromSong(WorshipSong song) {
    final fromContent = extract(song.content);
    if (fromContent != null && fromContent.trim().isNotEmpty) {
      return fromContent;
    }

    for (final tag in song.tags) {
      final cleanTag = tag.trim();
      final lower = cleanTag.toLowerCase();
      if (lower.startsWith('youtube:') ||
          lower.startsWith('youtube_video:') ||
          lower.startsWith('youtube video:')) {
        final url = cleanTag.substring(cleanTag.indexOf(':') + 1).trim();
        if (_looksLikeYoutubeUrl(url)) return url;
      }
    }

    return null;
  }

  static List<String> upsertSongTags({
    required List<String> tags,
    required String youtubeUrl,
  }) {
    final cleanedUrl = youtubeUrl.trim();
    final next = <String>[];

    for (final tag in tags) {
      final lower = tag.trim().toLowerCase();
      if (lower.startsWith('youtube:') ||
          lower.startsWith('youtube_video:') ||
          lower.startsWith('youtube video:')) {
        continue;
      }
      next.add(tag);
    }

    next.add('youtube:$cleanedUrl');
    return next;
  }

  static bool isValidYoutubeUrl(String value) {
    return _looksLikeYoutubeUrl(value.trim()) &&
        _youtubeUrlPattern.hasMatch(value.trim());
  }

  static bool _looksLikeYoutubeUrl(String? value) {
    if (value == null) return false;
    final lower = value.trim().toLowerCase();
    return lower.contains('youtube.com/') || lower.contains('youtu.be/');
  }
}
