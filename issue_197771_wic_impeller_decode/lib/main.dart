import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Builds a valid uncompressed 2x2 Baseline RGB TIFF image in memory:
/// - Top-left: Red (255, 0, 0)
/// - Top-right: Green (0, 255, 0)
/// - Bottom-left: Blue (0, 0, 255)
/// - Bottom-right: Yellow (255, 255, 0)
///
/// None of Flutter's built-in Skia codecs decode TIFF, so on Windows this
/// exercises SkImageGeneratorWIC without requiring any Store extensions.
Uint8List buildSampleTiffBytes() {
  const int entryCount = 12;
  const int ifdOffset = 8;
  const int bitsPerSampleOffset = ifdOffset + 2 + entryCount * 12 + 4; // 158
  const int xResOffset = bitsPerSampleOffset + 6; // 164
  const int yResOffset = xResOffset + 8; // 172
  const int pixelDataOffset = yResOffset + 8; // 180
  const int pixelByteCount = 2 * 2 * 3; // 12
  final ByteData data = ByteData(pixelDataOffset + pixelByteCount);

  // Little-endian TIFF header ("II", magic 42, IFD offset 8).
  data.setUint8(0, 0x49);
  data.setUint8(1, 0x49);
  data.setUint16(2, 42, Endian.little);
  data.setUint32(4, ifdOffset, Endian.little);

  // IFD entry count.
  data.setUint16(ifdOffset, entryCount, Endian.little);
  int cursor = ifdOffset + 2;

  void writeEntry(int tag, int type, int count, int valueOrOffset) {
    data.setUint16(cursor, tag, Endian.little);
    data.setUint16(cursor + 2, type, Endian.little);
    data.setUint32(cursor + 4, count, Endian.little);
    if (type == 3 && count == 1) {
      data.setUint16(cursor + 8, valueOrOffset, Endian.little);
    } else {
      data.setUint32(cursor + 8, valueOrOffset, Endian.little);
    }
    cursor += 12;
  }

  // Tags MUST be in strictly ascending numerical order (TIFF 6.0).
  writeEntry(256, 4, 1, 2); // ImageWidth = 2 (LONG)
  writeEntry(257, 4, 1, 2); // ImageLength = 2 (LONG)
  writeEntry(258, 3, 3, bitsPerSampleOffset); // BitsPerSample = [8, 8, 8]
  writeEntry(259, 3, 1, 1); // Compression = None
  writeEntry(262, 3, 1, 2); // PhotometricInterpretation = RGB
  writeEntry(273, 4, 1, pixelDataOffset); // StripOffsets
  writeEntry(277, 3, 1, 3); // SamplesPerPixel = 3
  writeEntry(278, 4, 1, 2); // RowsPerStrip = 2
  writeEntry(279, 4, 1, pixelByteCount); // StripByteCounts = 12
  writeEntry(282, 5, 1, xResOffset); // XResolution = 72/1
  writeEntry(283, 5, 1, yResOffset); // YResolution = 72/1
  writeEntry(296, 3, 1, 2); // ResolutionUnit = inches

  // Next IFD offset = 0 (single image).
  data.setUint32(cursor, 0, Endian.little);

  // BitsPerSample: 8, 8, 8.
  data.setUint16(bitsPerSampleOffset, 8, Endian.little);
  data.setUint16(bitsPerSampleOffset + 2, 8, Endian.little);
  data.setUint16(bitsPerSampleOffset + 4, 8, Endian.little);

  // XResolution & YResolution: 72 / 1.
  data.setUint32(xResOffset, 72, Endian.little);
  data.setUint32(xResOffset + 4, 1, Endian.little);
  data.setUint32(yResOffset, 72, Endian.little);
  data.setUint32(yResOffset + 4, 1, Endian.little);

  // 2x2 RGB pixels: Red, Green, Blue, Yellow.
  const List<int> pixels = <int>[
    0xFF, 0x00, 0x00, // Top-left: Red
    0x00, 0xFF, 0x00, // Top-right: Green
    0x00, 0x00, 0xFF, // Bottom-left: Blue
    0xFF, 0xFF, 0x00, // Bottom-right: Yellow
  ];
  for (int i = 0; i < pixels.length; i++) {
    data.setUint8(pixelDataOffset + i, pixels[i]);
  }

  return data.buffer.asUint8List();
}

/// Decodes encoded image [bytes] using the exact `dart:ui` API sequence from
/// issue #197771 (`ImageDescriptor.encoded` -> `instantiateCodec` ->
/// `getNextFrame`).
Future<({int descriptorWidth, int descriptorHeight, ui.Image image})>
decodeEncodedImage(Uint8List bytes) async {
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
    bytes,
  );
  try {
    final ui.ImageDescriptor descriptor = await ui.ImageDescriptor.encoded(
      buffer,
    );
    try {
      final int width = descriptor.width;
      final int height = descriptor.height;
      final ui.Codec codec = await descriptor.instantiateCodec();
      try {
        final ui.FrameInfo frame = await codec.getNextFrame();
        return (
          descriptorWidth: width,
          descriptorHeight: height,
          image: frame.image,
        );
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

void main() => runApp(const MaterialApp(home: WicDecodeReproPage()));

class WicDecodeReproPage extends StatefulWidget {
  const WicDecodeReproPage({super.key, this.autoDecode = true});

  final bool autoDecode;

  @override
  State<WicDecodeReproPage> createState() => _WicDecodeReproPageState();
}

class _WicDecodeReproPageState extends State<WicDecodeReproPage> {
  final TextEditingController _pathController = TextEditingController();
  String _status = 'Ready to decode embedded 2x2 TIFF.';
  ui.Image? _decodedImage;
  bool _succeeded = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoDecode) {
      _decodeBytes(buildSampleTiffBytes(), label: 'Embedded 2x2 RGB TIFF');
    }
  }

  @override
  void dispose() {
    _decodedImage?.dispose();
    _pathController.dispose();
    super.dispose();
  }

  Future<void> _decodeBytes(Uint8List bytes, {required String label}) async {
    final StringBuffer log = StringBuffer()..writeln('Source: $label');
    ui.Image? image;
    bool ok = false;
    try {
      final result = await decodeEncodedImage(bytes);
      image = result.image;
      log.writeln(
        'Descriptor: ${result.descriptorWidth}x${result.descriptorHeight}',
      );
      log.writeln('Decoded: ${image.width}x${image.height}');
      ok = true;
    } catch (e) {
      log.writeln('Error: $e');
    }

    if (!mounted) {
      image?.dispose();
      return;
    }
    setState(() {
      _decodedImage?.dispose();
      _decodedImage = image;
      _status = log.toString().trim();
      _succeeded = ok;
    });
  }

  Future<void> _decodeFilePath() async {
    final String path = _pathController.text.trim();
    if (path.isEmpty) {
      return;
    }
    try {
      final Uint8List bytes = await File(path).readAsBytes();
      await _decodeBytes(bytes, label: path);
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _succeeded = false;
        _status = 'Failed to read $path:\n$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Issue #197771 WIC/Impeller Decode')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Expected (after fix): embedded 2x2 TIFF decodes and renders '
              'Red (top-left), Green (top-right), Blue (bottom-left), '
              'Yellow (bottom-right).\n'
              'Buggy (before fix on Windows Impeller): Descriptor reports 2x2, '
              'then getNextFrame() fails with '
              '"Exception: Could not decompress image."',
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                ElevatedButton(
                  onPressed: () => _decodeBytes(
                    buildSampleTiffBytes(),
                    label: 'Embedded 2x2 RGB TIFF',
                  ),
                  child: const Text('Decode Embedded TIFF'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _pathController,
                    decoration: const InputDecoration(
                      labelText: 'Optional local HEIC/TIFF file path',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _decodeFilePath,
                  child: const Text('Decode File'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SelectableText(
              _status,
              style: TextStyle(
                fontFamily: 'monospace',
                color: _succeeded ? Colors.green.shade800 : Colors.red.shade800,
              ),
            ),
            const SizedBox(height: 16),
            if (_decodedImage != null)
              SizedBox(
                width: 160,
                height: 160,
                child: RawImage(
                  image: _decodedImage,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.none,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
