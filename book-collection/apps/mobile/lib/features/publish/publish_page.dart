import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/models.dart';
import '../../core/ui/app_theme.dart';
import '../../core/ui/widgets.dart';
import '../done/done_page.dart';

class PublishPage extends StatefulWidget {
  const PublishPage({super.key});

  @override
  State<PublishPage> createState() => _PublishPageState();
}

class _PublishPageState extends State<PublishPage> {
  bool _navigated = false;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final rows = controller.publishRows;
    final completed = rows.where((r) => r.stage == ListingStage.saved || r.stage == ListingStage.downShelved || r.stage == ListingStage.onSale || r.stage == ListingStage.failed).length;
    final progress = rows.isEmpty ? 0.0 : completed / rows.length;

    if (controller.publishFinished && !_navigated) {
      _navigated = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const DonePage()),
        );
      });
    }

    return Scaffold(
      key: const Key('publish-page'),
      backgroundColor: AppColors.bg(context),
      body: PageBackground(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Center(
                        child: Text(
                          '发布到闲鱼',
                          style: appText(context, size: 17, weight: FontWeight.w600),
                        ),
                      ),
                    ),
                    AppPill('$completed / ${rows.length}', tone: PillTone.blue),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '正在发布到闲鱼',
                  style: appText(context, size: 34, weight: FontWeight.w700, height: 1.12),
                ),
                const SizedBox(height: 5),
                Text(
                  '每个选中的套装通过闲管家接口直接发布到闲鱼并上架，不再自动下架。',
                  style: appText(context, size: 15, color: AppColors.secondary(context), height: 1.45),
                ),
                const SizedBox(height: 16),
                AppCard(
                  child: Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: SizedBox(
                          height: 8,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(color: AppColors.fill(context)),
                              FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: progress.clamp(0.0, 1.0),
                                child: Container(color: AppColors.blue),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      for (var i = 0; i < rows.length; i++) ...[
                        if (i > 0) Container(height: 0.6, color: AppColors.separator(context)),
                        _PublishRow(row: rows[i]),
                      ],
                    ],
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

class _PublishRow extends StatelessWidget {
  const _PublishRow({required this.row});
  final ListingProgress row;

  @override
  Widget build(BuildContext context) {
    final done = row.stage == ListingStage.saved || row.stage == ListingStage.downShelved || row.stage == ListingStage.onSale;
    final failed = row.stage == ListingStage.failed;
    final running = !done && !failed && row.stage != ListingStage.pending;
    final pillTone = done
        ? PillTone.green
        : failed
            ? PillTone.red
            : row.stage == ListingStage.downShelving
                ? PillTone.orange
                : row.stage == ListingStage.pending
                    ? PillTone.neutral
                    : PillTone.blue;
    final IconData icon;
    if (done) {
      icon = Icons.check_rounded;
    } else if (failed) {
      icon = Icons.close_rounded;
    } else if (row.stage == ListingStage.downShelving) {
      icon = Icons.arrow_downward_rounded;
    } else if (row.stage == ListingStage.publishing || row.stage == ListingStage.onSale) {
      icon = Icons.arrow_upward_rounded;
    } else {
      icon = Icons.more_horiz_rounded;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: done
                  ? AppColors.green.withValues(alpha: 0.15)
                  : failed
                      ? AppColors.red.withValues(alpha: 0.14)
                      : running
                          ? AppColors.blue.withValues(alpha: 0.13)
                          : AppColors.fill(context),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 18,
              color: done
                  ? (AppColors.isDark(context) ? const Color(0xFF4CD964) : const Color(0xFF1C8C3B))
                  : failed
                      ? AppColors.red
                      : running
                          ? AppColors.blue
                          : AppColors.secondary(context),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: appText(context, size: 15, weight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(row.meta, style: appText(context, size: 12, color: failed ? AppColors.red : AppColors.secondary(context))),
              ],
            ),
          ),
          const SizedBox(width: 8),
          AppPill(row.pillLabel, tone: pillTone),
        ],
      ),
    );
  }
}
