import 'dart:convert';
import 'dart:typed_data';

import 'rpc.dart';

typedef CodexImage = ({Uint8List bytes, String mediaType});

/// Keep the raw attachment budget well below the App Server frame limit
/// after base64 inflation. Only send user-attached inline bytes, never an
/// arbitrary fetch URL or a Windows file path to a remote Linux host.
String? codexImageIssue(List<CodexImage> images) {
  if (images.length > 4) return 'Attach at most four Codex images per message.';
  for (final image in images) {
    final bytes = image.bytes;
    if (bytes.isEmpty || bytes.length > (2 << 20)) {
      return 'Each Codex image must be no larger than 2 MiB.';
    }
    bool matches(List<int> prefix, [int offset = 0]) {
      if (bytes.length < prefix.length + offset) return false;
      for (var index = 0; index < prefix.length; index++) {
        if (bytes[offset + index] != prefix[index]) return false;
      }
      return true;
    }

    final valid = switch (image.mediaType) {
      'image/png' => matches(const [137, 80, 78, 71, 13, 10, 26, 10]),
      'image/jpeg' => matches(const [255, 216, 255]),
      'image/webp' =>
        matches(const [82, 73, 70, 70]) && matches(const [87, 69, 66, 80], 8),
      _ => false,
    };
    if (!valid) return 'Attach a valid PNG, JPEG or WebP image to Codex.';
  }
  return null;
}

List<Map<String, Object?>> encodeCodexImageInput(List<CodexImage> images) {
  if (codexImageIssue(images) case final error?) {
    throw CodexDirectRpcException(error);
  }
  return [
    for (final image in images)
      {
        'type': 'image',
        'url': 'data:${image.mediaType};base64,${base64Encode(image.bytes)}',
      },
  ];
}
