import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_diffusion/native_engine_v2_bindings.dart';

void main() {
  group('Native Engine V2 image conversion', () {
    test('converts interleaved RGB pixels to Flutter RGBA8888', () {
      final image = NativeEngineV2Image(
        width: 2,
        height: 1,
        channels: 3,
        bytes: Uint8List.fromList(<int>[10, 20, 30, 40, 50, 60]),
      );

      expect(
        image.toRgba8888(),
        orderedEquals(<int>[
          10, 20, 30, 255,
          40, 50, 60, 255,
        ]),
      );
    });

    test('expands grayscale pixels to opaque RGBA', () {
      final image = NativeEngineV2Image(
        width: 2,
        height: 1,
        channels: 1,
        bytes: Uint8List.fromList(<int>[17, 231]),
      );

      expect(
        image.toRgba8888(),
        orderedEquals(<int>[
          17, 17, 17, 255,
          231, 231, 231, 255,
        ]),
      );
    });

    test('copies existing RGBA pixels without channel changes', () {
      final bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);
      final image = NativeEngineV2Image(
        width: 1,
        height: 1,
        channels: 4,
        bytes: bytes,
      );

      final rgba = image.toRgba8888();
      expect(rgba, orderedEquals(<int>[1, 2, 3, 4]));
      expect(identical(rgba, bytes), isFalse);
    });

    test('rejects unsupported channel counts', () {
      final image = NativeEngineV2Image(
        width: 1,
        height: 1,
        channels: 2,
        bytes: Uint8List.fromList(<int>[1, 2]),
      );

      expect(image.toRgba8888, throwsFormatException);
    });
  });
}
