import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fullscreenmodel.dart';
import 'models/library.dart';
import 'utils/converter.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GodspeedApp());
}

class GodspeedApp extends StatelessWidget {
  const GodspeedApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Godspeed File Picker',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF81E1BF),
        brightness: Brightness.dark,
      ),
    ),
    home: const AssetLibrary(),
  );
}

class AssetLibrary extends StatefulWidget {
  const AssetLibrary({super.key});

  @override
  State<AssetLibrary> createState() => _AssetLibraryState();
}

enum _AssetAction { rename, replace, export, share, delete }

class _AssetLibraryState extends State<AssetLibrary> {
  static const _files = MethodChannel('godspeed/model_files');
  ModelLibrary? _library;
  List<ModelAsset> _assets = [];
  String _query = '';
  String? _loadingError;
  bool _busy = false;
  bool _incomingPending = true;
  bool get _hasModelFiles => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    if (_hasModelFiles) {
      _files.setMethodCallHandler((call) async {
        if (call.method == 'incomingAvailable') {
          _incomingPending = true;
          unawaited(_drainIncoming());
        }
      });
    }
    _load();
  }

  @override
  void dispose() {
    if (_hasModelFiles) _files.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final library = ModelLibrary(
        await getApplicationDocumentsDirectory(),
        await SharedPreferences.getInstance(),
        convertToGlb,
      );
      final assets = library.load();
      if (!mounted) return;
      setState(() {
        _assets = assets;
        _library = library;
        _loadingError = null;
      });
      unawaited(_drainIncoming());
    } catch (error) {
      if (mounted)
        setState(() => _loadingError = 'Could not open the library.');
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!mounted || _busy || _library == null) return;
    setState(() => _busy = true);
    try {
      await _perform(action);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        unawaited(_drainIncoming());
      }
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    try {
      await action();
    } on FormatException catch (error) {
      _message(error.message);
    } on PlatformException catch (error) {
      _message(error.message ?? 'Android could not complete the request.');
    } on FileSystemException catch (error) {
      _message(error.message);
    } catch (error) {
      debugPrint('Asset operation failed: $error');
      _message('Could not complete the asset operation.');
    }
  }

  Future<void> _drainIncoming() async {
    if (!_hasModelFiles || !_incomingPending) return;
    await _run(() async {
      _incomingPending = false;
      final incoming = await _files.invokeListMethod<Map>('takeIncoming') ?? [];
      for (final batch in incoming) {
        await _perform(() async {
          try {
            final error = batch['error'] as String?;
            if (error != null) {
              _message(error);
              return;
            }
            if (!mounted) return;
            final inputs = (batch['files'] as List)
                .cast<Map>()
                .map(
                  (entry) => ModelInput(
                    entry['name'] as String,
                    entry['path'] as String,
                  ),
                )
                .toList();
            await _import(inputs);
          } finally {
            final directory = batch['directory'] as String?;
            if (directory != null && await Directory(directory).exists()) {
              await Directory(directory).delete(recursive: true);
            }
          }
        });
      }
    });
  }

  Future<void> _save(List<ModelAsset> next) async {
    await _library!.save(next);
    if (mounted) setState(() => _assets = next);
  }

  Future<void> _pick([ModelAsset? old]) => _run(() async {
    final picked = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (picked == null || !mounted) return;
    final files = picked.files
        .where((file) => file.path != null)
        .map((file) => ModelInput(file.name, file.path!))
        .toList();
    await _import(files, old);
  });

  Future<void> _import(List<ModelInput> files, [ModelAsset? old]) async {
    if (files.isEmpty) {
      throw const FormatException('Select a 3D model and any companion files.');
    }
    final known = files
        .where(
          (file) =>
              modelExtensions.contains(p.extension(file.name).toLowerCase()),
        )
        .toList();
    final models = known.isEmpty ? files : known;
    final primary = models.length == 1
        ? models.first
        : await showDialog<ModelInput>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('Choose the primary model'),
              children: [
                for (final model in models)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, model),
                    child: Text(model.name),
                  ),
              ],
            ),
          );
    if (primary == null || !mounted) return;
    final elapsed = Stopwatch()..start();
    final ImportResult result;
    try {
      result = await _library!.import(primary, files);
    } on PlatformException catch (error) {
      if (p.extension(primary.name).toLowerCase() != '.blend') rethrow;
      throw FormatException(
        '${error.message ?? 'Blender conversion failed.'} '
        'Export the scene as GLB in Blender and try again.',
      );
    }
    final next = [..._assets];
    if (old == null) {
      next.insert(0, result.asset);
    } else {
      next[next.indexOf(old)] = result.asset;
    }
    try {
      await _save(next);
    } catch (_) {
      if (!result.cacheHit) {
        await _library!.removeUnreferenced(result.asset, _assets);
      }
      rethrow;
    }
    debugPrint(
      'Godspeed import: format=${result.asset.sourceFormat} '
      'cache=${result.cacheHit ? 'hit' : 'miss'} ms=${elapsed.elapsedMilliseconds}',
    );
    if (old != null) await _library!.removeUnreferenced(old, next);
    _message(
      result.missingTextures.isNotEmpty
          ? 'Model imported. Missing textures: ${result.missingTextures.join(', ')}'
          : result.cacheHit
          ? 'Imported using the saved conversion.'
          : 'Model imported.',
    );
  }

  Future<void> _rename(ModelAsset asset) async {
    final ext = p.extension(asset.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) {
        var value = p.basenameWithoutExtension(asset.name);
        return AlertDialog(
          title: const Text('Rename model'),
          content: TextFormField(
            initialValue: value,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Name'),
            onChanged: (text) => value = text,
            onFieldSubmitted: (text) => Navigator.pop(context, text),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, value),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    if (name == null || name.trim().isEmpty) return;
    final trimmed = name.trim();
    if (trimmed == '.' ||
        trimmed == '..' ||
        trimmed.contains(RegExp(r'[/\\]'))) {
      throw const FormatException('Enter a file name without path separators.');
    }
    await _save(
      _assets
          .map((item) => item == asset ? item.renamed('$trimmed$ext') : item)
          .toList(),
    );
  }

  Future<void> _delete(ModelAsset asset) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove model?'),
        content: Text(asset.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final next = _assets.where((item) => item != asset).toList();
    await _save(next);
    await _library!.removeUnreferenced(asset, next);
  }

  Future<void> _action(_AssetAction action, ModelAsset asset) async {
    if (action == _AssetAction.replace) {
      await _pick(asset);
      return;
    }
    await _run(() async {
      switch (action) {
        case _AssetAction.rename:
          await _rename(asset);
        case _AssetAction.delete:
          await _delete(asset);
        case _AssetAction.export:
        case _AssetAction.share:
          final saved = await _files.invokeMethod<bool>(action.name, {
            'path': asset.path,
            'name': asset.exportName,
          });
          if (saved == true && action == _AssetAction.export)
            _message('Model exported.');
        case _AssetAction.replace:
          break;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final visible = _assets
        .where(
          (asset) => asset.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Godspeed File Picker')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy || _library == null ? null : _pick,
        icon: const Icon(Icons.add),
        label: const Text('Import model'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_loadingError != null)
              Expanded(
                child: Center(
                  child: TextButton(
                    onPressed: _load,
                    child: Text('$_loadingError Tap to retry.'),
                  ),
                ),
              )
            else if (_library == null)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (_assets.isEmpty)
              const Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.view_in_ar_outlined, size: 54),
                      SizedBox(height: 16),
                      Text('No models in your library'),
                      SizedBox(height: 6),
                      Text('Import a 3D model to open it in the viewer.'),
                    ],
                  ),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  decoration: const InputDecoration(
                    labelText: 'Search models',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              Expanded(
                child: visible.isEmpty
                    ? const Center(child: Text('No matching models'))
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                        itemBuilder: (context, index) => _tile(visible[index]),
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemCount: visible.length,
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tile(ModelAsset asset) {
    final exists = File(asset.path).existsSync();
    final format =
        asset.sourceFormat ?? p.extension(asset.path).replaceFirst('.', '');
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(exists ? Icons.view_in_ar_outlined : Icons.link_off),
        title: Text(asset.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(exists ? format.toUpperCase() : 'File missing'),
        onTap: _busy
            ? null
            : () {
                if (!exists) {
                  _pick(asset);
                  return;
                }
                Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (context) =>
                        FullScreenModel(path: asset.path, name: asset.name),
                  ),
                );
              },
        trailing: PopupMenuButton<_AssetAction>(
          tooltip: 'Manage model',
          enabled: !_busy,
          onSelected: (action) => _action(action, asset),
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: _AssetAction.rename,
              child: Text('Rename'),
            ),
            const PopupMenuItem(
              value: _AssetAction.replace,
              child: Text('Re-import'),
            ),
            if (_hasModelFiles && exists) ...[
              const PopupMenuItem(
                value: _AssetAction.export,
                child: Text('Export a copy'),
              ),
              const PopupMenuItem(
                value: _AssetAction.share,
                child: Text('Share'),
              ),
            ],
            const PopupMenuItem(
              value: _AssetAction.delete,
              child: Text('Remove'),
            ),
          ],
        ),
      ),
    );
  }
}
