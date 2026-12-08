import 'package:flutter/material.dart';

import 'download_controller.dart';
import 'preview_widget.dart';
import 'quality_selector.dart';
import 'video_service.dart';

void main() {
  runApp(const LeelaVideoDownloaderApp());
}

class LeelaVideoDownloaderApp extends StatelessWidget {
  const LeelaVideoDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Leela Video Downloader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const MyHomePage(title: 'Leela Video Downloader'),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  late final TextEditingController _urlController;
  late final VideoService _videoService;
  late final DownloadController _controller;

  String _status = 'Please enter a video URL';

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController();
    _videoService = VideoService(
      urlController: _urlController,
      onStatusUpdate: _onServiceStatus,
      onError: _onServiceError,
      onProgressUpdate: _onProgressUpdate,
    );
    _controller = DownloadController(
      service: _videoService,
      onStatusUpdate: _onControllerStatus,
      onError: _onControllerError,
      onProgressUpdate: _onProgressUpdate,
    );
    _controller.initialize().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _urlController.dispose();
    super.dispose();
  }

  void _onServiceStatus(String message) {
    setState(() => _status = message);
  }

  void _onServiceError(String message) {
    setState(() => _status = 'Error: $message');
    _showSnackBar(message);
  }

  void _onProgressUpdate(double progress) {
    setState(() {});
  }

  void _onControllerStatus(String message) {
    setState(() => _status = message);
  }

  void _onControllerError(String message) {
    setState(() => _status = 'Error: $message');
    _showSnackBar(message);
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _chooseFolder() async {
    await _controller.chooseFolder();
    setState(() {
      _status = _controller.outputDirectory != null
          ? 'Folder selected'
          : _status;
    });
  }

  Future<void> _previewVideo() async {
    await _controller.previewVideo(url: _urlController.text.trim());
    setState(() {
      _status = _controller.status;
    });
  }

  Future<void> _downloadVideo() async {
    await _controller.downloadVideo(url: _urlController.text.trim());
    setState(() {
      _status = _controller.status;
    });
  }

  bool _isBusy() => _controller.isDownloading || _controller.isPreviewing;

  @override
  Widget build(BuildContext context) {
    final folder = _controller.outputDirectory ??
        _videoService.defaultOutputDirectory;
    final busy = _isBusy();

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 650),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.video_library, size: 68),
                const SizedBox(height: 12),
                const Text(
                  'Leela Video Downloader',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _urlController,
                  enabled: !busy,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Video URL',
                    hintText: 'https://example.com/video',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.link),
                  ),
                ),
                const SizedBox(height: 16),
                QualitySelector(
                  initialValue: _controller.quality,
                  onChanged: (value) {
                    setState(() {
                      _controller.quality = value;
                    });
                  },
                  busy: busy,
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: busy ? null : _previewVideo,
                  icon: _controller.isPreviewing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.preview),
                  label: Text(
                    _controller.isPreviewing
                        ? 'Fetching preview...'
                        : 'Preview Video',
                  ),
                ),
                const SizedBox(height: 12),
                PreviewWidget(service: _videoService),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: busy ? null : _chooseFolder,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Choose save folder'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Save location: $folder',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: busy ? null : _downloadVideo,
                  icon: const Icon(Icons.download),
                  label: Text(
                    _controller.isDownloading ? 'Downloading...' : 'Download Video',
                  ),
                ),
                const SizedBox(height: 20),
                if (_controller.isDownloading || _controller.progress > 0) ...[
                  LinearProgressIndicator(
                    value: _controller.isDownloading
                        ? _controller.progress
                        : 1,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${(_controller.progress * 100).toStringAsFixed(1)}%',
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 8),
                Text(_status, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                const Text(
                  'Disclaimer: Use only videos you have permission to download.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}