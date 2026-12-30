import 'dart:typed_data';
import 'dart:ui' as ui;

// Adaptive icon layers carry their own overscan. Fit the same normalized
// viewport to both layers, even when their exported resolutions differ.
Future<Uint8List> composePerfect(Uint8List back, Uint8List front) async {
  const size = 224;
  const output = ui.Rect.fromLTWH(0, 0, 224, 224);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  final images = <ui.Image>[];
  try {
    for (final bytes in [back, front]) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          final w = descriptor.width, h = descriptor.height;
          if (w < 48 ||
              h < 48 ||
              w > 1536 ||
              h > 1536 ||
              w > h * 1.15 ||
              h > w * 1.15) {
            throw const FormatException('图层尺寸异常');
          }
          final codec = await descriptor.instantiateCodec(
            targetWidth: 336,
            targetHeight: 336,
          );
          try {
            final image = (await codec.getNextFrame()).image;
            images.add(image);
            final source = ui.Rect.fromLTWH(
              image.width / 6,
              image.height / 6,
              image.width * 2 / 3,
              image.height * 2 / 3,
            );
            canvas.drawImageRect(image, source, output, paint);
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
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(size, size);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw const FormatException();
        return Uint8List.sublistView(png);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    if (recorder.isRecording) recorder.endRecording().dispose();
    for (final image in images) {
      image.dispose();
    }
  }
}
