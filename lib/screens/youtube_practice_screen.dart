import 'package:flutter/material.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../widgets/chord_sheet_view.dart';

enum YoutubePracticeViewMode {
  lyricsAndChords,
  chordsOnly,
}

class YoutubePracticeScreen extends StatefulWidget {
  const YoutubePracticeScreen({
    super.key,
    required this.songTitle,
    required this.artist,
    required this.keyName,
    required this.youtubeUrl,
    required this.displayedContent,
    required this.chordsOnlyContent,
    required this.fontSize,
    required this.chordColor,
  });

  final String songTitle;
  final String artist;
  final String keyName;
  final String youtubeUrl;
  final String displayedContent;
  final String chordsOnlyContent;
  final double fontSize;
  final Color chordColor;

  @override
  State<YoutubePracticeScreen> createState() => _YoutubePracticeScreenState();
}

class _YoutubePracticeScreenState extends State<YoutubePracticeScreen> {
  late final YoutubePlayerController _controller;

  YoutubePracticeViewMode _viewMode = YoutubePracticeViewMode.lyricsAndChords;
  String? _error;

  @override
  void initState() {
    super.initState();

    final videoId = YoutubePlayerController.convertUrlToId(
      widget.youtubeUrl.trim(),
    );

    if (videoId == null || videoId.isEmpty) {
      _error =
          'Invalid YouTube video link. Please use a valid YouTube video URL.';

      _controller = YoutubePlayerController.fromVideoId(
        videoId: 'dQw4w9WgXcQ',
        autoPlay: false,
        params: const YoutubePlayerParams(
          showControls: true,
          showFullscreenButton: false,
          enableCaption: true,
          playsInline: true,
        ),
      );
      return;
    }

    _controller = YoutubePlayerController.fromVideoId(
      videoId: videoId,
      autoPlay: false,
      params: const YoutubePlayerParams(
        showControls: true,
        showFullscreenButton: true,
        enableCaption: true,
        playsInline: true,
      ),
    );
  }

  @override
  void dispose() {
    _controller.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('YouTube Video'),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }

    return YoutubePlayerScaffold(
      controller: _controller,
      builder: (context, player) {
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.songTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  widget.artist.isEmpty
                      ? 'YouTube video • Key ${widget.keyName}'
                      : '${widget.artist} • Key ${widget.keyName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
          body: Column(
            children: [
              Material(
                elevation: 2,
                color: Colors.black,
                child: player,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<YoutubePracticeViewMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<YoutubePracticeViewMode>(
                        value: YoutubePracticeViewMode.lyricsAndChords,
                        icon: Icon(Icons.library_music),
                        label: Text('Lyrics + Chords'),
                      ),
                      ButtonSegment<YoutubePracticeViewMode>(
                        value: YoutubePracticeViewMode.chordsOnly,
                        icon: Icon(Icons.grid_view),
                        label: Text('Chords Only'),
                      ),
                    ],
                    selected: <YoutubePracticeViewMode>{_viewMode},
                    onSelectionChanged: (selection) {
                      if (selection.isEmpty) return;

                      setState(() {
                        _viewMode = selection.first;
                      });
                    },
                  ),
                ),
              ),
              Expanded(
                child: _buildChordContent(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildChordContent() {
    final selectedContent = _viewMode == YoutubePracticeViewMode.chordsOnly
        ? widget.chordsOnlyContent
        : widget.displayedContent;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
          child: selectedContent.trim().isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(
                    child: Text('No lyrics or chords found.'),
                  ),
                )
              : ChordSheetView(
                  content: selectedContent,
                  fontSize: widget.fontSize,
                  chordColor: widget.chordColor,
                ),
        ),
      ),
    );
  }
}
