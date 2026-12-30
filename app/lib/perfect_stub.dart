import 'dart:typed_data';

// Standalone Dart CLI tools have no Flutter image codec.
Future<Uint8List> composePerfect(Uint8List back, Uint8List front) =>
    throw UnsupportedError('Requires the Flutter engine');
