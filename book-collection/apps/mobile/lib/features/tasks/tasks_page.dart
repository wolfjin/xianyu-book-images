import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/models.dart';
import '../../core/ui/app_theme.dart';
import '../../core/ui/widgets.dart';
import '../review/review_page.dart';

class TasksPage extends StatelessWidget {
  const TasksPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final tasks = controller.tasks;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('任务', style: appText(context, size: 34, weight: FontWeight.w700, height: 1.12)),
                const SizedBox(height: 5),
                Text(
                  '处理完成的批次会自动保存，未发布成功或需要修改的任务可随时点开继续编辑、重新发布。',
                  style: appText(context, size: 15, color: AppColors.secondary(context), height: 1.45),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (tasks.isEmpty)
            const AppCard(
              padding: EdgeInsets.symmetric(horizontal: 22, vertical: 34),
              child: _EmptyTasks(),
            )
          else
            ...tasks.map((t) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _TaskCard(
                    task: t,
                    onResume: t.canResume
                        ? () {
                            controller.restoreTask(t);
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(builder: (_) => const ReviewPage()),
                            );
                          }
                        : null,
                    onDelete: () => _confirmDelete(context, controller, t),
                  ),
                )),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, AppController controller, TaskRecord task) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.card(dialogContext),
        title: const Text('删除任务'),
        content: Text('确定删除「${task.title}」吗？删除后无法恢复。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
          FilledButton(
            key: const Key('task-delete-confirm-btn'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await controller.deleteTask(task.id);
    }
  }
}

class _EmptyTasks extends StatelessWidget {
  const _EmptyTasks();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(color: AppColors.fillSoft(context), borderRadius: BorderRadius.circular(18)),
          child: Icon(Icons.access_time_rounded, size: 26, color: AppColors.tertiary(context)),
        ),
        const SizedBox(height: 14),
        Text('还没有处理记录', style: appText(context, size: 16, weight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(
          '处理完成后会自动保存成任务；之后可以在这里重新打开，继续修改套装、重试失败项或再次发布。',
          textAlign: TextAlign.center,
          style: appText(context, size: 13, color: AppColors.secondary(context), height: 1.5),
        ),
      ],
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task, this.onResume, required this.onDelete});
  final TaskRecord task;
  final VoidCallback? onResume;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ok = task.success;
    final draft = task.isDraft && !ok;
    const modeLabel = '正式发布到闲鱼';
    final tint = draft ? AppColors.blue : (ok ? AppColors.green : AppColors.orange);
    final icon = draft
        ? Icons.edit_document
        : (ok ? Icons.check_rounded : Icons.priority_high_rounded);
    final pill = draft
        ? const AppPill('待继续', tone: PillTone.blue)
        : ok
            ? const AppPill('已完成', tone: PillTone.green)
            : const AppPill('部分失败', tone: PillTone.orange);
    final card = AppCard(
      padding: const EdgeInsets.all(16),
      radius: 18,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 20, color: tint),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(task.title, style: appText(context, size: 15, weight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(task.statusText, style: appText(context, size: 12.5, color: AppColors.secondary(context))),
                const SizedBox(height: 2),
                Text(
                  onResume != null ? '$modeLabel · 点击继续编辑或重试' : modeLabel,
                  style: appText(context, size: 11.5, color: AppColors.tertiary(context)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              pill,
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    key: ValueKey('task-delete-${task.id}'),
                    onTap: onDelete,
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.delete_outline_rounded, size: 19, color: AppColors.tertiary(context)),
                    ),
                  ),
                  if (onResume != null)
                    Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.tertiary(context)),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    if (onResume == null) return card;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('task-card-${task.id}'),
        borderRadius: BorderRadius.circular(18),
        onTap: onResume,
        child: card,
      ),
    );
  }
}
