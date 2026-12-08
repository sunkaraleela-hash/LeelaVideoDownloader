import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'video_service.dart';

/// Controller managing download and preview state.
class DownloadController extends ChangeNotifier {
  final VideoService _service;

  String _status = 'Please enter a video URL';
  String _quality = 'Best available';
  String? _outputDirectory;
  bool _isDownloading = false;
  bool _isPreviewing = false;
  double _progress = 0;
  Map<String, dynamic>? _videoInfo;

  late final void Function(String) _onStatusUpdate;
  late final void Function(String) _onError;
  late final void Function(double) _onProgressUpdate;

  DownloadController({
    required VideoService service,
    required void Function(String) onStatusUpdate,
    required void Function(String) onError,
    required void Function(double) onProgressUpdate,
  }) : _service = service {
    _onStatusUpdate = onStatusUpdate;
    _onError = onError;
    _onProgressUpdate = onProgressUpdate;
  }

  String get status => _status;
  set status(String value) {
    _status = value;
    _onStatusUpdate(value);
    notifyListeners();
  }

  String get quality => _quality;
  set quality(String value) {
    _quality = value;
    _service.quality = value;
    status = 'Video Quality: $value';
  }

  String? get outputDirectory => _outputDirectory;
  set outputDirectory(String? value) {
    _outputDirectory = value;
    _service.outputDirectory = value;
    notifyListeners();
  }

  bool get isDownloading => _isDownloading;
  set isDownloading(bool value) {
    _isDownloading = value;
    notifyListeners();
  }

  bool get isPreviewing => _isPreviewing;
  set isPreviewing(bool value) {
    _isPreviewing = value;
    notifyListeners();
  }

  double get progress => _progress;
  set progress(double value) {
    _progress = value.clamp(0.0, 1.0).toDouble();
    _onProgressUpdate(_progress);
    notifyListeners();
  }

  Map<String, dynamic>? get videoInfo => _videoInfo;
  set videoInfo(Map<String, dynamic>? value) {
    _videoInfo = value;
    notifyListeners();
  }

  // --- Public API ---

  /// Load platform-specific startup state (Android save folder).
  Future<void> initialize() async {
    await _service.loadAndroidSaveFolder();
    if (_service.isAndroid) notifyListeners();
  }

  Future<void> chooseFolder() async {
    if (_service.isAndroid) {
      final folder = await _service.chooseAndroidSaveFolder();
      if (folder != null) {
        outputDirectory = folder;
      }
      return;
    }
    try {
      final folder = await FilePicker.getDirectoryPath(
        dialogTitle: 'Choose save folder',
      );
      if (folder != null) {
        outputDirectory = folder;
      }
    } catch (e) {
      _onError('Could not choose a folder: $e');
    }
  }

  Future<void> previewVideo({required String url}) async {
    if (isDownloading || isPreviewing) return;

    isPreviewing = true;
    try {
      final info = await _service.previewVideo(url: url);
      if (info != null) {
        videoInfo = info;
        status = 'Video preview ready: ${_service.summaryTitle(info)}';
      }
    } finally {
      isPreviewing = false;
    }
  }

  Future<void> downloadVideo({required String url}) async {
    if (isDownloading || isPreviewing) return;

    if (!_service.isValidUrl(url)) {
      _onError('Please enter a valid http or https video URL.');
      return;
    }

    if (_service.isAndroid) {
      await _downloadVideoAndroid(url);
      return;
    }

    try {
      final tools = await _service.toolPaths();
      final ytDlpPath = tools['ytDlp']!;
      final ffmpegPath = tools['ffmpeg']!;

      if (!await File(ytDlpPath).exists()) {
        throw StateError('yt-dlp was not found: $ytDlpPath');
      }
      if (!await File(ffmpegPath).exists()) {
        throw StateError('ffmpeg was not found: $ffmpegPath');
      }

      final outputDirectoryValue =
          outputDirectory ?? _service.defaultOutputDirectory;
      await Directory(outputDirectoryValue).create(recursive: true);

      isDownloading = true;
      progress = 0;
      status = 'Download starting...';

      // Fetch metadata once and reuse it for the summary and format decision.
      final info = await _service.getDownloadInfo(url);
      videoInfo = info;
      final title = _service.summaryTitle(info);
      final outputFormat =
          _service.outputFormatFor((info['height'] as num?)?.toInt());

      final args = <String>[
        '--newline',
        '--no-warnings',
        '--ffmpeg-location',
        ffmpegPath,
        '--format',
        _service.formatSelector(),
        '--output',
        '$outputDirectoryValue${_service.separator}%(title).200B [%(id)s].%(ext)s',
        '--print',
        'after_move:filepath',
        '--',
        url,
      ];

      // Add MP3/AVI specific args (preserving original behavior).
      if (_service.qualityValue == 'MP3 only') {
        args.insertAll(args.length - 2, [
          '--extract-audio',
          '--audio-format',
          'mp3',
          '--audio-quality',
          '320K',
        ]);
      } else if (_service.qualityValue == 'AVI — DVD/TV') {
        args.insertAll(args.length - 2, [
          '--recode-video',
          'avi',
          '--postprocessor-args',
          // Source is already capped to <=480p by the format selector.
          // Keep the filter chain out to avoid ffmpeg filter-quoting issues on Windows.
          'VideoConvertor:-c:v mpeg4 -vtag XVID -q:v 5 -c:a libmp3lame -b:a 192k -ac 2 -ar 44100',
        ]);
      } else {
        // Remux video.
        args.insertAll(args.length - 2, ['--remux-video', outputFormat]);
      }

      args.insertAll(0, ['--encoding', 'UTF-8']);

      final process = await Process.start(ytDlpPath, args, runInShell: false);

      // Drain stderr concurrently. Reading it only after stdout has finished
      // can deadlock once the OS pipe buffer fills up.
      final stderrFuture = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .toList();

      String? finalPath;
      await for (final line in process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())) {
        final trimmed = line.trim();
        if (!trimmed.startsWith('[') && trimmed.isNotEmpty) {
          finalPath = trimmed;
        }

        final match = RegExp(r'\[download\]\s+([\d.]+)%').firstMatch(line);
        if (match != null) {
          final percent = double.tryParse(match.group(1)!) ?? 0;
          progress = percent / 100;
          status = 'Download progress: ${percent.toStringAsFixed(1)}%';
        } else if (line.contains('[Merger]')) {
          status = 'Merging video/audio...';
        } else if (line.contains('[download] Destination:')) {
          status = 'Video file downloading...';
        }
      }

      final exitCode = await process.exitCode;
      final stderrLines = await stderrFuture;

      if (exitCode == 0) {
        progress = 1;
        status = 'Download complete!';
        await _showDownloadSummary(
          title: title,
          outputFormat: outputFormat,
          savePath: finalPath ?? '',
        );
      } else {
        final errorText =
            stderrLines.where((line) => line.trim().isNotEmpty).join('\n');
        _onError(
          errorText.isEmpty
              ? 'Download failed.'
              : (errorText.length > 500
                  ? errorText.substring(errorText.length - 500)
                  : errorText),
        );
      }
    } catch (e) {
      _onError('Download error: ${e.toString()}');
    } finally {
      isDownloading = false;
      notifyListeners();
    }
  }

  /// Android downloads run through the bundled yt-dlp/FFmpeg integration and
  /// publish the finished file to the selected Downloads folder.
  Future<void> _downloadVideoAndroid(String url) async {
    isDownloading = true;
    progress = 0;
    status = 'Download starting...';

    try {
      final info = await _service.getDownloadInfo(url);
      videoInfo = info;
      final title = _service.summaryTitle(info);
      final outputFormat =
          _service.outputFormatFor((info['height'] as num?)?.toInt());

      final savedPath = await _service.downloadOnAndroid(
        url: url,
        format: _service.formatSelector(),
        quality: _service.qualityValue,
        outputFormat: outputFormat,
      );

      progress = 1;
      status =
          'Download complete: $title ($outputFormat) saved to $savedPath';
    } on PlatformException catch (e) {
      final message = e.message?.trim();
      _onError(message == null || message.isEmpty ? 'Download failed.' : message);
    } catch (e) {
      _onError('Download error: ${e.toString()}');
    } finally {
      isDownloading = false;
      notifyListeners();
    }
  }

  /// Show a download summary with the title, format, and saved path.
  Future<void> _showDownloadSummary({
    required String title,
    required String outputFormat,
    required String savePath,
  }) async {
    status = savePath.isEmpty
        ? 'Download complete: $title ($outputFormat)'
        : 'Download complete: $title ($outputFormat) saved to $savePath';
  }
}
