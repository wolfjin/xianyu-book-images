import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/models.dart';
import '../../core/ui/app_theme.dart';
import '../../core/ui/widgets.dart';
import '../review/review_page.dart';
import '../common/photo_viewer.dart';
import '../common/photo_gallery.dart';

class ProcessingPage extends StatefulWidget {
  const ProcessingPage({super.key});

  @override
  State<ProcessingPage> createState() => _ProcessingPageState();
}

class _ProcessingPageState extends State<ProcessingPage> {
  bool _navigated = false;

  static const _stepTitles = [
    '图片处理',
    '获取 ISBN 码',
    '按套装分组',
    '生成套装信息与描述',
  ];
  static const _stepSubtitles = [
    'AI 识别旋转/裁剪 + 自动提亮，未配置走本地规则',
    '条码/OCR 优先，无码时联网查找',
    '配置大模型时 AI 看图分组，未配置走本地规则',
    '配置大模型时 AI 结合图片与 ISBN 校正标题/册数/适龄并生成描述',
  ];

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final percent = (controller.processProgress * 100).round().clamp(0, 100);
    final activeStep = controller.processProgress >= 1 ? _stepTitles.length : controller.processStep;

    if (!controller.isProcessing && controller.processProgress >= 1 && controller.sets.isNotEmpty && !_navigated) {
      _navigated = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const ReviewPage()),
        );
      });
    }

    final failed = !controller.isProcessing && controller.processProgress < 1 && controller.processError != null;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) controller.cancelProcessing();
      },
      child: Scaffold(
      key: const Key('processing-page'),
      backgroundColor: AppColors.bg(context),
      body: PageBackground(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    AppBackButton(onTap: () {
                      controller.cancelProcessing();
                      Navigator.of(context).maybePop();
                    }),
                    const SizedBox(width: 4),
                    Expanded(child: Text('正在整理', style: appText(context, size: 17, weight: FontWeight.w600))),
                    if (controller.isProcessing)
                      InkWell(
                        key: const Key('processing-cancel-btn'),
                        onTap: () {
                          controller.cancelProcessing();
                          Navigator.of(context).maybePop();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                          child: Text(
                            controller.isCancelling ? '正在取消…' : '取消',
                            style: appText(context, size: 14, weight: FontWeight.w500, color: AppColors.blue),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (failed)
                  AppCard(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      children: [
                        Icon(Icons.error_outline_rounded, size: 40, color: AppColors.red),
                        const SizedBox(height: 10),
                        Text('处理失败', style: appText(context, size: 18, weight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text(controller.processError!, textAlign: TextAlign.center, style: appText(context, size: 14)),
                        const SizedBox(height: 16),
                        AppPrimaryButton(
                          key: const Key('processing-back-btn'),
                          label: '返回重新选择',
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  )
                else ...[
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: AppColors.heroGradient,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: const [
                        BoxShadow(color: Color(0x801E2A78), blurRadius: 36, offset: Offset(0, 18), spreadRadius: -22),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text('正在整理照片',
                                  style: appText(context, size: 13.5, weight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.8))),
                            ),
                            AppPill('$percent%', tone: PillTone.light),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text('$percent', key: const Key('progress-percent'),
                                style: appText(context, size: 46, weight: FontWeight.w700, color: Colors.white, height: 1)),
                            const SizedBox(width: 2),
                            Text('%', style: appText(context, size: 18, weight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.7))),
                          ],
                        ),
                        const SizedBox(height: 14),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: SizedBox(
                            height: 8,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Container(color: Colors.white.withValues(alpha: 0.2)),
                                FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: (controller.processProgress).clamp(0, 1).toDouble(),
                                  child: Container(
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(colors: [Color(0xFF7FB2FF), Color(0xFFB9AAFF)]),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                activeStep >= _stepTitles.length
                                    ? '处理完成'
                                    : '${_stepTitles[activeStep.clamp(0, _stepTitles.length - 1).toInt()]}…',
                                style: appText(context, size: 13, color: Colors.white.withValues(alpha: 0.85)),
                              ),
                            ),
                            Text(
                              '${controller.previews.length} / ${controller.selectedCount}',
                              style: appText(context, size: 13, color: Colors.white.withValues(alpha: 0.85)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text('已整理预览', style: appText(context, size: 15, weight: FontWeight.w600))),
                            Text('${controller.previews.length} 张',
                                style: appText(context, size: 12.5, color: AppColors.secondary(context))),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (controller.previews.isEmpty)
                          Text('处理后的照片会陆续出现在这里',
                              style: appText(context, size: 13, color: AppColors.tertiary(context)))
                        else ...[
                          _BeforeAfterPreview(photo: controller.previews.last),
                          const SizedBox(height: 6),
                          Text('点击图片可查看大图，支持双指缩放',
                              textAlign: TextAlign.center,
                              style: appText(context, size: 11.5, color: AppColors.tertiary(context))),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 64,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: controller.previews.length,
                              separatorBuilder: (_, _) => const SizedBox(width: 8),
                              itemBuilder: (context, index) {
                                final p = controller.previews[index];
                                return GestureDetector(
                                  key: ValueKey('preview-thumb-${p.id}'),
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => PhotoGalleryPage(
                                        title: '已处理图片',
                                        photos: controller.previews,
                                        initialIndex: index,
                                      ),
                                    ),
                                  ),
                                  child: SizedBox(
                                    width: 46,
                                    height: 60,
                                    child: BookCover(
                                      title: p.name,
                                      imageBytes: p.processedBytes,
                                      filePath: p.processedBytes == null ? p.processedPath : null,
                                      fontSize: 6.5,
                                      borderRadius: 8,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SectionLabel('处理步骤'),
                  AppCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    child: Column(
                      children: List.generate(_stepTitles.length, (index) {
                        final done = index < activeStep;
                        final active = index == activeStep && controller.isProcessing;
                        final pending = !done && !active;
                        return Container(
                          margin: const EdgeInsets.symmetric(vertical: 2),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
                          decoration: BoxDecoration(
                            color: active ? AppColors.blue.withValues(alpha: 0.09) : Colors.transparent,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 25,
                                height: 25,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: done
                                      ? AppColors.green
                                      : active
                                          ? AppColors.blue
                                          : AppColors.fill(context),
                                  shape: BoxShape.circle,
                                  boxShadow: active
                                      ? [BoxShadow(color: AppColors.blue.withValues(alpha: 0.25), blurRadius: 0, spreadRadius: 4)]
                                      : null,
                                ),
                                child: done
                                    ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
                                    : Text('${index + 1}',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: active ? Colors.white : AppColors.secondary(context),
                                        )),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _stepTitles[index],
                                      style: appText(
                                        context,
                                        size: 14.5,
                                        weight: pending ? FontWeight.w500 : FontWeight.w600,
                                        color: pending ? AppColors.secondary(context) : AppColors.text(context),
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(_stepSubtitles[index],
                                        style: appText(context, size: 11.5, color: AppColors.secondary(context))),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }
}


class _BeforeAfterPreview extends StatelessWidget {
  const _BeforeAfterPreview({required this.photo});
  final PhotoItem photo;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            children: [
              GestureDetector(
                onTap: () => showPhotoViewer(
                  context,
                  title: photo.name,
                  before: PhotoSource(bytes: photo.bytes, path: photo.path),
                  after: PhotoSource(bytes: photo.processedBytes, path: photo.processedPath),
                ),
                child: SizedBox(
                  height: 140,
                  width: double.infinity,
                  child: BookCover(
                    key: const Key('preview-before'),
                    title: photo.name,
                    imageBytes: photo.bytes,
                    filePath: photo.bytes == null ? photo.path : null,
                    fontSize: 9,
                    borderRadius: 10,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text('处理前', style: appText(context, size: 11, color: AppColors.tertiary(context))),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 56, 10, 0),
          child: Icon(Icons.arrow_forward_rounded, size: 18, color: AppColors.secondary(context)),
        ),
        Expanded(
          child: Column(
            children: [
              GestureDetector(
                onTap: () => showPhotoViewer(
                  context,
                  title: photo.name,
                  before: PhotoSource(bytes: photo.bytes, path: photo.path),
                  after: PhotoSource(bytes: photo.processedBytes, path: photo.processedPath),
                ),
                child: SizedBox(
                  height: 140,
                  width: double.infinity,
                  child: BookCover(
                    key: const Key('preview-after'),
                    title: photo.name,
                    imageBytes: photo.processedBytes,
                    filePath: photo.processedBytes == null ? photo.processedPath : null,
                    fontSize: 9,
                    borderRadius: 10,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text('处理后（旋转/裁剪/提亮）', style: appText(context, size: 11, color: AppColors.blue)),
            ],
          ),
        ),
      ],
    );
  }
}
