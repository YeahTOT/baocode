// ignore_for_file: avoid_relative_lib_imports
import 'dart:convert';
import 'dart:typed_data';

import '../lib/kernel/codex_direct/images.dart';
import '../lib/kernel/codex_direct/rpc.dart';

void main() {
  const encoded =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==';
  final png = (bytes: base64Decode(encoded), mediaType: 'image/png');
  final input = encodeCodexImageInput([png]).single;
  if (input['type'] != 'image' ||
      input['url'] != 'data:image/png;base64,$encoded') {
    throw StateError(
      'The image does not use the native inline input wire format.',
    );
  }
  for (final images in [
    [(bytes: png.bytes, mediaType: 'image/jpeg')],
    [(bytes: Uint8List((2 << 20) + 1), mediaType: 'image/png')],
    List.filled(5, png),
  ]) {
    try {
      encodeCodexImageInput(images);
      throw StateError('Invalid native image was accepted.');
    } on CodexDirectRpcException {
      // Expected.
    }
  }
}
