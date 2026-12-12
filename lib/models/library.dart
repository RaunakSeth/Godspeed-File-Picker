import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'converted_textures.dart';
import 'gltf.dart';

const modelExtensions = {
  '.glb',
  '.gltf',
  '.obj',
  '.fbx',
  '.stl',
  '.ply',
  '.dae',
  '.blend',
  '.3ds',
};

class ModelInput {
  const ModelInput(this.name, this.path);
  final String name;
  final String path;
}

class ModelAsset {
  const ModelAsset({required this.name, required this.path, this.sourceFormat});

  final String name;
  final String path;
  final String? sourceFormat;

  factory ModelAsset.fromJson(Map<String, dynamic> json) => ModelAsset(
    name: json['name'] as String,
    path: json['path'] as String,
    sourceFormat: json['sourceFormat'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'path': path,
    'sourceFormat': sourceFormat,
  };

  ModelAsset renamed(String name) =>
      ModelAsset(name: name, path: path, sourceFormat: sourceFormat);

  String get exportName =>
      '${p.basenameWithoutExtension(name)}${p.extension(path)}';
}

class ImportResult {
  const ImportResult(
    this.asset, {
    required this.cacheHit,
    this.missingTextures = const [],
  });
  final ModelAsset asset;
  final bool cacheHit;
  final List<String> missingTextures;
}

class ModelLibrary {
  ModelLibrary(this.root, this.preferences, this.convert);

  final Directory root;
  final SharedPreferences preferences;
  final Future<void> Function(String, String) convert;

  List<ModelAsset> load() {
    final raw = preferences.getString('pickedModels');
    if (raw == null) return [];
    return (jsonDecode(raw) as List).map((entry) {
      final asset = ModelAsset.fromJson(entry as Map<String, dynamic>);
      if (p.basename(p.dirname(asset.path)) != 'model-cache') return asset;
      return ModelAsset(
        name: asset.name,
        path: p.join(root.path, 'model-cache', p.basename(asset.path)),
        sourceFormat: asset.sourceFormat,
      );
    }).toList();
  }

  Future<void> save(List<ModelAsset> assets) async {
    if (!await preferences.setString('pickedModels', jsonEncode(assets))) {
      throw const FileSystemException('Could not save the asset library.');
    }
  }

  Future<ImportResult> import(
    ModelInput primary,
    List<ModelInput> inputs,
  ) async {
    final extension = p.extension(primary.name).toLowerCase();
    final files = <String, File>{};
    for (final input in [
      primary,
      ...inputs.where((file) => file.path != primary.path),
    ]) {
      final name = input.name;
      if (name.isEmpty ||
          name == '.' ||
          name == '..' ||
          name.contains('/') ||
          name.contains('\\') ||
          files.containsKey(name)) {
        throw const FormatException('Select files with distinct, valid names.');
      }
      files[name] = File(input.path);
    }

    final fingerprint = [
      'assimp-worker-3',
      primary.name,
      ...await Future.wait(
        (files.keys.toList()..sort()).map(
          (name) async => [
            name,
            (await sha256.bind(files[name]!.openRead()).first).toString(),
          ],
        ),
      ),
    ];
    final key = sha256.convert(utf8.encode(jsonEncode(fingerprint))).toString();
    final cache = Directory(p.join(root.path, 'model-cache'));
    await cache.create(recursive: true);
    final outputExtension = extension == '.gltf' ? '.gltf' : '.glb';
    final saved = File(p.join(cache.path, '$key$outputExtension'));
    final asset = ModelAsset(
      name: primary.name,
      path: saved.path,
      sourceFormat: extension.isEmpty ? null : extension.substring(1),
    );
    final converted = extension != '.glb' && extension != '.gltf';
    if (await saved.exists()) {
      final json = converted ? await readGltf(saved) : null;
      final missing = json?['asset']['extras'];
      return ImportResult(
        asset,
        cacheHit: true,
        missingTextures: missing is Map
            ? (missing[missingTextureKey] as List? ?? []).cast<String>()
            : const [],
      );
    }

    final stage = await cache.createTemp('import-');
    try {
      // Give source and output different directories even for identical basenames.
      final sourceDir = await Directory(p.join(stage.path, 'source')).create();
      final staged = <String, File>{};
      for (final entry in files.entries) {
        staged[entry.key] = await entry.value.copy(
          p.join(sourceDir.path, entry.key),
        );
      }
      final source = staged[primary.name]!;
      final output = File(p.join(stage.path, 'model$outputExtension'));
      List<String> missing = [];
      switch (extension) {
        case '.glb':
          requireEmbeddedResources(await readGltf(source));
          await source.copy(output.path);
        case '.gltf':
          final json = await readGltf(source);
          await embedGltfResources(json, staged);
          await output.writeAsString(jsonEncode(json), flush: true);
        default:
          await convert(source.path, output.path);
          missing = await repairConvertedTextures(
            output,
            File(p.join(stage.path, 'repaired.glb')),
            staged,
          );
      }
      await output.rename(saved.path);
      return ImportResult(asset, cacheHit: false, missingTextures: missing);
    } finally {
      await stage.delete(recursive: true);
    }
  }

  Future<void> removeUnreferenced(
    ModelAsset asset,
    List<ModelAsset> remaining,
  ) async {
    if (remaining.any((item) => item.path == asset.path)) return;
    final cache = p.join(root.path, 'model-cache');
    final parent = p.dirname(asset.path);
    final owned =
        parent == cache ||
        (p.dirname(parent) == root.path &&
            p.basename(parent).startsWith('model-')) ||
        parent == root.path;
    if (!owned) return;
    final file = File(asset.path);
    if (await file.exists()) await file.delete();
    if (parent != root.path && parent != cache) {
      final dir = Directory(parent);
      if (await dir.exists() && await dir.list().isEmpty) await dir.delete();
    }
  }
}
