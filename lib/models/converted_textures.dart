import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'gltf.dart';

const missingTextureKey = 'godspeedMissingTextures';

/// Assimp can leave image URIs in an otherwise valid binary conversion.
Future<List<String>> repairConvertedTextures(
  File source,
  File repaired,
  Map<String, File> companions,
) async {
  final model = await readGltf(source);
  final images = (model['images'] as List? ?? []).cast<Map<String, dynamic>>();
  final missing = <String>{};
  final imageIndices = <int, int>{};
  final keptImages = <Map<String, dynamic>>[];
  var changed = false;
  for (var i = 0; i < images.length; i++) {
    final image = images[i];
    final reference = image['uri'];
    if (reference is String && !reference.startsWith('data:')) {
      // FBX exporters commonly store backslashes and absolute Windows paths.
      final filename = reference.replaceAll('\\', '/').split('/').last;
      final name = Uri.tryParse(filename)?.pathSegments.lastOrNull ?? filename;
      final matches = companions.keys.where(
        (key) => key.toLowerCase() == name.toLowerCase(),
      );
      final file =
          companions[name] ??
          (matches.length == 1 ? companions[matches.single] : null);
      final bytes = await file?.readAsBytes();
      final mime = bytes == null ? null : _imageMime(bytes);
      changed = true;
      if (bytes == null || mime == null) {
        missing.add(name.isEmpty ? reference : name);
        continue;
      }
      image['uri'] = Uri.dataFromBytes(bytes, mimeType: mime).toString();
    }
    imageIndices[i] = keptImages.length;
    keptImages.add(image);
  }
  if (!changed) {
    requireEmbeddedResources(model);
    return [];
  }

  if (missing.isNotEmpty) {
    final textures = (model['textures'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final textureIndices = <int, int>{};
    final keptTextures = <Map<String, dynamic>>[];
    for (var i = 0; i < textures.length; i++) {
      final texture = textures[i];
      final image = imageIndices[texture['source']];
      if (image == null) continue;
      texture['source'] = image;
      textureIndices[i] = keptTextures.length;
      keptTextures.add(texture);
    }
    for (final material
        in (model['materials'] as List? ?? []).cast<Map<String, dynamic>>()) {
      _remapMaterialTextures(material, textureIndices);
    }
    if (keptImages.isEmpty) {
      model.remove('images');
    } else {
      model['images'] = keptImages;
    }
    if (keptTextures.isEmpty) {
      model.remove('textures');
    } else {
      model['textures'] = keptTextures;
    }
    final asset = model['asset'] as Map<String, dynamic>;
    final extras = asset['extras'];
    asset['extras'] = {
      if (extras is Map<String, dynamic>) ...extras,
      missingTextureKey: missing.toList(),
    };
  }
  requireEmbeddedResources(model);
  await _rewriteGlbJson(source, repaired, model);
  return missing.toList();
}

void _remapMaterialTextures(
  Map<String, dynamic> material,
  Map<int, int> indices,
) {
  for (final entry in material.entries.toList()) {
    final value = entry.value;
    if (value is! Map<String, dynamic> || entry.key == 'extras') continue;
    if (entry.key.endsWith('Texture') && value['index'] is int) {
      final index = indices[value['index']];
      if (index == null) {
        material.remove(entry.key);
      } else {
        value['index'] = index;
      }
    } else {
      _remapMaterialTextures(value, indices);
    }
  }
}

String? _imageMime(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 137 &&
      ascii.decode(bytes.sublist(1, 4), allowInvalid: true) == 'PNG') {
    return 'image/png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 255 &&
      bytes[1] == 216 &&
      bytes[2] == 255) {
    return 'image/jpeg';
  }
  return null;
}

Future<void> _rewriteGlbJson(
  File original,
  File rewritten,
  Map<String, dynamic> model,
) async {
  final reader = await original.open();
  final header = ByteData(20);
  try {
    header.buffer.asUint8List().setAll(0, await reader.read(20));
  } finally {
    await reader.close();
  }
  final oldJsonLength = header.getUint32(12, Endian.little);
  final oldFileLength = header.getUint32(8, Endian.little);
  final json = utf8.encode(jsonEncode(model));
  final padding = (4 - json.length % 4) % 4;
  final newJsonLength = json.length + padding;
  header.setUint32(
    8,
    oldFileLength - oldJsonLength + newJsonLength,
    Endian.little,
  );
  header.setUint32(12, newJsonLength, Endian.little);

  final sink = rewritten.openWrite();
  try {
    sink.add(header.buffer.asUint8List());
    sink.add(json);
    sink.add(List.filled(padding, 0x20));
    final binaryOffset = 20 + oldJsonLength;
    if (binaryOffset < oldFileLength) {
      await sink.addStream(original.openRead(binaryOffset));
    }
  } finally {
    await sink.close();
  }
  await rewritten.rename(original.path);
}
