import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leelavideodownloader/main.dart';

void main() {
  testWidgets('renders the downloader form', (WidgetTester tester) async {
    await tester.pumpWidget(const LeelaVideoDownloaderApp());

    expect(find.text('Leela Video Downloader'), findsWidgets);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Video Quality'), findsOneWidget);
    expect(find.text('Preview Video'), findsOneWidget);
    expect(find.text('Download Video'), findsOneWidget);
    expect(find.text('Choose save folder'), findsOneWidget);
  });

  testWidgets('quality dropdown offers every format', (WidgetTester tester) async {
    await tester.pumpWidget(const LeelaVideoDownloaderApp());

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();

    expect(find.text('MP3 only — 320 kbps'), findsOneWidget);
    expect(find.text('AVI — older TV/DVD players'), findsOneWidget);
  });
}
