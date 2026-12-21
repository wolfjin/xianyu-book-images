import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/grouping_policy.dart';
import '../../core/domain/models.dart';
import '../../core/ui/app_theme.dart';
import '../../core/ui/widgets.dart';
import '../processing/processing_page.dart';

class PickerPage extends StatefulWidget {
  const PickerPage({super.key});

  @override
  State<PickerPage> createState() => _PickerPageState();
}

class _PickerPageState extends State<PickerPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AppController>().openPicker();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final selectedCount = controller.selectedCount;
    return Scaffold(
      backgroundColor: AppColors.bg(context),
      body: PageBackground(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 20, 0),
                      child: Row(
                        children: [
                          const AppBackButton(),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              '选择照片',
                              style: appText(context, size: 17, weight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('选择照片', style: appText(context, size: 34, weight: FontWeight.w700, height: 1.12)),
                          const SizedBox(height: 5),
                          Text(
                            '已从相册选入，可直接开始整理；长按图片可标记为套装起始图（可选）。',
                            style: appText(context, size: 15, color: AppColors.secondary(context), height: 1.45),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Container(
                                height: 28,
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                decoration: BoxDecoration(
                                  color: AppColors.card(context),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.photo_library_outlined, size: 14, color: AppColors.blue),
                                    const SizedBox(width: 6),
                                    Text('手机相册', style: appText(context, size: 13, weight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              if (controller.availablePhotos.isNotEmpty) ...[
                                InkWell(
                                  key: const Key('reselect-btn'),
                                  onTap: controller.openPicker,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                                    child: Text(
                                      '重新选择',
                                      style: appText(context, size: 13, weight: FontWeight.w500, color: AppColors.blue),
                                    ),
                                  ),
                                ),
                                InkWell(
                                  key: const Key('select-all-btn'),
                                  onTap: controller.selectAllOrClear,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                                    child: Text(
                                      selectedCount == controller.availablePhotos.length ? '取消全选' : '全选',
                                      style: appText(context, size: 13, weight: FontWeight.w500, color: AppColors.blue),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 10),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _buildBody(context, controller),
                    ),
                  ],
                ),
              ),
              _Tray(controller: controller, selectedCount: selectedCount),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, AppController controller) {
    if (controller.loadingPhotos) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: AppColors.blue),
            const SizedBox(height: 12),
            Text('正在读取相册…', style: appText(context, size: 13, color: AppColors.secondary(context))),
          ],
        ),
      );
    }
    if (controller.pickerError != null) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: AppCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.photo_outlined, size: 36, color: AppColors.secondary(context)),
              const SizedBox(height: 10),
              Text(controller.pickerError!, textAlign: TextAlign.center, style: appText(context, size: 14)),
              const SizedBox(height: 14),
              AppPrimaryButton(
                key: const Key('picker-retry-btn'),
                label: '重新选择照片',
                onPressed: controller.openPicker,
              ),
            ],
          ),
        ),
      );
    }
    if (controller.availablePhotos.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: AppCard(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.photo_library_outlined, size: 40, color: AppColors.tertiary(context)),
                const SizedBox(height: 12),
                Text('还没有选择照片', style: appText(context, size: 16, weight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text(
                  '点下方按钮从手机相册选择照片，选中的照片会显示在底部托盘里。',
                  textAlign: TextAlign.center,
                  style: appText(context, size: 13, color: AppColors.secondary(context), height: 1.45),
                ),
                const SizedBox(height: 16),
                AppPrimaryButton(
                  key: const Key('picker-retry-btn'),
                  label: '从相册选择照片',
                  onPressed: controller.openPicker,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 0.75,
      ),
      itemCount: controller.availablePhotos.length,
      itemBuilder: (context, index) {
        final photo = controller.availablePhotos[index];
        final selected = controller.selectedIds.contains(photo.id);
        final tag = PhotoGroupingPolicy.filenamePrefix(photo.name);
        return _PhotoTile(
          key: ValueKey('photo-${photo.id}'),
          photo: photo,
          selected: selected,
          tag: tag,
          onTap: () => controller.togglePhoto(photo.id),
          onLongPress: () => controller.toggleSetStart(photo.id),
        );
      },
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    super.key,
    required this.photo,
    required this.selected,
    required this.tag,
    required this.onTap,
    required this.onLongPress,
  });

  final PhotoItem photo;
  final bool selected;
  final String? tag;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: photo.name,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            boxShadow: [
              if (selected)
                BoxShadow(color: AppColors.blue.withValues(alpha: 0.55), blurRadius: 0, spreadRadius: 2.5)
              else
                const BoxShadow(color: Color(0x33000000), blurRadius: 8, offset: Offset(0, 2)),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Stack(
              fit: StackFit.expand,
              children: [
                BookCover(
                  title: photo.name,
                  imageBytes: photo.bytes,
                  filePath: photo.bytes == null ? photo.path : null,
                  fontSize: 10.5,
                  borderRadius: 0,
                ),
                Positioned(
                  right: 6,
                  top: 6,
                  child: Container(
                    width: 23,
                    height: 23,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? AppColors.blue : Colors.black.withValues(alpha: 0.22),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 1.5),
                    ),
                    child: selected
                        ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                        : null,
                  ),
                ),
                if (photo.isSetStart)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.blue,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        '起始',
                        style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                if (tag != null && !photo.isSetStart)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 80),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        tag!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tray extends StatelessWidget {
  const _Tray({required this.controller, required this.selectedCount});
  final AppController controller;
  final int selectedCount;

  @override
  Widget build(BuildContext context) {
    final selected = controller.availablePhotos.where((p) => controller.selectedIds.contains(p.id)).toList();
    return Container(
      decoration: BoxDecoration(
        color: AppColors.bar(context),
        border: Border(top: BorderSide(color: AppColors.separator(context), width: 0.6)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 14 + MediaQuery.of(context).padding.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('已选 $selectedCount 张', style: appText(context, size: 15, weight: FontWeight.w600)),
              if (selectedCount > 0) ...[
                const SizedBox(width: 8),
                Text('约 ${controller.estimatedSizeMb.toStringAsFixed(1)} MB',
                    style: appText(context, size: 12.5, color: AppColors.secondary(context))),
              ],
              const Spacer(),
              if (selectedCount > 0)
                InkWell(
                  key: const Key('clear-selection-btn'),
                  onTap: controller.clearSelection,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                    child: Text('清空', style: appText(context, size: 13, color: AppColors.blue)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (selectedCount == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.photo_library_outlined, size: 22, color: AppColors.tertiary(context)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '选中的照片会显示在这里，可随时移除或清空。',
                      style: appText(context, size: 13, color: AppColors.secondary(context)),
                    ),
                  ),
                ],
              ),
            )
          else
            SizedBox(
              height: 86,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: selected.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final photo = selected[index];
                  return SizedBox(
                    width: 58,
                    height: 76,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: BookCover(title: photo.name, imageBytes: photo.bytes, filePath: photo.bytes == null ? photo.path : null, fontSize: 7, borderRadius: 9),
                        ),
                        Positioned(
                          right: -4,
                          top: -4,
                          child: Semantics(
                            button: true,
                            label: '移除 ${photo.name}',
                            child: GestureDetector(
                              key: ValueKey('remove-${photo.id}'),
                              onTap: () => controller.removeSelected(photo.id),
                              child: Container(
                                width: 21,
                                height: 21,
                                decoration: BoxDecoration(
                                  color: const Color(0xD11C1C1E),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: AppColors.card(context), width: 1.5),
                                ),
                                child: const Icon(Icons.close_rounded, size: 12, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 8),
          AppPrimaryButton(
            key: const Key('start-process-btn'),
            label: selectedCount > 0 ? '开始整理（$selectedCount 张）' : '选择照片后开始',
            onPressed: selectedCount == 0
                ? null
                : () {
                    controller.processSelected();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const ProcessingPage()),
                    );
                  },
          ),
        ],
      ),
    );
  }
}
