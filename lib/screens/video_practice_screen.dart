import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../widgets/chord_sheet_view.dart';

enum VideoPracticeViewMode {
  lyricsAndChords,
  chordsOnly,
}

class VideoPracticeScreen extends StatefulWidget {
  const VideoPracticeScreen({
    super.key,
    required this.songTitle,
    required this.artist,
    required this.keyName,
    required this.displayedContent,
    required this.chordsOnlyContent,
    required this.fontSize,
    required this.chordColor,
  });

  final String songTitle;
  final String artist;
  final String keyName;
  final String displayedContent;
  final String chordsOnlyContent;
  final double fontSize;
  final Color chordColor;

  @override
  State<VideoPracticeScreen> createState() => _VideoPracticeScreenState();
}

class _VideoPracticeScreenState extends State<VideoPracticeScreen> {
  CameraController? _controller;
  CameraLensDirection _currentDirection = CameraLensDirection.front;

  bool _initializing = true;
  bool _recording = false;
  bool _previewLarge = false;

  String? _cameraError;
  String? _lastSavedPath;

  VideoPracticeViewMode _viewMode = VideoPracticeViewMode.lyricsAndChords;

  @override
  void initState() {
    super.initState();
    _initializeCamera();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _initializeCamera({
    CameraLensDirection preferredDirection = CameraLensDirection.front,
  }) async {
    setState(() {
      _initializing = true;
      _cameraError = null;
    });

    try {
      final cameraPermission = await Permission.camera.request();
      final microphonePermission = await Permission.microphone.request();

      if (!cameraPermission.isGranted || !microphonePermission.isGranted) {
        throw StateError(
          'Camera and microphone permissions are required for practice video recording.',
        );
      }

      final cameras = await availableCameras();

      if (cameras.isEmpty) {
        throw StateError('No camera found on this device.');
      }

      final selectedCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == preferredDirection,
        orElse: () {
          return cameras.first;
        },
      );

      final oldController = _controller;
      _controller = null;

      await oldController?.dispose();

      final newController = CameraController(
        selectedCamera,
        ResolutionPreset.medium,
        enableAudio: true,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );

      await newController.initialize();

      if (!mounted) {
        await newController.dispose();
        return;
      }

      setState(() {
        _controller = newController;
        _currentDirection = selectedCamera.lensDirection;
        _initializing = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _cameraError = error.toString();
        _initializing = false;
      });
    }
  }

  Future<void> _switchCamera() async {
    if (_recording) return;

    final cameras = await availableCameras();

    if (cameras.length < 2) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only one camera is available on this device.'),
        ),
      );
      return;
    }

    final nextDirection = _currentDirection == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;

    final hasNextCamera = cameras.any(
      (camera) => camera.lensDirection == nextDirection,
    );

    if (!hasNextCamera) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nextDirection == CameraLensDirection.back
                ? 'Back camera is not available.'
                : 'Front camera is not available.',
          ),
        ),
      );
      return;
    }

    await _initializeCamera(preferredDirection: nextDirection);
  }

  Future<void> _toggleRecording() async {
    final controller = _controller;

    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    try {
      if (_recording) {
        final recordedFile = await controller.stopVideoRecording();

        if (!mounted) return;

        setState(() {
          _recording = false;
        });

        final savedPath = await _saveVideo(recordedFile);

        if (!mounted) return;

        setState(() {
          _lastSavedPath = savedPath;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Practice video saved: ${p.basename(savedPath)}'),
          ),
        );

        return;
      }

      await controller.startVideoRecording();

      if (!mounted) return;

      setState(() {
        _recording = true;
        _lastSavedPath = null;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _recording = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Video recording error: $error'),
        ),
      );
    }
  }

  Future<String> _saveVideo(XFile file) async {
    final directory = await getApplicationDocumentsDirectory();
    final videosDirectory = Directory(
      p.join(directory.path, 'practice_videos'),
    );

    await videosDirectory.create(recursive: true);

    final safeTitle = widget.songTitle
        .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');

    final timestamp = DateTime.now().millisecondsSinceEpoch;

    final outputPath = p.join(
      videosDirectory.path,
      '${safeTitle.isEmpty ? 'practice' : safeTitle}_$timestamp.mp4',
    );

    await File(file.path).copy(outputPath);

    return outputPath;
  }

  @override
  Widget build(BuildContext context) {
    final selectedContent = _viewMode == VideoPracticeViewMode.chordsOnly
        ? widget.chordsOnlyContent
        : widget.displayedContent;

    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.55),
        foregroundColor: Colors.white,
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
                  ? 'Practice video • Key ${widget.keyName}'
                  : '${widget.artist} • Key ${widget.keyName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Switch camera',
            onPressed: _recording ? null : _switchCamera,
            icon: const Icon(Icons.cameraswitch),
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 80, 14, 120),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          CircleAvatar(
                            child: Text(widget.keyName),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.songTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                Text(
                                  widget.artist.isEmpty
                                      ? 'Practice video'
                                      : widget.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<VideoPracticeViewMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<VideoPracticeViewMode>(
                        value: VideoPracticeViewMode.lyricsAndChords,
                        icon: Icon(Icons.library_music),
                        label: Text('Lyrics + Chords'),
                      ),
                      ButtonSegment<VideoPracticeViewMode>(
                        value: VideoPracticeViewMode.chordsOnly,
                        icon: Icon(Icons.grid_view),
                        label: Text('Chords Only'),
                      ),
                    ],
                    selected: <VideoPracticeViewMode>{_viewMode},
                    onSelectionChanged: (selection) {
                      if (selection.isEmpty) return;

                      setState(() {
                        _viewMode = selection.first;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
                      child: selectedContent.trim().isEmpty
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 32),
                              child: Center(
                                child: Text('No chords found.'),
                              ),
                            )
                          : ChordSheetView(
                              content: selectedContent,
                              fontSize: widget.fontSize + 1,
                              chordColor: widget.chordColor,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.of(context).padding.top + 64,
            right: 12,
            child: GestureDetector(
              onTap: () {
                setState(() {
                  _previewLarge = !_previewLarge;
                });
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: _previewLarge ? 220 : 132,
                height: _previewLarge ? 300 : 178,
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _recording
                        ? Colors.red
                        : Colors.white.withValues(alpha: 0.65),
                    width: _recording ? 3 : 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      blurRadius: 18,
                      color: Colors.black.withValues(alpha: 0.35),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: _buildCameraPreview(),
                    ),
                    Positioned(
                      left: 8,
                      right: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          _recording ? '● REC' : 'Tap to resize',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _recording ? Colors.redAccent : Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 18,
            child: SafeArea(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _recording
                              ? 'Recording... lyrics/chords visible on screen'
                              : _lastSavedPath == null
                                  ? 'Ready to record practice video'
                                  : 'Saved: ${p.basename(_lastSavedPath!)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        onPressed: _controller?.value.isInitialized == true
                            ? _toggleRecording
                            : null,
                        icon: Icon(
                          _recording ? Icons.stop : Icons.fiber_manual_record,
                        ),
                        label: Text(_recording ? 'Stop' : 'Record'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraPreview() {
    final controller = _controller;

    if (_initializing) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }

    if (_cameraError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _cameraError!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }

    if (controller == null || !controller.value.isInitialized) {
      return const Center(
        child: Text(
          'Camera not ready.',
          style: TextStyle(color: Colors.white),
        ),
      );
    }

    final previewSize = controller.value.previewSize;

    if (previewSize == null) {
      return CameraPreview(controller);
    }

    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: previewSize.height,
          height: previewSize.width,
          child: CameraPreview(controller),
        ),
      ),
    );
  }
}
