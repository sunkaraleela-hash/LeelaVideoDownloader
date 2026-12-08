# LeelaVideoDownloader

Version 1.2.1. A Flutter video downloader for Windows and Android using yt-dlp and FFmpeg.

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

## Windows release

Download and extract `LeelaVideoDownloader-v1.2.1-Windows.zip`, then run `leelavideodownloader.exe`. Keep the `tools` folder beside the executable. The release archive includes yt-dlp and FFmpeg.

## Android release

Download and install `LeelaVideoDownloader-v1.2.1-Android.apk`. Downloads are saved to `Downloads/LeelaVideoDownloader` by default; you can choose another folder in the app.

## Build from source

Requirements: Flutter SDK, Dart SDK, Visual Studio with C++ desktop tools, yt-dlp, and FFmpeg.

Place the Windows tools here before running the app from source:

```text
tools/
  yt-dlp.exe
  ffmpeg/
    ffmpeg.exe
    ffprobe.exe
```

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

Android build:

```powershell
flutter build apk --release
```

Windows: release build completed and a video download was verified successfully.

## Disclaimer

Use this app only for videos you have permission to download. Users are responsible for respecting copyright and website terms.
