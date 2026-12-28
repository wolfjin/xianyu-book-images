import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/models.dart';

/// 手动修正单张处理图：旋转 90°、裁剪、提亮，以及从套装中移除。
class PhotoEditPage extends StatefulWidget {
  const PhotoEditPage({super.key, required this.setId, required this.photoId});
  final String setId;
  final String photoId;

  @override
  State<PhotoEditPage> createState() => _PhotoEditPageState();
}

enum _CropHandle { topLeft, topRight, bottomLeft, bottomRight, top, bottom, left, right, move }

class _PhotoEditPageState extends State<PhotoEditPage> {
  int _rotationDelta = 0;
  double _gamma = 1.0;
  bool _cropMode = false;
  Rect _crop = const Rect.fromLTRB(0, 0, 1, 1);
  bool _saving = false;
  _CropHandle? _activeHandle;

  PhotoItem? _findPhoto(AppController controller) {
    final si = controller.sets.indexWhere((s) => s.id == widget.setId);
    if (si < 0) return null;
    for (final p in controller.sets[si].photos) {
      if (p.id == widget.photoId) return p;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final photo = _findPhoto(controller);
    return Scaffold(
      key: const Key('photo-edit-page'),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('编辑图片', style: TextStyle(fontSize: 16)),
      ),
      body: photo == null
          ? const Center(child: Text('图片已不在套装中', style: TextStyle(color: Colors.white70)))
          : Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: LayoutBuilder(builder: (context, constraints) {
                      return Center(child: _buildPreview(photo, constraints));
                    }),
                  ),
                ),
                _buildControls(controller, photo),
              ],
            ),
    );
  }

  Widget _buildPreview(PhotoItem photo, BoxConstraints constraints) {
    final baseW = (photo.width ?? 300).toDouble();
    final baseH = (photo.height ?? 400).toDouble();
    final quarter = ((_rotationDelta ~/ 90) % 4 + 4) % 4;
    final swap = quarter.isOdd;
    final aspect = swap ? baseH / baseW : baseW / baseH;
    final maxW = constraints.maxWidth;
    final maxH = constraints.maxHeight;
    var dispW = maxW;
    var dispH = dispW / aspect;
    if (dispH > maxH) {
      dispH = maxH;
      dispW = dispH * aspect;
    }
    final image = _buildImage(photo);
    final bright = _gamma.clamp(0.5, 2.5);
    final colorFilter = ColorFilter.matrix(<double>[
      bright, 0, 0, 0, 0,
      0, bright, 0, 0, 0,
      0, 0, bright, 0, 0,
      0, 0, 0, 1, 0,
    ]);
    final preview = SizedBox(
      width: dispW,
      height: dispH,
      child: RotatedBox(
        quarterTurns: quarter,
        child: ColorFiltered(
          colorFilter: colorFilter,
          child: Image(
            image: image,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.high,
            isAntiAlias: true,
            errorBuilder: (_, _, _) => const Center(
              child: Text('图片不可用', style: TextStyle(color: Colors.white70)),
            ),
          ),
        ),
      ),
    );
    if (!_cropMode) return preview;
    return SizedBox(
      width: dispW,
      height: dispH,
      child: GestureDetector(
        key: const Key('photo-crop-area'),
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _onPanStart(d.localPosition, dispW, dispH),
        onPanUpdate: (d) => _onPanUpdate(d.delta, dispW, dispH),
        onPanEnd: (_) => _activeHandle = null,
        onPanCancel: () => _activeHandle = null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            preview,
            CustomPaint(painter: _CropPainter(_crop)),
          ],
        ),
      ),
    );
  }

  ImageProvider _buildImage(PhotoItem photo) {
    final bytes = photo.processedBytes;
    if (bytes != null && bytes.isNotEmpty) return MemoryImage(bytes);
    final path = photo.processedPath ?? photo.path;
    if (path.isNotEmpty) return FileImage(File(path));
    return MemoryImage(photo.bytes ?? Uint8List(0));
  }

  void _onPanStart(Offset pos, double w, double h) {
    final nx = (pos.dx / w).clamp(0.0, 1.0);
    final ny = (pos.dy / h).clamp(0.0, 1.0);
    const threshold = 0.16;
    final corners = <_CropHandle, Offset>{
      _CropHandle.topLeft: _crop.topLeft,
      _CropHandle.topRight: _crop.topRight,
      _CropHandle.bottomLeft: _crop.bottomLeft,
      _CropHandle.bottomRight: _crop.bottomRight,
    };
    _CropHandle? best;
    var bestDist = double.infinity;
    corners.forEach((handle, point) {
      final dist = math.sqrt(math.pow(point.dx - nx, 2) + math.pow(point.dy - ny, 2));
      if (dist < bestDist) {
        bestDist = dist;
        best = handle;
      }
    });
    if (bestDist <= threshold) {
      _activeHandle = best;
      return;
    }
    // 四条边：靠近哪条边就拖动哪条边（角的优先级更高）
    final edges = <_CropHandle, double>{
      _CropHandle.left: (nx - _crop.left).abs(),
      _CropHandle.right: (nx - _crop.right).abs(),
      _CropHandle.top: (ny - _crop.top).abs(),
      _CropHandle.bottom: (ny - _crop.bottom).abs(),
    };
    _CropHandle? bestEdge;
    var bestEdgeDist = double.infinity;
    edges.forEach((handle, dist) {
      final within = switch (handle) {
        _CropHandle.left || _CropHandle.right => ny >= _crop.top - threshold && ny <= _crop.bottom + threshold,
        _CropHandle.top || _CropHandle.bottom => nx >= _crop.left - threshold && nx <= _crop.right + threshold,
        _ => false,
      };
      if (within && dist < bestEdgeDist) {
        bestEdgeDist = dist;
        bestEdge = handle;
      }
    });
    if (bestEdgeDist <= threshold) {
      _activeHandle = bestEdge;
    } else if (_crop.contains(Offset(nx, ny))) {
      _activeHandle = _CropHandle.move;
    } else {
      _activeHandle = best ?? bestEdge;
    }
  }

  void _onPanUpdate(Offset delta, double w, double h) {
    final handle = _activeHandle;
    if (handle == null) return;
    final dx = delta.dx / w;
    final dy = delta.dy / h;
    const minSize = 0.08;
    var rect = _crop;
    switch (handle) {
      case _CropHandle.topLeft:
        rect = Rect.fromLTRB(
          (rect.left + dx).clamp(0.0, rect.right - minSize),
          (rect.top + dy).clamp(0.0, rect.bottom - minSize),
          rect.right,
          rect.bottom,
        );
        break;
      case _CropHandle.topRight:
        rect = Rect.fromLTRB(
          rect.left,
          (rect.top + dy).clamp(0.0, rect.bottom - minSize),
          (rect.right + dx).clamp(rect.left + minSize, 1.0),
          rect.bottom,
        );
        break;
      case _CropHandle.bottomLeft:
        rect = Rect.fromLTRB(
          (rect.left + dx).clamp(0.0, rect.right - minSize),
          rect.top,
          rect.right,
          (rect.bottom + dy).clamp(rect.top + minSize, 1.0),
        );
        break;
      case _CropHandle.bottomRight:
        rect = Rect.fromLTRB(
          rect.left,
          rect.top,
          (rect.right + dx).clamp(rect.left + minSize, 1.0),
          (rect.bottom + dy).clamp(rect.top + minSize, 1.0),
        );
        break;
      case _CropHandle.top:
        rect = Rect.fromLTRB(
          rect.left,
          (rect.top + dy).clamp(0.0, rect.bottom - minSize),
          rect.right,
          rect.bottom,
        );
        break;
      case _CropHandle.bottom:
        rect = Rect.fromLTRB(
          rect.left,
          rect.top,
          rect.right,
          (rect.bottom + dy).clamp(rect.top + minSize, 1.0),
        );
        break;
      case _CropHandle.left:
        rect = Rect.fromLTRB(
          (rect.left + dx).clamp(0.0, rect.right - minSize),
          rect.top,
          rect.right,
          rect.bottom,
        );
        break;
      case _CropHandle.right:
        rect = Rect.fromLTRB(
          rect.left,
          rect.top,
          (rect.right + dx).clamp(rect.left + minSize, 1.0),
          rect.bottom,
        );
        break;
      case _CropHandle.move:
        final width = rect.width;
        final height = rect.height;
        final nl = (rect.left + dx).clamp(0.0, 1.0 - width);
        final nt = (rect.top + dy).clamp(0.0, 1.0 - height);
        rect = Rect.fromLTWH(nl, nt, width, height);
        break;
    }
    setState(() => _crop = rect);
  }

  Widget _buildControls(AppController controller, PhotoItem photo) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottom),
      decoration: const BoxDecoration(
        color: Color(0xFF141414),
        border: Border(top: BorderSide(color: Colors.white12, width: 0.6)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: _actionButton(
                  key: const Key('photo-rotate-left-btn'),
                  icon: Icons.rotate_left,
                  label: '向左旋转',
                  onTap: _saving ? null : () => _rotate(-90),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _actionButton(
                  key: const Key('photo-rotate-right-btn'),
                  icon: Icons.rotate_right,
                  label: '向右旋转',
                  onTap: _saving ? null : () => _rotate(90),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _actionButton(
                  key: const Key('photo-crop-toggle-btn'),
                  icon: _cropMode ? Icons.check : Icons.crop,
                  label: _cropMode ? '完成裁剪' : '裁剪',
                  active: _cropMode,
                  onTap: _saving ? null : () => setState(() => _cropMode = !_cropMode),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _actionButton(
                  key: const Key('photo-crop-reset-btn'),
                  icon: Icons.crop_free,
                  label: '重置裁剪',
                  onTap: _saving ? null : () => setState(() => _crop = const Rect.fromLTRB(0, 0, 1, 1)),
                ),
              ),
            ],
          ),
          if (_cropMode)
            const Padding(
              padding: EdgeInsets.only(top: 8, bottom: 2),
              child: Text(
                '拖动四角或四条边调整裁剪范围，拖动中间可移动',
                style: TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.only(left: 12, right: 8),
            decoration: BoxDecoration(
              color: Colors.white10,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.wb_sunny_outlined, color: Colors.white70, size: 18),
                const SizedBox(width: 4),
                const Text('提亮', style: TextStyle(color: Colors.white70, fontSize: 12)),
                Expanded(
                  child: Slider(
                    key: const Key('photo-gamma-slider'),
                    value: _gamma.clamp(0.6, 2.0),
                    min: 0.6,
                    max: 2.0,
                    divisions: 28,
                    activeColor: Colors.white,
                    inactiveColor: Colors.white24,
                    onChanged: _saving ? null : (v) => setState(() => _gamma = v),
                  ),
                ),
                SizedBox(
                  width: 34,
                  child: Text(
                    _gamma.toStringAsFixed(2),
                    textAlign: TextAlign.right,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              key: const Key('photo-edit-save-btn'),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                disabledBackgroundColor: Colors.white24,
                disabledForegroundColor: Colors.white54,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: _saving ? null : () => _save(controller),
              child: Text(
                _saving ? '保存中…' : '保存修改',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionButton({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool active = false,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        height: 54,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.white12,
          borderRadius: BorderRadius.circular(12),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: active ? Colors.black : Colors.white),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(color: active ? Colors.black : Colors.white, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _rotate(int delta) {
    setState(() {
      _rotationDelta += delta;
      _crop = const Rect.fromLTRB(0, 0, 1, 1);
    });
  }

  Future<void> _save(AppController controller) async {
    setState(() => _saving = true);
    final err = await controller.editPhoto(
      setId: widget.setId,
      photoId: widget.photoId,
      rotationDeltaDeg: _rotationDelta,
      cropLeft: _crop.left,
      cropTop: _crop.top,
      cropRight: _crop.right,
      cropBottom: _crop.bottom,
      gamma: _gamma,
    );
    if (!mounted) return;
    if (err != null) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    Navigator.of(context).pop();
  }


}

class _CropPainter extends CustomPainter {
  _CropPainter(this.crop);
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTRB(
      crop.left * size.width,
      crop.top * size.height,
      crop.right * size.width,
      crop.bottom * size.height,
    );
    final shade = Paint()..color = Colors.black.withValues(alpha: 0.55);
    canvas.drawRect(Rect.fromLTRB(0, 0, size.width, rect.top), shade);
    canvas.drawRect(Rect.fromLTRB(0, rect.bottom, size.width, size.height), shade);
    canvas.drawRect(Rect.fromLTRB(0, rect.top, rect.left, rect.bottom), shade);
    canvas.drawRect(Rect.fromLTRB(rect.right, rect.top, size.width, rect.bottom), shade);

    final border = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(rect, border);

    final handle = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    const r = 5.0;
    for (final p in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
      canvas.drawCircle(p, r, handle);
    }
    final midHandle = Paint()
      ..color = Colors.white
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const edgeLen = 14.0;
    canvas.drawLine(rect.centerLeft - const Offset(0, edgeLen / 2), rect.centerLeft + const Offset(0, edgeLen / 2), midHandle);
    canvas.drawLine(rect.centerRight - const Offset(0, edgeLen / 2), rect.centerRight + const Offset(0, edgeLen / 2), midHandle);
    canvas.drawLine(rect.topCenter - const Offset(edgeLen / 2, 0), rect.topCenter + const Offset(edgeLen / 2, 0), midHandle);
    canvas.drawLine(rect.bottomCenter - const Offset(edgeLen / 2, 0), rect.bottomCenter + const Offset(edgeLen / 2, 0), midHandle);
  }

  @override
  bool shouldRepaint(covariant _CropPainter oldDelegate) => oldDelegate.crop != crop;
}
