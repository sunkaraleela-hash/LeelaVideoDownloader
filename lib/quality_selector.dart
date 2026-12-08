import 'package:flutter/material.dart';

/// Quality/format selection dropdown.
class QualitySelector extends StatefulWidget {
  final String initialValue;
  final ValueChanged<String>? onChanged;
  final bool busy;

  const QualitySelector({
    super.key,
    required this.initialValue,
    this.onChanged,
    this.busy = false,
  });

  @override
  State<QualitySelector> createState() => _QualitySelectorState();
}

class _QualitySelectorState extends State<QualitySelector> {
  static const List<DropdownMenuItem<String>> _qualityItems = [
    DropdownMenuItem(
      value: 'Best available',
      child: Text('Best available quality'),
    ),
    DropdownMenuItem(
      value: '2160p',
      child: Text('2160p (4K), if available'),
    ),
    DropdownMenuItem(
      value: '1440p',
      child: Text('1440p (2K), if available'),
    ),
    DropdownMenuItem(
      value: '1080p',
      child: Text('1080p Full HD'),
    ),
    DropdownMenuItem(value: '720p', child: Text('720p HD')),
    DropdownMenuItem(value: '480p', child: Text('480p')),
    DropdownMenuItem(
      value: 'MP3 only',
      child: Text('MP3 only — 320 kbps'),
    ),
    DropdownMenuItem(
      value: 'AVI — DVD/TV',
      child: Text('AVI — older TV/DVD players'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: widget.initialValue,
      decoration: const InputDecoration(
        labelText: 'Video Quality',
        border: OutlineInputBorder(),
      ),
      items: _qualityItems,
      // Passing null disables the dropdown while a job is running.
      onChanged: widget.busy
          ? null
          : (value) {
              if (value != null) {
                widget.onChanged?.call(value);
              }
            },
    );
  }
}
