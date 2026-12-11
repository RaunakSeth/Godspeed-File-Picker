import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

Future<Map<String, dynamic>> readGltf(File file) async {
  if (p.extension(file.path).toLowerCase() == '.gltf') {
    return _decode(await file.readAsBytes());
  }
  final reader = await file.open();
  try {
    final header = ByteData.sublistView(await reader.read(20));
    if (header.lengthInBytes != 20 ||
        header.getUint32(0, Endian.little) != 0x46546c67 ||
        header.getUint32(4, Endian.little) != 2 ||
        header.getUint32(8, Endian.little) != await reader.length() ||
        header.getUint32(16, Endian.little) != 0x4e4f534a) {
      throw const FormatException('Invalid glTF 2.0 binary header.');
    }
    final size = header.getUint32(12, Endian.little);
    if (size > header.getUint32(8, Endian.little) - 20 || size % 4 != 0) {
      throw const FormatException('Invalid GLB JSON chunk.');
    }
    final model = _decode(await reader.read(size));
    final length = header.getUint32(8, Endian.little);
    var cursor = 20 + size;
    var binSize = 0;
    while (cursor < length) {
      final bytes = await reader.read(8);
      if (bytes.length != 8) {
        throw const FormatException('Truncated GLB chunk.');
      }
      final chunk = ByteData.sublistView(bytes);
      final chunkSize = chunk.getUint32(0, Endian.little);
      if (chunkSize % 4 != 0 || chunkSize > length - cursor - 8) {
        throw const FormatException('Invalid GLB chunk length.');
      }
      if (cursor == 20 + size &&
          chunk.getUint32(4, Endian.little) == 0x004e4942) {
        binSize = chunkSize;
      }
      cursor += 8 + chunkSize;
      await reader.setPosition(cursor);
    }
    final buffers = model['buffers'];
    if (buffers is List && buffers.isNotEmpty && buffers.first['uri'] == null) {
      final declared = buffers.first['byteLength'];
      if (declared is! int ||
          declared < 0 ||
          declared > binSize ||
          binSize - declared > 3) {
        throw const FormatException('Invalid GLB binary buffer.');
      }
    }
    return model;
  } finally {
    await reader.close();
  }
}

Map<String, dynamic> _decode(List<int> bytes) {
  final value = jsonDecode(utf8.decode(bytes));
  if (value is! Map<String, dynamic> ||
      value['asset'] is! Map ||
      value['asset']['version'] != '2.0') {
    throw const FormatException('A glTF 2.0 model is required.');
  }
  return value;
}

Iterable<Map<String, dynamic>> gltfResources(Map<String, dynamic> model) sync* {
  for (final key in ['buffers', 'images']) {
    for (final item in (model[key] as List? ?? const [])) {
      if (item is Map<String, dynamic> && item['uri'] is String) yield item;
    }
  }
}

Future<void> embedGltfResources(
  Map<String, dynamic> model,
  Map<String, File> selected,
) async {
  for (final resource in gltfResources(model)) {
    final uri = Uri.parse(resource['uri'] as String);
    if (uri.scheme == 'data') continue;
    if (uri.hasScheme ||
        uri.hasAuthority ||
        uri.path.startsWith('/') ||
        uri.pathSegments.contains('..') ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.isEmpty) {
      throw const FormatException(
        'The model references an unsupported resource URL.',
      );
    }
    final name = uri.pathSegments.last;
    final file = selected[name];
    if (file == null) {
      throw FormatException(
        'Select the companion file “$name” with the model.',
      );
    }
    final mime =
        resource['mimeType'] as String? ??
        switch (p.extension(name).toLowerCase()) {
          '.png' => 'image/png',
          '.jpg' || '.jpeg' => 'image/jpeg',
          '.webp' => 'image/webp',
          '.ktx2' => 'image/ktx2',
          '.avif' => 'image/avif',
          _ => 'application/octet-stream',
        };
    resource['uri'] = Uri.dataFromBytes(
      await file.readAsBytes(),
      mimeType: mime,
    ).toString();
  }
}

void requireEmbeddedResources(Map<String, dynamic> model) {
  if (gltfResources(
    model,
  ).any((entry) => !Uri.parse(entry['uri'] as String).isScheme('data'))) {
    throw const FormatException('Export this model as a self-contained GLB.');
  }
}
