import 'package:flutter/material.dart';
import 'package:o3d/o3d.dart';
import 'package:flutter_3d_controller/flutter_3d_controller.dart';

class FullScreenModel extends StatefulWidget {
  final String path;
  final String name;

  const FullScreenModel({super.key, required this.path, required this.name});

  @override
  State<FullScreenModel> createState() => _FullScreenModelState();
}

class _FullScreenModelState extends State<FullScreenModel> {
  late final Flutter3DController _controller;

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      backgroundColor: Colors.grey[100],
      body: Center(
        child: O3D.network(
          src: Uri.file(widget.path).toString(),
          alt: widget.name,
          ar: true,
          autoRotate: true,
          cameraControls: true,
        )
      ),
    );
  }
}
