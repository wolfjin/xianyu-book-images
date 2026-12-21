import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/models.dart';
import '../../core/ui/app_theme.dart';
import '../../core/ui/widgets.dart';

class DonePage extends StatelessWidget {
  const DonePage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final hadError = controller.publishHadError;
    final count = controller.runSetCount;

    final String description;
    final String stat1Label;
    final String stat2Label;
    final String notif;
    if (hadError) {
      description = '有套装未能成功上架到闲鱼，请检查后重试。';
      stat1Label = '成功上架';
      stat2Label = '失败';
      notif = '处理未全部完成：部分套装未上架';
    } else {
      description = '$count 个套装已正式发布到闲鱼并上架。';
      stat1Label = '已上架';
      stat2Label = '失败';
      notif = '全部处理完毕，已在闲鱼上架';
    }

    final successCount = controller.publishRows
        .where((r) => r.stage == ListingStage.saved || r.stage == ListingStage.downShelved || r.stage == ListingStage.onSale)
        .length;
    final failedCount = controller.publishRows.where((r) => r.stage == ListingStage.failed).length;

    return Scaffold(
      key: const Key('done-page'),
      backgroundColor: AppColors.bg(context),
      body: PageBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 48, bottom: 20),
                    child: Column(
                      children: [
                        Container(
                          width: 120,
                          height: 120,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                (hadError ? AppColors.orange : AppColors.green).withValues(alpha: 0.22),
                                Colors.transparent,
                              ],
                            ),
                          ),
                          child: Container(
                            width: 82,
                            height: 82,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: hadError
                                    ? const [Color(0xFFFFB84D), Color(0xFFE58900)]
                                    : const [Color(0xFF5CE07F), Color(0xFF28B24B)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: (hadError ? AppColors.orange : AppColors.green).withValues(alpha: 0.4),
                                  blurRadius: 28,
                                  offset: const Offset(0, 12),
                                  spreadRadius: -8,
                                ),
                              ],
                            ),
                            child: Icon(hadError ? Icons.priority_high_rounded : Icons.check_rounded,
                                size: 40, color: Colors.white),
                          ),
                        ),
                        const SizedBox(height: 22),
                        Text(hadError ? '处理未全部完成' : '全部处理完毕',
                            style: appText(context, size: 30, weight: FontWeight.w700, height: 1.15)),
                        const SizedBox(height: 10),
                        Text(
                          description,
                          key: const Key('done-desc'),
                          textAlign: TextAlign.center,
                          style: appText(context, size: 15, color: AppColors.secondary(context), height: 1.55),
                        ),
                        const SizedBox(height: 20),
                        AppCard(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          radius: 20,
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  children: [
                                    Text('$successCount', style: appText(context, size: 26, weight: FontWeight.w700, height: 1.1)),
                                    const SizedBox(height: 3),
                                    Text(stat1Label, style: appText(context, size: 12, color: AppColors.secondary(context))),
                                  ],
                                ),
                              ),
                              Container(width: 1, height: 34, color: AppColors.separator(context)),
                              Expanded(
                                child: Column(
                                  children: [
                                    Text('$failedCount',
                                        style: appText(context,
                                            size: 26,
                                            weight: FontWeight.w700,
                                            color: hadError && failedCount > 0 ? AppColors.orange : AppColors.green,
                                            height: 1.1)),
                                    const SizedBox(height: 3),
                                    Text(stat2Label, style: appText(context, size: 12, color: AppColors.secondary(context))),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: AppColors.isDark(context) ? const Color(0x9E2C2C2E) : const Color(0xA6FFFFFF),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: AppColors.cardBorder(context)),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(colors: [Color(0xFF6A78F0), Color(0xFF3548C9)]),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(Icons.menu_book_rounded, size: 19, color: Colors.white),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('书集', style: appText(context, size: 13, weight: FontWeight.w600)),
                                    Text(notif,
                                        key: const Key('done-notif'),
                                        style: appText(context, size: 12.5, color: AppColors.secondary(context))),
                                  ],
                                ),
                              ),
                              Text('刚刚', style: appText(context, size: 11, color: AppColors.tertiary(context))),
                            ],
                          ),
                        ),
                        if (hadError && controller.publishError != null) ...[
                          const SizedBox(height: 12),
                          Text(controller.publishError!, textAlign: TextAlign.center,
                              style: appText(context, size: 12, color: AppColors.red, height: 1.45)),
                        ],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(bottom: 14 + MediaQuery.of(context).padding.bottom),
                  child: AppPrimaryButton(
                    key: const Key('done-button'),
                    label: '完成',
                    onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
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
