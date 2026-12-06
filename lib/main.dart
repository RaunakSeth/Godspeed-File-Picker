// main.dart
import 'dart:convert';
import 'dart:io';
import 'package:assimp/assimp.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:manas3dmodelapp/utils/converter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:o3d/o3d.dart';

import 'fullscreenmodel.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'File Model Viewer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const MyHomePage(),
    );
  }
}

class PickedModel {
  final String name;
  final String path;
  PickedModel({required this.name, required this.path});
  Map<String, dynamic> toJson() => {'name': name, 'path': path};
  static PickedModel fromJson(Map<String, dynamic> json) =>
      PickedModel(name: json['name'], path: json['path']);
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key});
  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  List<PickedModel> _models = [];
  late SharedPreferences _prefs;

  @override
  void initState() {
    super.initState();
    _loadModels();
  }

  Future<void> _loadModels() async {
    _prefs = await SharedPreferences.getInstance();
    final stored = _prefs.getString('pickedModels');
    if (stored != null) {
      final decoded = json.decode(stored) as List;
      _models = decoded
          .map((e) => PickedModel.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    setState(() {});
  }

  Future<void> _saveModels() async {
    final list = _models.map((m) => m.toJson()).toList();
    await _prefs.setString('pickedModels', json.encode(list));
  }

  Future<void> _pickFile() async {
    final res = await FilePicker.platform.pickFiles();
    if (res == null || res.files.single.path == null) return;

    String tempPath = res.files.single.path!;
    String originalName = res.files.single.name;

    // Convert if not GLTF
    final ext = p.extension(originalName).toLowerCase();
    if (ext != '.glb' && ext != '.gltf') {
      final converted = await convertToGLB(tempPath,);
      if (converted == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ext == '.blend'
              ? 'Blender conversion failed. Export this model as GLB and try again.'
              : 'Conversion failed')),
        );
        return;
      }
      tempPath = converted;
      originalName = p.basename(converted);
    }

    final safeName = originalName.replaceAll(RegExp(r"[^\w\d\-\_\. ]"), '_');
    final dir = await getApplicationDocumentsDirectory();
    final modelDir = await dir.createTemp('model-');
    final dest = p.join(modelDir.path, safeName);
    final saved = await File(tempPath).copy(dest);
    if (ext != '.glb' && ext != '.gltf') {
      try { await Directory(p.dirname(tempPath)).delete(recursive: true); } catch (_) {}
    }

    setState(() => _models.add(PickedModel(name: safeName, path: saved.path)));
    await _saveModels();
  }

  Future<void> _rePickAt(int idx) async {
    final res = await FilePicker.platform.pickFiles();
    if (res == null || res.files.single.path == null) return;

    String tempPath = res.files.single.path!;
    String originalName = res.files.single.name;

    final ext = p.extension(originalName).toLowerCase();
    if (ext != '.glb' && ext != '.gltf') {
      final converted = await convertToGLB(tempPath,  );
      if (converted == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ext == '.blend'
              ? 'Blender conversion failed. Export this model as GLB and try again.'
              : 'Conversion failed')),
        );
        return;
      }
      tempPath = converted;
      originalName = p.basename(converted);
    }

    final safeName = originalName.replaceAll(RegExp(r"[^\w\d\-\_\. ]"), '_');
    final dir = await getApplicationDocumentsDirectory();
    final modelDir = await dir.createTemp('model-');
    final dest = p.join(modelDir.path, safeName);
    final saved = await File(tempPath).copy(dest);
    if (ext != '.glb' && ext != '.gltf') {
      try { await Directory(p.dirname(tempPath)).delete(recursive: true); } catch (_) {}
    }

    setState(() => _models[idx] = PickedModel(name: safeName, path: saved.path));
    await _saveModels();
  }


  Future<void> _deleteFile(int idx) async {
    setState(() => _models.removeAt(idx));
    await _saveModels();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CupertinoColors.lightBackgroundGray,
      appBar: AppBar(
        title: Text('Your Assets',
            style: Theme.of(context).textTheme.headlineMedium!
                .copyWith(color: Colors.black)),
      ),
      body: _models.isEmpty
          ? Center(
        child: Text('No files added. Tap +',
            style: Theme.of(context).textTheme.bodyLarge),
      )
          : ListView.builder(
          padding: const EdgeInsets.all(20),
          itemCount: _models.length,
          itemBuilder: (_, i) {
            final m = _models[i];
            final exists = File(m.path).existsSync();
            return Card(
              margin: const EdgeInsets.only(bottom: 20),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              elevation: 6,
              child: SizedBox(
                height: 300,
                child: exists ? _modelCard(m, i) : _missingCard(i),
              ),
            );
          }),
      floatingActionButton: FloatingActionButton(
        onPressed: _pickFile,
        backgroundColor: Colors.deepPurple,
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _modelCard(PickedModel model, int idx) {
    final ext = p.extension(model.path).toLowerCase();
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => FullScreenModel(
            path: model.path,
            name: model.name,
          ),
        ),
      ),
      child: Row(children: [
        Expanded(
          child: ClipRRect(
            borderRadius:
            const BorderRadius.horizontal(left: Radius.circular(16)),
            child:O3D.network(
              key: ValueKey(model.path),
              src: Uri.file(model.path).toString(),
              alt: model.name,
              ar: true,
              autoRotate: true,
              cameraControls: true,
              backgroundColor: const Color(0xFFEEEEEE),
            )
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(model.name,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
                ElevatedButton.icon(
                    onPressed: () => _rePickAt(idx),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Re-import',
                        style: TextStyle(fontSize: 12))),
                ElevatedButton.icon(
                    onPressed: () => _deleteFile(idx),
                    icon: const Icon(Icons.delete),
                    label: const Text('Delete',
                        style: TextStyle(fontSize: 12))),
              ],
            ),
          ),
        )
      ]),
    );
  }

  Widget _missingCard(int idx) => Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.error_outline, size: 48, color: Colors.red),
        const SizedBox(height: 16),
        const Text('File not found'),
        const SizedBox(height: 16),
        ElevatedButton(onPressed: () => _rePickAt(idx), child: const Text('Locate'))
      ]));
}