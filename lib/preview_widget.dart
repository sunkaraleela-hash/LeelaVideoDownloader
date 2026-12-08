import 'package:flutter/material.dart';

import 'video_service.dart';

/// Preview widget that displays video metadata (title, thumbnail, uploader, duration).
/// Updated to use VideoService for metadata extraction.
class PreviewWidget extends StatelessWidget {
  final VideoService _service;
  final Function(Map<String, dynamic>)? onVideoInfoLoaded;
  final Function()? onPreviewCleared;

  const PreviewWidget({
    super.key,
    required VideoService service,
    this.onVideoInfoLoaded,
    this.onPreviewCleared,
  }) : _service = service;

  @override
  Widget build(BuildContext context) {
    final info = _service.videoInfo;
    if (info == null) return const SizedBox.shrink();

    final thumbnail = info['thumbnail']?.toString();
    final title = info['title']?.toString() ?? 'Unknown video';
    final uploader = info['uploader']?.toString() ??
        info['channel']?.toString() ??
        'Unknown';
    final duration = _service.formatDuration(info['duration']);
    final width = info['width'] ?? '?';
    final height = info['height'] ?? '?';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (thumbnail != null && thumbnail.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  thumbnail,
                  width: double.infinity,
                  height: 220,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) {
                    return const SizedBox(
                      height: 150,
                      child: Center(
                        child: Icon(Icons.image_not_supported, size: 45),
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const Divider(height: 24),
            _InfoRow(Icons.person, 'Uploader', uploader),
            _InfoRow(Icons.timer, 'Duration', duration),
            _InfoRow(Icons.high_quality, 'Resolution', '$width × $height'),
          ],
        ),
      ),
    );
  }
}

/// Helper widget for info rows.
class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _InfoRow(this.icon, this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 19),
          const SizedBox(width: 8),
          Text('$label: ', style: const TextStyle(fontWeight: FontWeight.bold)),
          Expanded(child: Text(value, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}