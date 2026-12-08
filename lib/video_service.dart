import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as path;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Core video service handling yt-dlp/FFmpeg operations.
class VideoService {
  /// Bridge to the bundled yt-dlp/FFmpeg integration in MainActivity.kt.
  static const MethodChannel _androidMethods =
      MethodChannel('com.example.leelavideodownloader/downloads');
  static const EventChannel _androidProgress =
      EventChannel('com.example.leelavideodownloader/download_progress');

  final TextEditingController urlController;
  final void Function(String)? onStatusUpdate;
  final void Function(String)? onError;
  final void Function(double)? onProgressUpdate;

  String _quality = 'Best available';
  String? _outputDirectory;
  bool _isDownloading = false;
  bool _isPreviewing = false;
  double _progress = 0;
  Map<String, dynamic>? _videoInfo;
  String _androidSaveFolder = 'Downloads/LeelaVideoDownloader';

  VideoService({
    required this.urlController,
    this.onStatusUpdate,
    this.onError,
    this.onProgressUpdate,
  });

  // --- Platform paths ---
  String get _root => _determineRoot();
  String get _separator => Platform.pathSeparator;
  String get _ytDlpPath =>
      path.join(_root, 'tools', 'yt-dlp${_getExecutableExtension()}');
  String get _ffmpegPath =>
      path.join(_root, 'tools', 'ffmpeg', 'ffmpeg${_getExecutableExtension()}');
  String get _defaultOutputDirectory =>
      isAndroid ? _androidSaveFolder : path.join(_root, 'downloads');

  /// Android uses the bundled yt-dlp/FFmpeg Kotlin integration instead of
  /// spawning desktop executables.
  bool get isAndroid => Platform.isAndroid;

  /// Locate the folder that contains the `tools` directory.
  ///
  /// A packaged build keeps `tools` beside the executable, while `flutter run`
  /// uses the project directory as the working directory. Check both (and a few
  /// parents) and pick the first candidate that actually contains yt-dlp.
  String _determineRoot() {
    final candidates = <String>[];

    void addWithAncestors(String start, int maxDepth) {
      try {
        var dir = Directory(start);
        for (var i = 0; i < maxDepth; i++) {
          candidates.add(dir.path);
          final parent = dir.parent;
          if (parent.path == dir.path) break;
          dir = parent;
        }
      } catch (_) {
        // Ignore this source; other candidates may still work.
      }
    }

    try {
      final exe = Platform.resolvedExecutable;
      if (exe.isNotEmpty) {
        addWithAncestors(path.dirname(exe), 5);
      }
    } catch (_) {
      // Ignore and fall back to the working directory.
    }

    try {
      addWithAncestors(Directory.current.path, 7);
    } catch (_) {
      // Ignore; the executable directory may still be usable.
    }

    final extension = _getExecutableExtension();
    for (final candidate in candidates) {
      final marker = path.join(candidate, 'tools', 'yt-dlp$extension');
      if (File(marker).existsSync()) return candidate;
    }

    for (final candidate in candidates) {
      if (Directory(candidate).existsSync()) return candidate;
    }

    return Directory.current.path;
  }

  /// Get executable extension for the current platform.
  String _getExecutableExtension() {
    if (Platform.isWindows) {
      return '.exe';
    }
    // On Linux/macOS, typically no extension needed
    return '';
  }

  // --- URL validation ---
  bool isValidUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.hasAuthority &&
        (uri.scheme == 'https' || uri.scheme == 'http');
  }

  // --- Quality/format selection ---
  String formatSelector() {
    if (_quality == 'MP3 only') return 'bestaudio/best';
    if (_quality == 'AVI — DVD/TV') {
      return 'bestvideo[height<=480]+bestaudio/best[height<=480]';
    }
    switch (_quality) {
      case '2160p':
        return 'bestvideo[height<=2160]+bestaudio/best[height<=2160]';
      case '1440p':
        return 'bestvideo[height<=1440]+bestaudio/best[height<=1440]';
      case '1080p':
        return 'bestvideo[height<=1080]+bestaudio/best[height<=1080]';
      case '720p':
        return 'bestvideo[height<=720]+bestaudio/best[height<=720]';
      case '480p':
        return 'bestvideo[height<=480]+bestaudio/best[height<=480]';
      default:
        return 'bestvideo+bestaudio/best';
    }
  }

  String outputFormatFor(int? availableHeight) {
    if (_quality == 'MP3 only') return 'mp3';
    if (_quality == 'AVI — DVD/TV') return 'avi';
    if (_quality == '2160p' || _quality == '1440p') return 'mkv';
    if (_quality == 'Best available') {
      return (availableHeight ?? 0) >= 1440 ? 'mkv' : 'mp4';
    }
    return 'mp4';
  }

  // --- Quality setter ---
  set quality(String value) {
    _quality = value;
    onStatusUpdate?.call('Quality set to: $value');
  }

  String get quality => _quality;

  // --- Progress ---
  set progress(double value) {
    _progress = value.clamp(0.0, 1.0);
    onProgressUpdate?.call(_progress);
  }

  double get progress => _progress;

  // --- Download state ---
  bool get isDownloading => _isDownloading;
  set isDownloading(bool value) {
    _isDownloading = value;
    onStatusUpdate?.call(value ? 'Download started' : 'Download completed');
  }

  bool get isPreviewing => _isPreviewing;
  set isPreviewing(bool value) {
    _isPreviewing = value;
    onStatusUpdate?.call(value ? 'Preview started' : 'Preview completed');
  }

  // --- Video info / metadata ---
  Map<String, dynamic>? get videoInfo => _videoInfo;
  set videoInfo(Map<String, dynamic>? value) {
    _videoInfo = value;
    onStatusUpdate?.call(value != null ? 'Video info loaded' : 'Video info cleared');
  }

  // --- Output directory ---
  String? get outputDirectory => _outputDirectory;
  set outputDirectory(String? value) {
    _outputDirectory = value;
    onStatusUpdate?.call('Save folder: ${value ?? _defaultOutputDirectory}');
  }

  // --- Default output directory ---
  String get defaultOutputDirectory => _defaultOutputDirectory;

  // --- Public separator ---
  String get separator => _separator;

  // --- Public quality value ---
  String get qualityValue => _quality;

  /// Read the save folder Android currently uses (app Downloads by default or
  /// a folder chosen with the system picker).
  Future<void> loadAndroidSaveFolder() async {
    if (!isAndroid) return;
    try {
      final result = await _androidMethods
          .invokeMapMethod<String, dynamic>('getSaveFolder');
      final display = result?['displayPath']?.toString();
      if (display != null && display.isNotEmpty) {
        _androidSaveFolder = display;
      }
    } on PlatformException catch (e) {
      onError?.call(e.message ?? 'Could not read the save folder.');
    }
  }

  /// Open Android's system folder picker and persist the chosen folder.
  /// Returns the folder's display path, or null when the picker was cancelled.
  Future<String?> chooseAndroidSaveFolder() async {
    try {
      final result = await _androidMethods.invokeMethod<dynamic>('chooseSaveFolder');
      if (result is Map) {
        final display = result['displayPath']?.toString();
        if (display != null && display.isNotEmpty) {
          _androidSaveFolder = display;
          onStatusUpdate?.call('Save folder: $display');
          return display;
        }
      }
      return null;
    } on PlatformException catch (e) {
      onError?.call(e.message ?? 'Could not choose a save folder.');
      return null;
    }
  }

  /// Fetch metadata through the bundled Android yt-dlp integration.
  Future<Map<String, dynamic>?> _androidVideoInfo(String url) async {
    try {
      final result = await _androidMethods
          .invokeMapMethod<String, dynamic>('getVideoInfo', {'url': url});
      if (result == null) {
        onError?.call('Android returned no video information.');
        return null;
      }
      return Map<String, dynamic>.from(result);
    } on PlatformException catch (e) {
      onError?.call(e.message ?? 'Could not read video information.');
      return null;
    }
  }

  /// Download with the bundled Android yt-dlp/FFmpeg integration, publish the
  /// finished file to the selected folder, and return the displayed save path.
  Future<String> downloadOnAndroid({
    required String url,
    required String format,
    required String quality,
    required String outputFormat,
  }) async {
    final stagingDirectory = await _androidMethods
        .invokeMethod<String>('createStagingDirectory');
    if (stagingDirectory == null || stagingDirectory.isEmpty) {
      throw StateError('Android could not create a download folder.');
    }

    StreamSubscription<dynamic>? progressSubscription;
    try {
      // Subscribe before starting the download so no progress events are lost.
      progressSubscription = _androidProgress.receiveBroadcastStream().listen(
        (event) {
          if (event is! Map) return;
          final value = event['progress'];
          final percent = value is num
              ? value.toDouble()
              : double.tryParse(value?.toString() ?? '');
          if (percent != null && percent.isFinite && percent >= 0) {
            progress = percent / 100;
            onStatusUpdate?.call(
              'Download progress: ${percent.toStringAsFixed(1)}%',
            );
          }
          final line = event['line']?.toString() ?? '';
          if (line.contains('[Merger]')) {
            onStatusUpdate?.call('Merging video/audio...');
          } else if (line.contains('[ExtractAudio]') ||
              line.contains('[VideoConvertor]')) {
            onStatusUpdate?.call('Processing media...');
          }
        },
        onError: (Object error) {
          onError?.call('Android progress channel error: $error');
        },
      );

      final downloadedPath = await _androidMethods.invokeMethod<String>(
        'downloadAndroid',
        <String, dynamic>{
          'url': url,
          'format': format,
          'quality': quality,
          'outputFormat': outputFormat,
          'stagingDirectory': stagingDirectory,
        },
      );
      if (downloadedPath == null || downloadedPath.isEmpty) {
        throw StateError('Android did not return the downloaded file.');
      }

      final publishedPath = await _androidMethods.invokeMethod<String>(
        'publishDownload',
        <String, dynamic>{'path': downloadedPath},
      );
      return _displayAndroidPath(publishedPath, downloadedPath);
    } finally {
      await progressSubscription?.cancel();
    }
  }

  String _displayAndroidPath(String? publishedPath, String fallbackPath) {
    final value = (publishedPath == null || publishedPath.isEmpty)
        ? fallbackPath
        : publishedPath;
    final normalized = value.replaceAll('\\', '/');
    if (normalized.contains('/')) return normalized;
    return 'Downloads/LeelaVideoDownloader/$normalized';
  }

  /// Extract video metadata using yt-dlp (no download).
  Future<Map<String, dynamic>?> previewVideo({
    required String url,
  }) async {
    if (_isDownloading || _isPreviewing) return null;

    if (!isValidUrl(url)) {
      onError?.call('Please enter a valid http or https video URL.');
      return null;
    }

    if (isAndroid) {
      _isPreviewing = true;
      videoInfo = null;
      try {
        final info = await _androidVideoInfo(url);
        if (info == null) return null;
        _videoInfo = info;
        onStatusUpdate?.call('Video information ready');
        return info;
      } finally {
        _isPreviewing = false;
      }
    }

    // Desktop platforms: run yt-dlp directly
    late final Map<String, String> tools;
    try {
      tools = await _toolPaths();
    } catch (e) {
      onError?.call('Downloader is not configured: $e');
      return null;
    }

    final ytDlpPath = tools['ytDlp']!;
    final ytDlp = File(ytDlpPath);

    if (!await ytDlp.exists()) {
      onError?.call('yt-dlp was not found: $ytDlpPath');
      return null;
    }

    _isPreviewing = true;
    videoInfo = null;

    try {
      final result = await Process.run(
        ytDlpPath,
        [
          '--encoding',
          'UTF-8',
          '--dump-single-json',
          '--skip-download',
          '--no-warnings',
          '--no-playlist',
          '--',
          url,
        ],
        runInShell: false,
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      );

      if (result.exitCode != 0) {
        final error = result.stderr.toString().trim();
        throw Exception(error.isEmpty ? 'Could not read video information.' : error);
      }

      final decoded = jsonDecode(result.stdout.toString());

      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Video information is not in valid format.');
      }

      _videoInfo = decoded;
      onStatusUpdate?.call('Video information ready');
      return decoded;
    } catch (e) {
      _videoInfo = null;
      onError?.call('Preview failed: ${e.toString()}');
      return null;
    } finally {
      _isPreviewing = false;
    }
  }

  /// Get download information without downloading.
  Future<Map<String, dynamic>> getDownloadInfo(String url) async {
    if (isAndroid) {
      final info = await _androidVideoInfo(url);
      if (info == null) {
        throw StateError('Could not read video information.');
      }
      return info;
    }
    final tools = await _toolPaths();
    final result = await Process.run(
      tools['ytDlp']!,
      [
        '--encoding',
        'UTF-8',
        '--dump-single-json',
        '--skip-download',
        '--no-warnings',
        '--no-playlist',
        '--',
        url,
      ],
      runInShell: false,
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    if (result.exitCode != 0) {
      final error = result.stderr.toString().trim();
      throw StateError(
        error.isEmpty ? 'Could not read video information.' : error,
      );
    }
    final decoded = jsonDecode(result.stdout.toString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid video information.');
    }
    return decoded;
  }

  /// Internal: tool paths for desktop platforms.
  Future<Map<String, String>> _toolPaths() async {
    return {'ytDlp': _ytDlpPath, 'ffmpeg': _ffmpegPath};
  }

  /// Public wrapper for _toolPaths
  Future<Map<String, String>> toolPaths() async => _toolPaths();

  /// Format duration for display.
  String formatDuration(dynamic seconds) {
    final total = seconds is num ? seconds.toInt() : 0;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final secs = total % 60;

    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    }
    return '$minutes:${secs.toString().padLeft(2, '0')}';
  }

  /// Sanitize filename (cross-platform version).
  String sanitizeFilename(String input) {
    final lastSlash = input.lastIndexOf('/');
    final lastBackslash = input.lastIndexOf('\\');
    final lastSep = lastSlash > lastBackslash ? lastSlash : lastBackslash;
    final leaf = lastSep >= 0 ? input.substring(lastSep + 1) : input;
    var safe = leaf
        .split('')
        .map((character) {
          final code = character.codeUnitAt(0);
          if (code < 32 || code == 127 || '<>:"|?*'.contains(character)) {
            return '_';
          }
          return character;
        })
        .join('')
        .replaceAll(RegExp(r'^\.+|\.+$'), '')
        .trim();
    if (safe.length > 180) {
      safe = safe.substring(0, 180);
    }
    return safe.isNotEmpty ? safe : 'LeelaVideo_download';
  }

  /// Summary title from info map.
  String summaryTitle(Map<String, dynamic> info) {
    final title = info['title']?.toString().trim();
    return title == null || title.isEmpty ? 'Unknown title' : title;
  }
}