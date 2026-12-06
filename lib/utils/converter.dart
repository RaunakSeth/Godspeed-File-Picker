import 'dart:io';

import 'package:assimp/assimp.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Convert to an isolated temporary GLB. The caller copies it to durable storage.
Future<String?> convertToGLB(String inputPath) async {
  Directory? conversionDir;
  try {
    final tempDir = await getTemporaryDirectory();
    conversionDir = await tempDir.createTemp('assimp-');
    final outputPath = p.join(
      conversionDir.path,
      '${p.basenameWithoutExtension(inputPath)}.glb',
    );
    // A native crash bypasses Dart's catch blocks. For Blender files,
    // use a dedicated Android process so the viewer survives.
    final String? result;
    if (Platform.isAndroid && p.extension(inputPath).toLowerCase() == '.blend') {
      result = await const MethodChannel('godspeed/blender_worker')
          .invokeMethod<String>('convert', {'input': inputPath, 'output': outputPath});
    } else {
      result = await compute<_ConversionInput, String?>(
        _convertToGLBIsolate,
        _ConversionInput(inputPath, outputPath),
      );
    }
    if (result == null) {
      await conversionDir.delete(recursive: true);
    }
    return result;
  } catch (e, st) {
    debugPrint('Conversion failed: $e\n$st');
    try {
      await conversionDir?.delete(recursive: true);
    } catch (_) {}
    return null;
  }
}

class _ConversionInput {
  final String inputPath;
  final String outputPath;
  const _ConversionInput(this.inputPath, this.outputPath);
}

String? _convertToGLBIsolate(_ConversionInput input) {
  Scene? scene;
  try {
    // Complete geometry post-processing on import, before GLB export.
    // Generate normals only when missing; preserve supplied normals and colors.
    const flags = ProcessFlags.triangulate |
        ProcessFlags.joinIdenticalVertices |
        ProcessFlags.generateSmoothNormals |
        ProcessFlags.validateDataStructure;
    scene = Scene.fromFile(input.inputPath, flags: flags);
    if (scene == null) {
      debugPrint('[Assimp] Import failed: ${Assimp.errorString}');
      return null;
    }

    final success = scene.exportFile(
      input.outputPath,
      format: 'glb2',
      flags: ProcessFlags.flipUVs,
    );
    if (!success) {
      debugPrint('[Assimp] Export failed: ${Assimp.errorString}');
      return null;
    }
    return input.outputPath;
  } catch (e, st) {
    debugPrint('[Assimp] Conversion error: $e\n$st');
    return null;
  } finally {
    scene?.dispose();
  }
}
