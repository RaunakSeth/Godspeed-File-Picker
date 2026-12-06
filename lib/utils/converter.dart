// converter.dart
import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart'; // for compute
import 'package:assimp/assimp.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Entry point: Converts a model file to GLB format and returns new path.
Future<String?> convertToGLB(String inputPath) async {
  try {
    final tempDir = await getTemporaryDirectory();
    final outputPath = p.join(
      tempDir.path,
      '${p.basenameWithoutExtension(inputPath)}.glb',
    );

    // Call Assimp converter in a separate isolate
    final result = await compute<_ConversionInput, String?>(
      _convertToGLBIsolate,
      _ConversionInput(inputPath, outputPath),
    );

    if (result == null) {
      print('[Assimp] Export failed.');
    }
    return result;
  } catch (e, st) {
    print('Conversion failed: $e\n$st');
    return null;
  }
}

// Payload to send into isolate
class _ConversionInput {
  final String inputPath;
  final String outputPath;

  const _ConversionInput(this.inputPath, this.outputPath);
}

/// Runs on a background isolate to avoid blocking the UI thread.
String? _convertToGLBIsolate(_ConversionInput input) {
  try {
    final scene = Scene.fromFile(input.inputPath);
    if (scene == null) {
      print('[Assimp] Import failed: ${Assimp.errorString}');
      return null;
    }

    const int flags = 0x8       // Triangulate
    | 0x2                   // JoinIdenticalVertices
    | 0x20                  // GenSmoothNormals
    | 0x800000              // FlipUVs
    | 0x200;                // ValidateDataStructure

    final success = scene.exportFile(
      input.outputPath,
      format: 'glb2',
      flags: flags,
    );

    if (!success) {
      print('[Assimp] Export failed: ${Assimp.errorString}');
      return null;
    }

    return input.outputPath;
  } catch (e, st) {
    print('[Assimp] Isolate conversion error: $e\n$st');
    return null;
  }
}
