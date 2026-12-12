import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:o3d/o3d.dart';
import 'package:webview_flutter/webview_flutter.dart';

class FullScreenModel extends StatefulWidget {
  const FullScreenModel({super.key, required this.path, required this.name});

  final String path;
  final String name;

  @override
  State<FullScreenModel> createState() => _FullScreenModelState();
}

class _FullScreenModelState extends State<FullScreenModel> {
  late final _viewer = _prepareViewer();
  HttpServer? _server;

  Future<(String, String)> _prepareViewer() async {
    final script = await rootBundle.loadString('assets/viewer.js');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (!mounted) {
      await server.close(force: true);
      return ('', '');
    }
    _server = server;
    final random = Random.secure();
    final token = List.generate(24, (_) => random.nextInt(256));
    final route = '/${base64UrlEncode(token)}';
    server.listen((request) async {
      final response = request.response;
      try {
        if (request.method != 'GET' || request.uri.path != route) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        final file = File(widget.path);
        if (!await file.exists()) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        response.headers.set('Access-Control-Allow-Origin', '*');
        response.headers.contentType = ContentType.binary;
        response.contentLength = await file.length();
        await response.addStream(file.openRead());
      } on IOException {
        // The browser can close its request when the viewer is dismissed.
      } finally {
        await response.close();
      }
    });
    return (script, 'http://127.0.0.1:${server.port}$route');
  }

  @override
  void dispose() {
    _server?.close(force: true);
    super.dispose();
  }

  WebViewController? _webView;
  List<String> _clips = [];
  List<double> _dimensions = [];
  String? _clip;
  double _position = 0;
  double _duration = 0;
  double? _scrub;
  double _exposure = 1;
  double _shadow = 0.6;
  bool _studio = false;
  bool _playing = false;
  bool _loaded = false;
  bool _failed = false;
  bool _canWireframe = false;
  bool _wireframe = false;
  int _meshes = 0;
  int _triangles = 0;
  int _materials = 0;

  void _receive(JavaScriptMessage message) {
    if (!mounted) return;
    final data = jsonDecode(message.message) as Map<String, dynamic>;
    setState(() {
      switch (data['type']) {
        case 'loaded':
          _clips = (data['clips'] as List).cast<String>();
          _clip = _clips.firstOrNull;
          _dimensions = (data['dimensions'] as List)
              .map((value) => (value as num).toDouble())
              .toList();
          _meshes = data['meshes'] as int;
          _triangles = data['triangles'] as int;
          _materials = data['materials'] as int;
          _canWireframe = data['wireframe'] == true;
          _loaded = true;
        case 'playback':
          _duration = (data['duration'] as num).toDouble();
          _position = (data['time'] as num).toDouble().clamp(0, _duration);
          _playing = data['playing'] == true;
        case 'error':
          _failed = true;
      }
    });
  }

  Future<void> _send(String action, [List<Object> arguments = const []]) async {
    final controller = _webView;
    if (!_loaded || controller == null) return;
    try {
      final parameters = arguments.map(jsonEncode).join(', ');
      await controller.runJavaScript(
        'window.godspeedViewer.$action($parameters)',
      );
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The viewer could not apply that change.'),
          ),
        );
      }
    }
  }

  void _inspect() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Model inspection')),
            ListTile(
              title: const Text('Size in model units'),
              subtitle: Text(
                _dimensions
                    .map((value) => value.toStringAsPrecision(4))
                    .join(' × '),
              ),
            ),
            ListTile(title: const Text('Meshes'), trailing: Text('$_meshes')),
            ListTile(
              title: const Text('Triangles'),
              trailing: Text('$_triangles'),
            ),
            ListTile(
              title: const Text('Materials'),
              trailing: Text('$_materials'),
            ),
            ListTile(
              title: const Text('Animation clips'),
              trailing: Text('${_clips.length}'),
            ),
          ],
        ),
      ),
    );
  }

  void _lighting() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          void update() {
            refresh(() {});
            _send('lighting', [_exposure, _shadow, _studio]);
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Lighting',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  SwitchListTile(
                    title: const Text('Studio environment'),
                    contentPadding: EdgeInsets.zero,
                    value: _studio,
                    onChanged: (value) {
                      _studio = value;
                      update();
                    },
                  ),
                  Text('Exposure ${_exposure.toStringAsFixed(1)}'),
                  Slider(
                    value: _exposure,
                    min: 0.1,
                    max: 2.5,
                    divisions: 24,
                    onChanged: (value) {
                      _exposure = value;
                      update();
                    },
                  ),
                  Text('Shadow intensity ${_shadow.toStringAsFixed(1)}'),
                  Slider(
                    value: _shadow,
                    divisions: 10,
                    onChanged: (value) {
                      _shadow = value;
                      update();
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name),
        actions: [
          IconButton(
            tooltip: 'Reset camera',
            icon: const Icon(Icons.center_focus_strong),
            onPressed: _loaded ? () => _send('reset') : null,
          ),
          IconButton(
            tooltip: 'Lighting',
            icon: const Icon(Icons.light_mode_outlined),
            onPressed: _loaded ? _lighting : null,
          ),
          IconButton(
            tooltip: 'Wireframe',
            isSelected: _wireframe,
            icon: const Icon(Icons.grid_4x4_outlined),
            selectedIcon: const Icon(Icons.grid_4x4),
            onPressed: _canWireframe
                ? () {
                    setState(() => _wireframe = !_wireframe);
                    _send('wireframe', [_wireframe]);
                  }
                : null,
          ),
          IconButton(
            tooltip: 'Model inspection',
            icon: const Icon(Icons.info_outline),
            onPressed: _loaded ? _inspect : null,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: FutureBuilder<(String, String)>(
                future: _viewer,
                builder: (context, snapshot) {
                  if (_failed || snapshot.hasError) {
                    return const Center(
                      child: Text('This model could not be displayed.'),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return O3D.network(
                    src: snapshot.requireData.$2,
                    alt: widget.name,
                    ar: Platform.isAndroid,
                    cameraControls: true,
                    animationCrossfadeDuration: 0,
                    exposure: 1,
                    shadowIntensity: 0.6,
                    backgroundColor: colors.surfaceContainer,
                    relatedJs: snapshot.requireData.$1,
                    onWebViewCreated: (controller) => _webView = controller,
                    javascriptChannels: {
                      JavascriptChannel(
                        'GodspeedViewer',
                        onMessageReceived: _receive,
                      ),
                    },
                  );
                },
              ),
            ),
            if (_clips.isNotEmpty && !_failed) _timeline(),
          ],
        ),
      ),
    );
  }

  Widget _timeline() {
    final position = _scrub ?? _position;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          children: [
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: _playing ? 'Pause' : 'Play',
                  icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                  onPressed: _duration > 0 ? () => _send('toggle') : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: _clip,
                    items: _clips
                        .map(
                          (clip) => DropdownMenuItem(
                            value: clip,
                            child: Text(
                              clip.isEmpty ? 'Unnamed clip' : clip,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (clip) {
                      if (clip == null) return;
                      setState(() {
                        _clip = clip;
                        _position = 0;
                      });
                      _send('select', [clip]);
                    },
                  ),
                ),
              ],
            ),
            Slider(
              value: position.clamp(0, _duration),
              max: _duration > 0 ? _duration : 1,
              semanticFormatterCallback: (value) =>
                  '${value.toStringAsFixed(2)} seconds',
              onChanged: _duration > 0
                  ? (value) {
                      setState(() => _scrub = value);
                      _send('seek', [value]);
                    }
                  : null,
              onChangeEnd: (_) => setState(() => _scrub = null),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${position.toStringAsFixed(2)} / ${_duration.toStringAsFixed(2)} s',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
