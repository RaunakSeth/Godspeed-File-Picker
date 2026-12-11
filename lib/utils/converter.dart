import 'package:flutter/services.dart';

const _worker = MethodChannel('godspeed/blender_worker');

/// All Assimp conversions run outside the Android UI process.
Future<void> convertToGlb(String input, String output) async {
  await _worker.invokeMethod<String>('convert', {
    'input': input,
    'output': output,
  });
}
