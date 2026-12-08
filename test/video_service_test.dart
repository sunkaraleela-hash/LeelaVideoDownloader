import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leelavideodownloader/video_service.dart';

VideoService _buildService() {
  final controller = TextEditingController();
  addTearDown(controller.dispose);
  return VideoService(urlController: controller);
}

void main() {
  group('VideoService defaults', () {
    test('quality default is Best available', () {
      expect(_buildService().quality, 'Best available');
    });

    test('progress starts at 0', () {
      expect(_buildService().progress, 0.0);
    });

    test('isDownloading and isPreviewing start as false', () {
      final service = _buildService();
      expect(service.isDownloading, isFalse);
      expect(service.isPreviewing, isFalse);
    });

    test('videoInfo starts as null', () {
      expect(_buildService().videoInfo, isNull);
    });

    test('defaultOutputDirectory is a non-empty string ending in downloads', () {
      final directory = _buildService().defaultOutputDirectory;
      expect(directory, isA<String>());
      expect(directory, isNotEmpty);
      expect(directory.endsWith('downloads'), isTrue);
    });
  });

  group('formatDuration', () {
    test('formats durations of an hour or more', () {
      expect(_buildService().formatDuration(3661), '1:01:01');
    });

    test('formats durations under an hour', () {
      expect(_buildService().formatDuration(125), '2:05');
    });

    test('handles zero', () {
      expect(_buildService().formatDuration(0), '0:00');
    });

    test('handles non-numeric input', () {
      expect(_buildService().formatDuration(null), '0:00');
    });
  });

  group('isValidUrl', () {
    test('accepts http and https URLs', () {
      final service = _buildService();
      expect(service.isValidUrl('https://example.com/watch?v=abc'), isTrue);
      expect(service.isValidUrl('http://example.com/video.mp4'), isTrue);
    });

    test('rejects missing schemes and non-http schemes', () {
      final service = _buildService();
      expect(service.isValidUrl('example.com/video'), isFalse);
      expect(service.isValidUrl('ftp://example.com/video'), isFalse);
      expect(service.isValidUrl(''), isFalse);
    });
  });

  group('formatSelector', () {
    test('MP3 selects best audio', () {
      final service = _buildService()..quality = 'MP3 only';
      expect(service.formatSelector(), 'bestaudio/best');
    });

    test('AVI selects best 480p or lower', () {
      final service = _buildService()..quality = 'AVI — DVD/TV';
      expect(
        service.formatSelector(),
        'bestvideo[height<=480]+bestaudio/best[height<=480]',
      );
    });

    test('Best available selects the best video and audio', () {
      expect(_buildService().formatSelector(), 'bestvideo+bestaudio/best');
    });

    test('specific quality caps the height', () {
      final service = _buildService()..quality = '1080p';
      expect(
        service.formatSelector(),
        'bestvideo[height<=1080]+bestaudio/best[height<=1080]',
      );
    });
  });

  group('outputFormatFor', () {
    test('MP3 returns mp3', () {
      final service = _buildService()..quality = 'MP3 only';
      expect(service.outputFormatFor(1080), 'mp3');
    });

    test('AVI returns avi', () {
      final service = _buildService()..quality = 'AVI — DVD/TV';
      expect(service.outputFormatFor(480), 'avi');
    });

    test('2160p and 1440p return mkv', () {
      expect((_buildService()..quality = '2160p').outputFormatFor(2160), 'mkv');
      expect((_buildService()..quality = '1440p').outputFormatFor(1440), 'mkv');
    });

    test('lower fixed qualities return mp4', () {
      expect((_buildService()..quality = '1080p').outputFormatFor(1080), 'mp4');
    });

    test('Best available picks mkv at 1440p and above', () {
      expect(_buildService().outputFormatFor(1440), 'mkv');
      expect(_buildService().outputFormatFor(2160), 'mkv');
    });

    test('Best available picks mp4 below 1440p', () {
      expect(_buildService().outputFormatFor(1080), 'mp4');
      expect(_buildService().outputFormatFor(0), 'mp4');
    });
  });

  group('tool paths', () {
    test('yt-dlp and ffmpeg resolve under the tools directory', () async {
      final tools = await _buildService().toolPaths();
      String normalize(String value) => value.replaceAll(r'\', '/');
      expect(normalize(tools['ytDlp']!), contains('/tools/yt-dlp'));
      expect(normalize(tools['ffmpeg']!), contains('/tools/ffmpeg/ffmpeg'));
    });
  });

  group('sanitizeFilename', () {
    test('replaces invalid filename characters', () {
      expect(
        _buildService().sanitizeFilename('file:<name>?test*|val'),
        'file__name__test__val',
      );
    });

    test('preserves valid characters', () {
      expect(
        _buildService().sanitizeFilename('valid-file_name123.mp4'),
        'valid-file_name123.mp4',
      );
    });

    test('drops directory components', () {
      expect(
        _buildService().sanitizeFilename(r'C:\videos\movie.mp4'),
        'movie.mp4',
      );
      expect(_buildService().sanitizeFilename('/tmp/movie.mp4'), 'movie.mp4');
    });

    test('strips leading and trailing dots without throwing', () {
      expect(_buildService().sanitizeFilename('.abc.'), 'abc');
    });

    test('truncates names to 180 characters', () {
      final longName = List.filled(200, 'a').join();
      expect(_buildService().sanitizeFilename(longName).length, 180);
    });

    test('falls back when nothing usable remains', () {
      expect(_buildService().sanitizeFilename('...'), 'LeelaVideo_download');
    });
  });
}
