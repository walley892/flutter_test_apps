import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:issue_197771_wic_impeller_decode/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Decodes embedded 2x2 RGB TIFF with accurate RGBA channel order',
    (WidgetTester tester) async {
      final result = await tester.runAsync(() async {
        final decoded = await decodeEncodedImage(buildSampleTiffBytes());
        final ByteData? rgba = await decoded.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        decoded.image.dispose();
        return (
          descriptorWidth: decoded.descriptorWidth,
          descriptorHeight: decoded.descriptorHeight,
          rgba: rgba,
        );
      });

      expect(result, isNotNull);
      expect(result!.descriptorWidth, 2);
      expect(result.descriptorHeight, 2);
      expect(result.rgba, isNotNull);

      final Uint8List bytes = result.rgba!.buffer.asUint8List();
      // Verify R and B are NOT swapped (Red, Green, Blue, Yellow).
      expect(bytes.sublist(0, 4), <int>[0xFF, 0x00, 0x00, 0xFF]); // Red
      expect(bytes.sublist(4, 8), <int>[0x00, 0xFF, 0x00, 0xFF]); // Green
      expect(bytes.sublist(8, 12), <int>[0x00, 0x00, 0xFF, 0xFF]); // Blue
      expect(bytes.sublist(12, 16), <int>[0xFF, 0xFF, 0x00, 0xFF]); // Yellow

      await tester.pumpWidget(
        const MaterialApp(home: WicDecodeReproPage(autoDecode: false)),
      );
      expect(find.text('Decode Embedded TIFF'), findsOneWidget);
    },
  );
}
