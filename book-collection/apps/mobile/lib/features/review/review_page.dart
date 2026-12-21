import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/models.dart';
import '../../core/ui/app_theme.dart';
import '../../core/ui/widgets.dart';
import '../publish/publish_page.dart';
import '../common/photo_gallery.dart';

class ReviewPage extends StatelessWidget {
  const ReviewPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final sets = controller.sets;
    final photoCount = sets.isEmpty ? controller.selectedCount : controller.setPhotoCount;
    final selectedCount = controller.selectedSetCount;
    final pending = controller.pendingPublishCount == 0 ? sets.length : controller.pendingPublishCount;
    return Scaffold(
      key: const Key('review-page'),
      backgroundColor: AppColors.bg(context),
      body: PageBackground(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const AppBackButton(key: Key('review-back-btn')),
                          const SizedBox(width: 4),
                          Text('确认套装', style: appText(context, size: 17, weight: FontWeight.w600)),
                          const Spacer(),
                          AppPill(
                            controller.activeTask != null ? '已存入任务' : '识别完成',
                            tone: controller.activeTask != null ? PillTone.blue : PillTone.green,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text('确认套装', style: appText(context, size: 34, weight: FontWeight.w700, height: 1.12)),
                      const SizedBox(height: 5),
                      Text(
                        '旋转、裁剪、提亮、ISBN 与描述已自动处理。点开任意套装可查看图片、修改 ISBN 和描述，也可以先保存任务稍后继续。',
                        style: appText(context, size: 15, color: AppColors.secondary(context), height: 1.45),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: AppCard(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                              radius: 18,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text('$photoCount', style: appText(context, size: 24, weight: FontWeight.w700, height: 1)),
                                  const SizedBox(width: 7),
                                  Text('张照片', style: appText(context, size: 12.5, color: AppColors.secondary(context))),
                                ],
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Icon(Icons.arrow_forward_rounded, size: 16, color: AppColors.tertiary(context)),
                          ),
                          Expanded(
                            child: AppCard(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                              radius: 18,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text('${sets.length}',
                                      key: const Key('review-set-count'),
                                      style: appText(context, size: 24, weight: FontWeight.w700, color: AppColors.blue, height: 1)),
                                  const SizedBox(width: 7),
                                  Text('个套装', style: appText(context, size: 12.5, color: AppColors.secondary(context))),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (controller.hasCompletedSets) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          decoration: BoxDecoration(
                            color: AppColors.blue.withValues(alpha: 0.09),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.info_outline_rounded, size: 17, color: AppColors.blue),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '已完成 ${sets.length - pending} 个，本次只处理剩余 $pending 个；修改过的套装会重新处理。',
                                  key: const Key('review-retry-note'),
                                  style: appText(context, size: 12.5, color: AppColors.blue, height: 1.4),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '套装列表 · ${sets.length} 套 · 已选 $selectedCount 套',
                              style: appText(context, size: 13, weight: FontWeight.w600, color: AppColors.secondary(context)),
                            ),
                          ),
                          TextButton(
                            key: const Key('select-all-sets-btn'),
                            onPressed: sets.isEmpty
                                ? null
                                : () {
                                    if (controller.selectedSetCount == sets.length) {
                                      controller.clearSetSelection();
                                    } else {
                                      controller.selectAllSets();
                                    }
                                  },
                            child: Text(controller.selectedSetCount == sets.length ? '取消全选' : '全选'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (sets.isEmpty)
                        AppCard(
                          padding: const EdgeInsets.all(26),
                          child: Text(
                            '暂无套装，请返回重新选择照片。',
                            textAlign: TextAlign.center,
                            style: appText(context, size: 14, color: AppColors.secondary(context)),
                          ),
                        )
                      else
                        for (final set in sets)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _SetCard(
                              key: ValueKey('set-card-${set.id}'),
                              set: set,
                              selected: controller.isSetSelected(set.id),
                              onToggleSelection: () => controller.toggleSetSelection(set.id),
                              onTap: () => _openEditPage(context, controller, set),
                              onPreviewTap: () {
                                final photos = set.photos;
                                final firstReal = photos.indexWhere((p) => !p.isIsbnPage);
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => PhotoGalleryPage(
                                      title: set.title,
                                      photos: photos,
                                      initialIndex: firstReal >= 0 ? firstReal : 0,
                                      setId: set.id,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: AppColors.bar(context),
                  border: Border(top: BorderSide(color: AppColors.separator(context), width: 0.6)),
                ),
                padding: EdgeInsets.fromLTRB(20, 12, 20, 14 + MediaQuery.of(context).padding.bottom),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: 46,
                      width: double.infinity,
                      child: Material(
                        color: AppColors.blue.withValues(alpha: 0.11),
                        borderRadius: BorderRadius.circular(14),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const Key('review-save-task-btn'),
                          onTap: sets.isEmpty || controller.savingTask
                              ? null
                              : () async {
                                  final err = await controller.saveCurrentTask();
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(err ?? '任务已保存，可在「任务」中继续编辑和发布')),
                                  );
                                },
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.bookmark_add_outlined, size: 19, color: AppColors.blue),
                              const SizedBox(width: 7),
                              Text(
                                controller.savingTask ? '保存中…' : '保存任务，稍后继续',
                                style: appText(context, size: 15, weight: FontWeight.w600, color: AppColors.blue),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    AppPrimaryButton(
                      key: const Key('review-cta-btn'),
                      label: '发布到闲鱼（$selectedCount 个）',
                      onPressed: sets.isEmpty || selectedCount == 0
                          ? null
                          : () {
                              controller.startPublish();
                              Navigator.of(context).pushReplacement(
                                MaterialPageRoute<void>(builder: (_) => const PublishPage()),
                              );
                            },
                    ),
                    const SizedBox(height: 9),
                    Text(
                      '点击后通过闲管家接口逐个正式发布到闲鱼并上架（销售中），不再自动下架。',
                      key: const Key('review-note'),
                      textAlign: TextAlign.center,
                      style: appText(context, size: 12, color: AppColors.tertiary(context)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openEditPage(BuildContext context, AppController controller, BookSetCandidate set) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _SetEditPage(setId: set.id, initial: set)),
    );
  }
}

class _SetCard extends StatelessWidget {
  const _SetCard({
    super.key,
    required this.set,
    required this.selected,
    required this.onToggleSelection,
    required this.onTap,
    required this.onPreviewTap,
  });
  final BookSetCandidate set;
  final bool selected;
  final VoidCallback onToggleSelection;
  final VoidCallback onTap;
  final VoidCallback onPreviewTap;

  @override
  Widget build(BuildContext context) {
    final hasPreview = set.photos.isNotEmpty;
    final previewPhoto = hasPreview
        ? (set.photos.where((p) => !p.isIsbnPage).isNotEmpty
            ? set.photos.firstWhere((p) => !p.isIsbnPage)
            : set.photos.first)
        : null;
    final pending = set.isbnPending || set.isbn.isEmpty;
    return AppCard(
      padding: const EdgeInsets.all(12),
      radius: 20,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              key: ValueKey('set-select-${set.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: onToggleSelection,
              child: Padding(
                padding: const EdgeInsets.only(right: 8, top: 26),
                child: Icon(
                  selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  size: 24,
                  color: selected ? AppColors.blue : AppColors.tertiary(context),
                ),
              ),
            ),
            GestureDetector(
              key: ValueKey('set-preview-${set.id}'),
              onTap: onPreviewTap,
              child: BookCover(
                title: set.title,
                imageBytes: previewPhoto?.processedBytes ?? previewPhoto?.bytes,
                filePath: previewPhoto == null
                    ? null
                    : ((previewPhoto.processedBytes ?? previewPhoto.bytes) == null
                        ? (previewPhoto.processedPath ?? previewPhoto.path)
                        : null),
                width: 66,
                height: 86,
                fontSize: 8,
                borderRadius: 10,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(set.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: appText(context, size: 16, weight: FontWeight.w600)),
                  const SizedBox(height: 5),
                  Text(
                    pending ? 'ISBN 待确认 · 按图实际 ${set.actualCount} 册' : 'ISBN ${set.isbn} · 按图实际 ${set.actualCount} 册',
                    style: appText(context, size: 12, color: AppColors.secondary(context)),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '童书育儿 · 全新 · ¥100/套',
                    style: appText(context, size: 12, color: AppColors.secondary(context)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                AppPill('${set.actualCount} 册', tone: pending ? PillTone.orange : PillTone.blue),
                const SizedBox(height: 8),
                AppPill(pending ? '待确认' : '信息完整', tone: pending ? PillTone.orange : PillTone.green),
                const SizedBox(height: 12),
                Icon(Icons.chevron_right_rounded, size: 19, color: AppColors.tertiary(context)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SetEditPage extends StatefulWidget {
  const _SetEditPage({required this.setId, required this.initial});
  final String setId;
  final BookSetCandidate initial;

  @override
  State<_SetEditPage> createState() => _SetEditPageState();
}

class _SetEditPageState extends State<_SetEditPage> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _isbnCtrl;
  late final TextEditingController _countCtrl;
  late final TextEditingController _descCtrl;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.initial.title);
    _isbnCtrl = TextEditingController(text: widget.initial.isbn);
    _countCtrl = TextEditingController(text: '${widget.initial.actualCount}');
    _descCtrl = TextEditingController(text: widget.initial.description);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _isbnCtrl.dispose();
    _countCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  String _sourceLabel(String? source) {
    switch (source) {
      case 'LOCAL':
        return '本地识别';
      case 'AI_LOOKUP':
        return '大模型查找';
      case 'EXTERNAL_LOOKUP':
        return '公开数据源查找';
      default:
        return '待确认';
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final index = controller.sets.indexWhere((s) => s.id == widget.setId);
    final set = index >= 0 ? controller.sets[index] : widget.initial;
    final previewPhoto = set.photos.isNotEmpty
        ? (set.photos.where((p) => !p.isIsbnPage).isNotEmpty
            ? set.photos.firstWhere((p) => !p.isIsbnPage)
            : set.photos.first)
        : null;
    final pending = set.isbnPending || set.isbn.isEmpty;

    return Scaffold(
      key: const Key('review-edit-page'),
      backgroundColor: AppColors.bg(context),
      body: PageBackground(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const AppBackButton(key: Key('edit-back-btn')),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text('编辑套装', style: appText(context, size: 17, weight: FontWeight.w600)),
                          ),
                          if (index > 0)
                            TextButton(
                              key: const Key('edit-merge-btn'),
                              onPressed: () {
                                final err = controller.mergeSetWithPrevious(set.id);
                                if (err != null) {
                                  setState(() => _error = err);
                                } else {
                                  Navigator.of(context).pop();
                                }
                              },
                              child: const Text('并入上一套'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        set.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: appText(context, size: 24, weight: FontWeight.w700, height: 1.2),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          AppPill(pending ? 'ISBN 待确认' : 'ISBN 已识别', tone: pending ? PillTone.orange : PillTone.green),
                          AppPill('来源：${_sourceLabel(set.isbnSource)}', tone: PillTone.neutral),
                          AppPill('按图实际 ${set.actualCount} 册', tone: PillTone.blue),
                        ],
                      ),
                      const SizedBox(height: 14),
                      AppCard(
                        padding: const EdgeInsets.all(14),
                        radius: 20,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (previewPhoto != null) ...[
                                  Expanded(
                                    child: _PreviewPanel(
                                      panelKey: const Key('edit-before'),
                                      label: '处理前（原图）',
                                      labelColor: AppColors.tertiary(context),
                                      photo: previewPhoto,
                                      useProcessed: false,
                                      onTap: () => _openGallery(context, set, previewPhoto),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(8, 48, 8, 0),
                                    child: Icon(Icons.arrow_forward_rounded, size: 16, color: AppColors.secondary(context)),
                                  ),
                                  Expanded(
                                    child: _PreviewPanel(
                                      panelKey: const Key('edit-after'),
                                      label: '处理后（旋转/裁剪/提亮）',
                                      labelColor: AppColors.blue,
                                      photo: previewPhoto,
                                      useProcessed: true,
                                      onTap: () => _openGallery(context, set, previewPhoto),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '共 ${set.photos.length} 张图片 · 点击查看大图，支持双指缩放',
                                    style: appText(context, size: 11.5, color: AppColors.tertiary(context)),
                                  ),
                                ),
                                if (set.photos.length > 1)
                                  TextButton(
                                    key: const Key('edit-open-gallery-btn'),
                                    onPressed: () => _openGallery(context, set, previewPhoto),
                                    child: const Text('查看全部'),
                                  ),
                              ],
                            ),
                            SizedBox(
                              height: 58,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: set.photos.length,
                                separatorBuilder: (_, _) => const SizedBox(width: 7),
                                itemBuilder: (context, i) {
                                  final p = set.photos[i];
                                  return GestureDetector(
                                    key: ValueKey('edit-thumb-$i'),
                                    onTap: () => _openGallery(context, set, p),
                                    child: Stack(
                                      children: [
                                        BookCover(
                                          title: p.name,
                                          imageBytes: p.processedBytes,
                                          filePath: p.processedBytes == null ? (p.processedPath ?? p.path) : null,
                                          width: 42,
                                          height: 56,
                                          fontSize: 6,
                                          borderRadius: 7,
                                        ),
                                        if (p.isIsbnPage)
                                          Positioned(
                                            left: 2,
                                            bottom: 2,
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                              decoration: BoxDecoration(
                                                color: Colors.black.withValues(alpha: 0.62),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: const Text('ISBN', style: TextStyle(color: Colors.white, fontSize: 7, fontWeight: FontWeight.w600)),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      AppCard(
                        padding: const EdgeInsets.all(16),
                        radius: 20,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('商品信息', style: appText(context, size: 14, weight: FontWeight.w600)),
                            const SizedBox(height: 10),
                            TextField(
                              key: const Key('edit-title-field'),
                              controller: _titleCtrl,
                              decoration: const InputDecoration(labelText: '套装标题'),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const Key('edit-isbn-field'),
                              controller: _isbnCtrl,
                              decoration: const InputDecoration(labelText: 'ISBN（13 位）'),
                              keyboardType: TextInputType.number,
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const Key('edit-count-field'),
                              controller: _countCtrl,
                              decoration: const InputDecoration(labelText: '按图实际册数'),
                              keyboardType: TextInputType.number,
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const Key('edit-desc-field'),
                              controller: _descCtrl,
                              minLines: 6,
                              maxLines: 14,
                              decoration: const InputDecoration(
                                labelText: '套装描述',
                                alignLabelWithHint: true,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '描述会原样用于闲鱼商品详情：需写明实际册数，并保留固定物流售后段。',
                              style: appText(context, size: 11.5, color: AppColors.tertiary(context), height: 1.45),
                            ),
                            if (_error != null) ...[
                              const SizedBox(height: 8),
                              Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 12)),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: AppColors.bar(context),
                  border: Border(top: BorderSide(color: AppColors.separator(context), width: 0.6)),
                ),
                padding: EdgeInsets.fromLTRB(20, 12, 20, 14 + MediaQuery.of(context).padding.bottom),
                child: AppPrimaryButton(
                  key: const Key('edit-save-btn'),
                  label: _saving ? '保存中…' : '保存',
                  onPressed: _saving
                      ? null
                      : () {
                          setState(() {
                            _saving = true;
                            _error = null;
                          });
                          final err = controller.updateSet(
                            setId: set.id,
                            title: _titleCtrl.text,
                            isbn: _isbnCtrl.text,
                            actualCount: int.tryParse(_countCtrl.text.trim()) ?? -1,
                            description: _descCtrl.text,
                          );
                          if (err != null) {
                            setState(() {
                              _saving = false;
                              _error = err;
                            });
                          } else {
                            Navigator.of(context).pop();
                          }
                        },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openGallery(BuildContext context, BookSetCandidate set, PhotoItem? photo) {
    if (set.photos.isEmpty) return;
    final idx = photo == null ? 0 : set.photos.indexWhere((p) => p.id == photo.id);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhotoGalleryPage(
          title: set.title,
          photos: set.photos,
          initialIndex: idx >= 0 ? idx : 0,
          setId: set.id,
        ),
      ),
    );
  }
}

class _PreviewPanel extends StatelessWidget {
  const _PreviewPanel({
    required this.panelKey,
    required this.label,
    required this.labelColor,
    required this.photo,
    required this.useProcessed,
    required this.onTap,
  });

  final Key panelKey;
  final String label;
  final Color labelColor;
  final PhotoItem photo;
  final bool useProcessed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bytes = useProcessed ? photo.processedBytes : photo.bytes;
    final path = useProcessed
        ? (photo.processedBytes != null ? null : (photo.processedPath ?? photo.path))
        : photo.path;
    return Column(
      children: [
        GestureDetector(
          onTap: onTap,
          child: SizedBox(
            height: 132,
            width: double.infinity,
            child: BookCover(
              key: panelKey,
              title: photo.name,
              imageBytes: bytes,
              filePath: path,
              fontSize: 8,
              borderRadius: 10,
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(label, style: appText(context, size: 11, color: labelColor)),
      ],
    );
  }
}
