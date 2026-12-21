import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/data/app_controller.dart';
import '../../core/domain/models.dart';
import '../../core/platform/platform_actions.dart';
import '../../core/ui/app_theme.dart';
import '../../core/ui/widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _notifications = true;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final settings = controller.settings;
    final configured = settings.isXianyuConfigured;
    final xianyuTest = controller.xianyuTest;
    final xianyuStatusText = !configured
        ? '待配置 AppKey / AppSecret'
        : xianyuTest.testing
            ? '正在检测闲管家连接…'
            : xianyuTest.ok == true
                ? (xianyuTest.message.isNotEmpty ? xianyuTest.message : '连接正常')
                : xianyuTest.ok == false
                    ? '连接失败'
                    : (settings.xianyuShopUserName.trim().isEmpty
                        ? 'AppKey / AppSecret 已保存'
                        : '已配置直连');
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('设置', style: appText(context, size: 34, weight: FontWeight.w700, height: 1.12)),
          const SizedBox(height: 5),
          Text(
            '客户端直连闲管家，不需要部署服务端',
            style: appText(context, size: 15, color: AppColors.secondary(context)),
          ),
          const SizedBox(height: 18),
          AppCard(
            padding: const EdgeInsets.all(16),
            radius: 20,
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFFFFD27A), Color(0xFFF5A623)]),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text('金', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (settings.xianyuShopName.trim().isNotEmpty
                                ? settings.xianyuShopName.trim()
                                : settings.xianyuShopUserName.trim())
                            .isEmpty
                            ? '闲管家店铺未配置'
                            : (settings.xianyuShopName.trim().isNotEmpty
                                ? settings.xianyuShopName.trim()
                                : settings.xianyuShopUserName.trim()),
                        style: appText(context, size: 16, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: xianyuTest.ok == false
                                  ? AppColors.red
                                  : configured
                                      ? AppColors.green
                                      : AppColors.orange,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              xianyuStatusText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: appText(context, size: 12, color: AppColors.secondary(context)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                AppPill(configured ? '直连' : '待配置', tone: configured ? PillTone.green : PillTone.orange),
              ],
            ),
          ),
          const SectionLabel('闲管家（客户端直连）'),
          _SettingsGroup(
            children: [
              _SettingsRow(
                icon: Icons.vpn_key_rounded,
                colors: const [Color(0xFF4DA3FF), AppColors.blue],
                label: 'AppKey',
                trailing: _ValueText(settings.xianyuAppKey.trim().isEmpty ? '未配置' : '已保存'),
                onTap: () => _editXianyu(controller),
              ),
              const _RowDivider(),
              _SettingsRow(
                icon: Icons.lock_rounded,
                colors: const [Color(0xFFAEAEB2), Color(0xFF8E8E93)],
                label: 'AppSecret',
                trailing: _ValueText(settings.xianyuAppSecret.trim().isEmpty ? '未配置' : '••••••••'),
                onTap: () => _editXianyu(controller),
              ),
              const _RowDivider(),
              _SettingsRow(
                icon: Icons.storefront_rounded,
                colors: const [Color(0xFF7B7BF5), AppColors.indigo],
                label: '店铺账号 user_name',
                trailing: _ValueText(settings.xianyuShopUserName.trim().isEmpty ? '未获取' : settings.xianyuShopUserName.trim()),
              ),
              const _RowDivider(),
              _ConnectionTestRow(
                key: const Key('test-xianyu-btn'),
                state: controller.xianyuTest,
                onTap: controller.testXianyuConnection,
              ),
            ],
          ),
          const SectionLabel('图片图床（GitHub，零服务端）'),
          _SettingsGroup(
            children: [
              _SettingsRow(
                icon: Icons.photo_library_rounded,
                colors: const [Color(0xFF5CE07F), Color(0xFF28B24B)],
                label: 'GitHub 仓库',
                trailing: _ValueText(settings.githubRepo),
                onTap: () => _editGithub(controller),
              ),
              const _RowDivider(),
              _SettingsRow(
                icon: Icons.account_tree_rounded,
                colors: const [Color(0xFFC47BEC), AppColors.purple],
                label: '分支',
                trailing: _ValueText(settings.githubBranch),
                onTap: () => _editGithub(controller),
              ),
              const _RowDivider(),
              _SettingsRow(
                icon: Icons.key_rounded,
                colors: const [Color(0xFFFFB84D), AppColors.orange],
                label: 'GitHub Token',
                trailing: _ValueText(settings.githubToken.trim().isEmpty ? '未配置' : '••••••••'),
                onTap: () => _editGithub(controller),
              ),
              const _RowDivider(),
              _ConnectionTestRow(
                key: const Key('test-github-btn'),
                state: controller.githubTest,
                onTap: controller.testGithubConnection,
              ),
            ],
          ),
          const SectionLabel('大模型（看图旋转/裁剪/分组/描述）'),
          _SettingsGroup(
            children: [
              _SettingsRow(
                icon: Icons.auto_awesome_rounded,
                colors: const [Color(0xFF7B7BF5), AppColors.indigo],
                label: 'API 地址',
                trailing: _ValueText(settings.aiBaseUrl.trim().isEmpty ? '未配置' : settings.aiBaseUrl.trim()),
                onTap: () => _editAi(controller),
              ),
              const _RowDivider(),
              _SettingsRow(
                icon: Icons.memory_rounded,
                colors: const [Color(0xFFC47BEC), AppColors.purple],
                label: '模型',
                trailing: _ValueText(settings.aiModel.trim().isEmpty ? '未配置' : settings.aiModel.trim()),
                onTap: () => _editAi(controller),
              ),
              const _RowDivider(),
              _SettingsRow(
                icon: Icons.key_rounded,
                colors: const [Color(0xFFFFB84D), AppColors.orange],
                label: 'API Key',
                trailing: _ValueText(settings.aiApiKey.trim().isEmpty ? '未配置' : '••••••••'),
                onTap: () => _editAi(controller),
              ),
              const _RowDivider(),
              _ConnectionTestRow(
                key: const Key('test-ai-btn'),
                state: controller.aiTest,
                onTap: controller.testAiConnection,
              ),
            ],
          ),
          const SectionLabel('通知'),
          _SettingsGroup(
            children: [
              _SettingsRow(
                icon: Icons.notifications_active_rounded,
                colors: const [Color(0xFFFF7A70), AppColors.red],
                label: '完成通知',
                trailing: AppSwitch(
                  value: _notifications,
                  onChanged: (v) => setState(() => _notifications = v),
                ),
              ),
            ],
          ),
          if (controller.settingsError != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(controller.settingsError!, style: appText(context, size: 12, color: AppColors.red)),
            ),
          const NoteText(
            '原图默认在本机处理；配置大模型后，压缩后的图片会发送给你配置的大模型接口用于识别旋转/裁剪/分组和生成描述。闲管家 AppKey/AppSecret、GitHub Token 和 AI API Key 仅保存在本机应用存储中；商品图会上传到你的 GitHub 仓库，并通过 jsDelivr 生成公网 URL，不经过任何自建服务器。',
          ),
        ],
      ),
    );
  }

  Future<void> _editXianyu(AppController controller) async {
    final s = controller.settings;
    final keyCtrl = TextEditingController(text: s.xianyuAppKey);
    final secretCtrl = TextEditingController(text: s.xianyuAppSecret);
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setState) => AlertDialog(
          backgroundColor: AppColors.card(dialogContext),
          title: const Text('闲管家配置'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const Key('xianyu-appkey-field'),
                  controller: keyCtrl,
                  decoration: const InputDecoration(labelText: 'AppKey'),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('xianyu-secret-field'),
                  controller: secretCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'AppSecret'),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!, style: const TextStyle(color: AppColors.red, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('取消')),
            FilledButton(
              key: const Key('xianyu-save-btn'),
              onPressed: () async {
                await controller.updateSettings(s.copyWith(
                  xianyuAppKey: keyCtrl.text.trim(),
                  xianyuAppSecret: secretCtrl.text.trim(),
                ));
                if (keyCtrl.text.trim().isNotEmpty && secretCtrl.text.trim().isNotEmpty) {
                  final err = await controller.refreshXianyuShop();
                  if (err != null) {
                    if (dialogContext.mounted) setState(() => error = err);
                    return;
                  }
                }
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editAi(AppController controller) async {
    final s = controller.settings;
    final baseCtrl = TextEditingController(text: s.aiBaseUrl);
    final modelCtrl = TextEditingController(text: s.aiModel);
    final keyCtrl = TextEditingController(text: s.aiApiKey);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.card(dialogContext),
        title: const Text('大模型配置'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('ai-base-field'),
                controller: baseCtrl,
                decoration: const InputDecoration(labelText: 'API 地址'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('ai-model-field'),
                controller: modelCtrl,
                decoration: const InputDecoration(labelText: '模型'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('ai-key-field'),
                controller: keyCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'API Key'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('取消')),
          FilledButton(
            key: const Key('ai-save-btn'),
            onPressed: () async {
              await controller.updateSettings(s.copyWith(
                aiBaseUrl: baseCtrl.text.trim(),
                aiModel: modelCtrl.text.trim(),
                aiApiKey: keyCtrl.text.trim(),
              ));
              unawaited(controller.testAiConnection());
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _editGithub(AppController controller) async {
    final s = controller.settings;
    final repoText = s.githubRepo.trim().isEmpty ? 'wolfjin/xianyu-book-images' : s.githubRepo.trim();
    final branchText = s.githubBranch.trim().isEmpty ? 'main' : s.githubBranch.trim();
    final repoCtrl = TextEditingController(text: repoText);
    final branchCtrl = TextEditingController(text: branchText);
    final tokenCtrl = TextEditingController(text: s.githubToken);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.card(dialogContext),
        title: const Text('GitHub 图床配置'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('github-repo-field'),
                controller: repoCtrl,
                decoration: const InputDecoration(labelText: '仓库（owner/repo）'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('github-branch-field'),
                controller: branchCtrl,
                decoration: const InputDecoration(labelText: '分支'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('github-token-field'),
                controller: tokenCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'GitHub Token（只需填写一次）'),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('github-token-help-btn'),
                  onPressed: () => PlatformActions.openUrl(
                    'https://github.com/settings/tokens/new?scopes=repo&description=book-collection',
                  ),
                  child: const Text('打开 GitHub 创建 Token'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('取消')),
          FilledButton(
            key: const Key('github-save-btn'),
            onPressed: () async {
              await controller.updateSettings(s.copyWith(
                githubRepo: repoCtrl.text.trim(),
                githubBranch: branchCtrl.text.trim().isEmpty ? 'main' : branchCtrl.text.trim(),
                githubToken: tokenCtrl.text.trim(),
              ));
              unawaited(controller.testGithubConnection());
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 2),
      radius: 18,
      child: Column(children: children),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.colors,
    required this.label,
    required this.trailing,
    this.onTap,
  });

  final IconData icon;
  final List<Color> colors;
  final String label;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          IconTile(icon: icon, colors: colors),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: appText(context, size: 15.5)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(child: trailing),
          if (onTap != null) ...[
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.tertiary(context)),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, child: content);
  }
}

class _ConnectionTestRow extends StatelessWidget {
  const _ConnectionTestRow({super.key, required this.state, required this.onTap});
  final ConnectionTestState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ok = state.ok;
    final label = state.testing
        ? '正在测试连接…'
        : ok == true
            ? '连接正常'
            : ok == false
                ? '连接失败'
                : '测试连接';
    final pill = state.testing
        ? const AppPill('测试中', tone: PillTone.blue)
        : ok == true
            ? const AppPill('已连通', tone: PillTone.green)
            : ok == false
                ? const AppPill('失败', tone: PillTone.red)
                : const AppPill('未测试', tone: PillTone.neutral);
    return InkWell(
      onTap: state.testing ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const IconTile(
                  icon: Icons.wifi_tethering_rounded,
                  colors: [Color(0xFF5CE07F), Color(0xFF28B24B)],
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    label,
                    style: appText(
                      context,
                      size: 15.5,
                      weight: FontWeight.w500,
                      color: ok == false ? AppColors.red : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                pill,
              ],
            ),
            if (state.message.isNotEmpty && !state.testing)
              Padding(
                padding: const EdgeInsets.only(left: 40, top: 5),
                child: Text(
                  state.message,
                  style: appText(
                    context,
                    size: 12,
                    color: ok == true ? AppColors.green : AppColors.red,
                    height: 1.4,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ValueText extends StatelessWidget {
  const _ValueText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: appText(context, size: 14, color: AppColors.secondary(context)),
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();
  @override
  Widget build(BuildContext context) => Container(height: 0.6, color: AppColors.separator(context));
}
