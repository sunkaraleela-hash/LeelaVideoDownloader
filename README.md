# LeelaVideoDownloader

A Flutter video downloader for Windows and Android, using yt-dlp and FFmpeg.

## Features

- Preview video title, thumbnail, uploader, and duration before downloading
- Select Best available, 2160p, 1440p, 1080p, 720p, or 480p
- Best available selects MKV for 1440p and higher, and MP4 for lower resolutions
- Extract audio as MP3 at 320 kbps
- Encode AVI with MPEG-4/Xvid video and MP3 audio for older TV/DVD players
- Choose the save folder
- Show a download summary with title, selected quality, format, exact saved path, and status
- Report download progress and errors
- Use yt-dlp Android integration and bundled FFmpeg on Android

## Requirements

- Flutter SDK and Dart SDK
- Windows 10 or newer for Windows builds
- yt-dlp and FFmpeg for Windows
- Android Studio and Android SDK for Android builds

## Windows tools setup

The Windows yt-dlp and FFmpeg binaries are not included. Download them from their official project pages and place them here:

```text
tools/
  yt-dlp.exe
  ffmpeg/
    ffmpeg.exe
    ffprobe.exe
```

- yt-dlp: https://github.com/yt-dlp/yt-dlp/releases
- FFmpeg: https://ffmpeg.org/download.html

## Run and build

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

For Android:

```powershell
flutter build apk --release
```

The Windows release output is a folder containing the executable and its Flutter runtime files. Keep the files together when distributing the app.

## Status

- Windows: tested; a Windows download completed successfully and displayed its exact save path.
- Android: source integration is included; build status depends on the local Android toolchain.

## Disclaimer

Use this app only for videos you have permission to download. Users are responsible for respecting copyright and website terms.
