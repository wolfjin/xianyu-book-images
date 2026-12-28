import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/models.dart';
import 'photo_edit_page.dart';

/// 查看一套/一批照片的图库：左右滑动切换，底部可切换查看原图 / 处理后，支持双指缩放。
class PhotoGalleryPage extends StatefulWidget {
  const PhotoGalleryPage({super.key, required this.title, required this.photos, this.initialIndex = 0, this.setId});
  final String title;
  final List<PhotoItem> photos;
  final int initialIndex;

  /// 传入套装 ID 时展示该套装的实时图片，并允许手动编辑/移除。
  final String? setId;

  @override
  State<PhotoGalleryPage> createState() => _PhotoGalleryPageState();
}

class _PhotoGalleryPageState extends State<PhotoGalleryPage> {
  late PageController _pageController;
  late int _index;
  int _pageEpoch = 0;
  bool _showAfter = true;
  bool _savingAll = false;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.photos.isEmpty ? 0 : widget.photos.length - 1);
    _pageController = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppController? controller;
    var photos = widget.photos;
    if (widget.setId != null) {
      controller = context.watch<AppController>();
      final setIndex = controller.sets.indexWhere((s) => s.id == widget.setId);
      if (setIndex >= 0) photos = controller.sets[setIndex].photos;
    }
    final effectiveIndex = photos.isEmpty ? 0 : _index.clamp(0, photos.length - 1);
    final current = photos.isEmpty ? null : photos[effectiveIndex];
    return Scaffold(
      key: const Key('photo-gallery'),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          '${widget.title}（${photos.isEmpty ? 0 : effectiveIndex + 1}/${photos.length}）',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: photos.isEmpty
                ? const Center(child: Text('暂无图片', style: TextStyle(color: Colors.white70)))
                : PageView.builder(
                    key: ValueKey('gallery-pageview-$_pageEpoch'),
                    controller: _pageController,
                    itemCount: photos.length,
                    onPageChanged: (i) => setState(() => _index = i),
                    itemBuilder: (_, i) {
                      final p = photos[i];
                      return InteractiveViewer(
                        minScale: 1,
                        maxScale: 5,
                        child: Center(child: _image(p)),
                      );
                    },
                  ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(14, 8, 14, 10 + MediaQuery.of(context).padding.bottom),
            decoration: const BoxDecoration(
              color: Colors.black,
              border: Border(top: BorderSide(color: Colors.white12, width: 0.6)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (current != null)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${current.name}${current.isIsbnPage ? ' · ISBN 图' : ''}'
                          '${current.width != null && current.height != null ? ' · ${current.width}×${current.height}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white54, fontSize: 11),
                        ),
                      ),
                      if (photos.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            '左右滑动 · ${effectiveIndex + 1}/${photos.length}',
                            style: const TextStyle(color: Colors.white38, fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _toggle('查看原图', !_showAfter, () => setState(() => _showAfter = false), const Key('gallery-before-toggle')),
                      _toggle('查看处理后', _showAfter, () => setState(() => _showAfter = true), const Key('gallery-after-toggle')),
                    ],
                  ),
                ),
                if (widget.setId != null && controller != null && current != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _actionButton(
                          key: const Key('gallery-add-btn'),
                          icon: _adding ? Icons.hourglass_top : Icons.add_photo_alternate_outlined,
                          label: _adding ? '选择中…' : '添加图片',
                          onTap: _adding ? null : () => _addPhotos(controller!),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _actionButton(
                          key: const Key('gallery-edit-btn'),
                          icon: Icons.tune,
                          label: '手动编辑',
                          onTap: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => PhotoEditPage(
                                  setId: widget.setId!,
                                  photoId: current.id,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _actionButton(
                          key: const Key('gallery-save-all-btn'),
                          icon: _savingAll ? Icons.hourglass_top : Icons.download,
                          label: _savingAll ? '保存中…' : '保存整套',
                          onTap: () => _saveAll(controller!),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _actionButton(
                          key: const Key('gallery-remove-btn'),
                          icon: Icons.delete_outline,
                          label: '从套装移除',
                          danger: true,
                          onTap: () => _confirmRemove(context, controller!, current.id),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _image(PhotoItem p) {
    final bytes = _showAfter ? (p.processedBytes ?? p.bytes) : p.bytes;
    final path = _showAfter ? (p.processedBytes != null ? null : (p.processedPath ?? p.path)) : p.path;
    if (bytes != null && bytes.isNotEmpty) {
      return Image.memory(
        bytes,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        isAntiAlias: true,
      );
    }
    if (path != null && path.isNotEmpty) {
      return Image.file(
        File(path),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        isAntiAlias: true,
        errorBuilder: (_, _, _) => const Text('图片不可用', style: TextStyle(color: Colors.white70)),
      );
    }
    return const Text('暂无图片', style: TextStyle(color: Colors.white70));
  }

  Future<void> _addPhotos(AppController controller) async {
    if (_adding) return;
    setState(() => _adding = true);
    final res = await controller.addPhotosToSet(widget.setId!);
    if (!mounted) return;
    setState(() => _adding = false);
    if (res.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.error!)));
      return;
    }
    if (res.added <= 0) return;
    final setIndex = controller.sets.indexWhere((s) => s.id == widget.setId);
    final total = setIndex >= 0 ? controller.sets[setIndex].photos.length : 0;
    final firstNew = (total - res.added).clamp(0, total > 0 ? total - 1 : 0);
    final oldController = _pageController;
    setState(() {
      _index = firstNew;
      _pageEpoch += 1;
      _pageController = PageController(initialPage: firstNew);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => oldController.dispose());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已加入 ${res.added} 张图片到套装')),
    );
  }

  Future<void> _saveAll(AppController controller) async {
    if (_savingAll) return;
    final original = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            const Text(
              '保存整套图片',
              style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            ListTile(
              key: const Key('save-processed-option'),
              leading: const Icon(Icons.photo_outlined, color: Colors.white),
              title: const Text('保存处理后图片', style: TextStyle(color: Colors.white, fontSize: 14)),
              subtitle: const Text('已旋转/裁剪/提亮，保持原始像素分辨率', style: TextStyle(color: Colors.white54, fontSize: 11.5)),
              onTap: () => Navigator.of(ctx).pop(false),
            ),
            ListTile(
              key: const Key('save-original-option'),
              leading: const Icon(Icons.photo_library_outlined, color: Colors.white),
              title: const Text('保存原图', style: TextStyle(color: Colors.white, fontSize: 14)),
              subtitle: const Text('手机相册里的原始照片，不做旋转/裁剪/提亮、不重新压缩', style: TextStyle(color: Colors.white54, fontSize: 11.5)),
              onTap: () => Navigator.of(ctx).pop(true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (original == null || !mounted) return;
    setState(() => _savingAll = true);
    final res = await controller.saveSetImagesToLocal(widget.setId!, original: original);
    if (!mounted) return;
    setState(() => _savingAll = false);
    final kind = original ? '原图' : '处理后图片';
    final String msg;
    if (res.ok) {
      msg = '已保存 ${res.saved} 张$kind到 ${res.location}';
    } else if (res.saved > 0) {
      msg = '已保存 ${res.saved} 张$kind，其余失败：${res.error}';
    } else {
      msg = res.error ?? '保存失败';
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _actionButton({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool danger = false,
  }) {
    final color = danger ? Colors.redAccent : Colors.white;
    final bg = danger ? Colors.red.withValues(alpha: 0.14) : Colors.white12;
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 3),
              Text(label, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmRemove(BuildContext context, AppController controller, String photoId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('从套装移除'),
        content: const Text('确定把这张图片从套装中移除吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          TextButton(
            key: const Key('gallery-remove-confirm-btn'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final err = controller.removePhotoFromSet(setId: widget.setId!, photoId: photoId);
    if (err != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  Widget _toggle(String label, bool active, VoidCallback onTap, Key key) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(color: active ? Colors.black : Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
