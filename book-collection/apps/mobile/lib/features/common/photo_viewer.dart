import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';

class PhotoSource {
  const PhotoSource({this.bytes, this.path});
  final Uint8List? bytes;
  final String? path;

  bool get available => (bytes != null && bytes!.isNotEmpty) || (path != null && path!.isNotEmpty);
}

Future<void> showPhotoViewer(
  BuildContext context, {
  required String title,
  PhotoSource? before,
  required PhotoSource after,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => PhotoViewerPage(title: title, before: before, after: after),
    ),
  );
}

class PhotoViewerPage extends StatefulWidget {
  const PhotoViewerPage({super.key, required this.title, this.before, required this.after});
  final String title;
  final PhotoSource? before;
  final PhotoSource after;

  @override
  State<PhotoViewerPage> createState() => _PhotoViewerPageState();
}

class _PhotoViewerPageState extends State<PhotoViewerPage> {
  late bool _showAfter;

  bool get _hasBefore => widget.before?.available == true;

  @override
  void initState() {
    super.initState();
    _showAfter = true;
  }

  @override
  Widget build(BuildContext context) {
    final source = _showAfter ? widget.after : widget.before;
    return Scaffold(
      key: const Key('photo-viewer'),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              minScale: 1,
              maxScale: 5,
              child: Center(
                child: source == null || !source.available
                    ? const Text('暂无图片', style: TextStyle(color: Colors.white70))
                    : _image(source),
              ),
            ),
          ),
          if (_hasBefore)
            Container(
              padding: EdgeInsets.fromLTRB(16, 10, 16, 12 + MediaQuery.of(context).padding.bottom),
              color: Colors.black,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _toggle('查看原图', !_showAfter, () => setState(() => _showAfter = false), const Key('viewer-before-toggle')),
                  const SizedBox(width: 12),
                  _toggle('查看处理后', _showAfter, () => setState(() => _showAfter = true), const Key('viewer-after-toggle')),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _image(PhotoSource source) {
    final bytes = source.bytes;
    if (bytes != null && bytes.isNotEmpty) {
      return Image.memory(
        bytes,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        isAntiAlias: true,
      );
    }
    return Image.file(
      File(source.path!),
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      isAntiAlias: true,
    );
  }

  Widget _toggle(String label, bool active, VoidCallback onTap, Key key) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.white24,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(color: active ? Colors.black : Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
