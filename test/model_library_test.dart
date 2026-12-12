import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:manas3dmodelapp/models/gltf.dart';
import 'package:manas3dmodelapp/models/library.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory folder;
  late Directory inputs;
  late Directory documents;
  late SharedPreferences preferences;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    folder = await Directory.systemTemp.createTemp('godspeed-test-');
    inputs = await Directory(p.join(folder.path, 'inputs')).create();
    documents = await Directory(p.join(folder.path, 'documents')).create();
  });

  tearDown(() => folder.delete(recursive: true));

  Future<ModelInput> write(String name, String content) async {
    final file = await File(p.join(inputs.path, name)).writeAsString(content);
    return ModelInput(name, file.path);
  }

  ModelLibrary library({Future<void> Function(String, String)? convert}) =>
      ModelLibrary(
        documents,
        preferences,
        convert ??
            (_, _) async {
              fail('Native conversion should not run on glTF input.');
            },
      );

  test('preserves legacy library entries and persists asset names', () async {
    final path = p.join(documents.path, 'My old model.glb');
    await preferences.setString(
      'pickedModels',
      jsonEncode([
        {'name': 'My old model.glb', 'path': path},
      ]),
    );
    final store = library();
    final original = store.load().single;
    expect(original.path, path);
    await store.save([original.renamed('Renamed.glb')]);
    expect(store.load().single.exportName, 'Renamed.glb');
  });

  test(
    'embeds glTF textures and buffers and caches by companion content',
    () async {
      final primary = await write(
        'example.glTF',
        jsonEncode({
          'asset': {'version': '2.0'},
          'buffers': [
            {'uri': 'geometry/triangle.bin', 'byteLength': 4},
          ],
          'images': [
            {'uri': 'textures/green%20color.png'},
          ],
          'materials': [
            {'name': 'green'},
          ],
          'animations': [
            {'name': 'spin'},
          ],
        }),
      );
      final buffer = await write('triangle.bin', 'mesh');
      final image = await write('green color.png', 'image');
      final store = library();
      final first = await store.import(primary, [primary, buffer, image]);
      final model = await readGltf(File(first.asset.path));
      final references = gltfResources(model).toList();
      expect(
        Uri.parse(references[0]['uri'] as String).data!.contentAsBytes(),
        'mesh'.codeUnits,
      );
      expect(
        Uri.parse(references[1]['uri'] as String).data!.mimeType,
        'image/png',
      );
      expect(model['materials'][0]['name'], 'green');
      expect(model['animations'][0]['name'], 'spin');
      expect(first.cacheHit, false);
      final repeat = await store.import(primary, [image, buffer, primary]);
      expect(repeat.cacheHit, true);
      expect(repeat.asset.path, first.asset.path);
      await write(image.name, 'different image');
      final changed = await store.import(primary, [primary, buffer, image]);
      expect(changed.cacheHit, false);
      expect(changed.asset.path, isNot(first.asset.path));
      await store.removeUnreferenced(first.asset, [repeat.asset]);
      expect(await File(first.asset.path).exists(), isTrue);
      await store.removeUnreferenced(first.asset, [changed.asset]);
      expect(await File(first.asset.path).exists(), isFalse);
    },
  );

  test('accepts valid GLB and rejects invalid binary lengths', () async {
    final input = File(p.join(inputs.path, 'payload.glb'));
    await _writeGlb(input);
    final asset = (await library().import(
      ModelInput('payload.glb', input.path),
      [],
    )).asset;
    expect(await File(asset.path).readAsBytes(), await input.readAsBytes());
    await _writeGlb(input, declaredBinarySize: 8);
    await expectLater(
      library().import(ModelInput('payload.glb', input.path), []),
      throwsFormatException,
    );
  });

  test('keeps a failed conversion out of the cache and allows retry', () async {
    final obj = await write('source.obj', 'v 0 0 0');
    final material = await write('materials.mtl', 'newmtl Green');
    var calls = 0;
    final store = library(
      convert: (input, output) async {
        calls++;
        final sibling = File(p.join(p.dirname(input), material.name));
        expect(await sibling.readAsString(), 'newmtl Green');
        if (calls == 1) {
          await File(output).writeAsString('partial');
          throw const FileSystemException('Native failure.');
        }
        await _writeGlb(File(output));
      },
    );
    await expectLater(
      store.import(obj, [obj, material]),
      throwsA(isA<FileSystemException>()),
    );
    final cache = Directory(p.join(documents.path, 'model-cache'));
    expect(await cache.list().toList(), isEmpty);
    final imported = await store.import(obj, [obj, material]);
    expect(imported.asset.exportName, 'source.glb');
    expect((await store.import(obj, [obj, material])).cacheHit, true);
    expect(calls, 2);
  });

  test('imports a converted FBX with missing and supplied textures', () async {
    final fbx = await write('textured.fbx', 'source');
    final texture = File(p.join(inputs.path, 'normal.JPG'));
    await texture.writeAsBytes([255, 216, 255, 217]);
    final input = ModelInput('normal.JPG', texture.path);
    final store = library(
      convert: (_, output) => _writeGlb(
        File(output),
        extra: {
          'images': [
            {'uri': r'textures\missing.jpg'},
            {'uri': r'C:\textures\normal.jpg'},
          ],
          'textures': [
            {'source': 0},
            {'source': 1},
          ],
          'materials': [
            {
              'pbrMetallicRoughness': {
                'baseColorTexture': {'index': 0},
              },
              'normalTexture': {'index': 1},
            },
          ],
          'skins': [
            {
              'joints': [0],
            },
          ],
        },
      ),
    );
    final imported = await store.import(fbx, [fbx, input]);
    final file = File(imported.asset.path);
    final model = await readGltf(file);
    requireEmbeddedResources(model);
    expect(imported.missingTextures, ['missing.jpg']);
    expect(model['images'], hasLength(1));
    expect(model['textures'], [
      {'source': 0},
    ]);
    expect(model['materials'][0]['normalTexture'], {'index': 0});
    expect(model['materials'][0]['pbrMetallicRoughness'], isEmpty);
    expect(model['skins'], hasLength(1));
    expect((await file.readAsBytes()).sublist(file.lengthSync() - 4), [
      0,
      0,
      0,
      0,
    ]);
    final cached = await store.import(fbx, [input, fbx]);
    expect(cached.cacheHit, true);
    expect(cached.missingTextures, ['missing.jpg']);
    final untextured = await store.import(fbx, []);
    final untexturedJson = await readGltf(File(untextured.asset.path));
    expect(untexturedJson['images'], isNull);
    expect(untexturedJson['textures'], isNull);
    expect(untextured.missingTextures, ['missing.jpg', 'normal.jpg']);
  });

  test('gives a file-specific error for a missing glTF companion', () async {
    final model = await write(
      'missing.gltf',
      jsonEncode({
        'asset': {'version': '2.0'},
        'buffers': [
          {'uri': 'geometry.bin', 'byteLength': 4},
        ],
      }),
    );
    await expectLater(
      library().import(model, []),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('geometry.bin'),
        ),
      ),
    );
  });
}

Future<void> _writeGlb(
  File file, {
  int declaredBinarySize = 4,
  Map<String, dynamic> extra = const {},
}) async {
  var model = jsonEncode({
    'asset': {'version': '2.0'},
    'buffers': [
      {'byteLength': 4},
    ],
    ...extra,
  });
  model = model.padRight((model.length + 3) ~/ 4 * 4);
  final header = ByteData(20)
    ..setUint32(0, 0x46546c67, Endian.little)
    ..setUint32(4, 2, Endian.little)
    ..setUint32(8, 20 + model.length + 12, Endian.little)
    ..setUint32(12, model.length, Endian.little)
    ..setUint32(16, 0x4e4f534a, Endian.little);
  final binary = ByteData(12)
    ..setUint32(0, declaredBinarySize, Endian.little)
    ..setUint32(4, 0x004e4942, Endian.little);
  await file.writeAsBytes([
    ...header.buffer.asUint8List(),
    ...ascii.encode(model),
    ...binary.buffer.asUint8List(),
  ]);
}
