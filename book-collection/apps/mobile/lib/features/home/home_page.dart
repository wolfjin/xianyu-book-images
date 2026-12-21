import 'package:flutter/material.dart';
import '../../core/ui/app_theme.dart';
import '../../core/ui/widgets.dart';
import '../picker/picker_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HeroCard(
            onSelect: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const PickerPage()),
            ),
          ),
          const SectionLabel('处理流程'),
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: const [
                _FlowRow(
                  color: AppColors.blue,
                  step: '1',
                  title: '选择照片',
                  subtitle: '从手机相册多选，支持一次上百张',
                ),
                _Divider(),
                _FlowRow(
                  color: AppColors.indigo,
                  step: '2',
                  title: '自动整理',
                  subtitle: '旋转到正面、紧裁剪、轻度提亮、识别 ISBN',
                ),
                _Divider(),
                _FlowRow(
                  color: AppColors.green,
                  step: '3',
                  title: '正式发布到闲鱼',
                  subtitle: '通过闲管家接口创建并直接上架到闲鱼，不再自动下架',
                ),
              ],
            ),
          ),
          const SectionLabel('当前规则'),
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                const _RuleRow(
                  icon: Icons.straighten_rounded,
                  iconColor: AppColors.blue,
                  label: '裁剪留白',
                  trailing: AppPill('1.5%'),
                ),
                _Divider(),
                const _RuleRow(
                  icon: Icons.wb_sunny_outlined,
                  iconColor: AppColors.orange,
                  label: '提亮',
                  trailing: AppPill('Gamma 1.03'),
                ),
                _Divider(),
                const _RuleRow(
                  icon: Icons.arrow_upward_rounded,
                  iconColor: AppColors.green,
                  label: '发布方式',
                  trailing: AppPill(
                    '正式发布到闲鱼',
                    key: Key('home-mode-pill'),
                    tone: PillTone.blue,
                  ),
                ),
                _Divider(),
                const _RuleRow(
                  icon: Icons.currency_yen_rounded,
                  iconColor: AppColors.purple,
                  label: '每套定价',
                  trailing: AppPill('¥100', tone: PillTone.green),
                ),
                _Divider(),
                const _RuleRow(
                  icon: Icons.menu_book_rounded,
                  iconColor: AppColors.blue,
                  label: '发布品类',
                  trailing: AppPill('童书育儿'),
                ),
              ],
            ),
          ),
          const NoteText('原图仅在手机本地处理，不会上传到自建服务器。闲管家密钥仅保存在本机。'),
        ],
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.onSelect});
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: AppColors.heroGradient,
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(color: Color(0x801E2A78), blurRadius: 40, offset: Offset(0, 20), spreadRadius: -22),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -12,
            top: -6,
            child: _BookStack(),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                height: 26,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('AI 本地整理', style: appText(context, size: 12, weight: FontWeight.w600, color: Colors.white)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 105),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '把图书照片\n变成闲鱼商品',
                      style: appText(context, size: 23, weight: FontWeight.w700, color: Colors.white, height: 1.22),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '自动旋转、裁剪、提亮，识别 ISBN 并按套装分组。',
                      style: appText(context, size: 13.5, color: Colors.white.withValues(alpha: 0.78), height: 1.45),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              AppPrimaryButton(
                key: const Key('home-select-button'),
                label: '选择本地照片',
                icon: Icons.photo_library_outlined,
                white: true,
                onPressed: onSelect,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BookStack extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 92,
      height: 126,
      child: Stack(
        children: [
          Positioned(
            left: 4,
            top: 34,
            child: Transform.rotate(
              angle: -0.2,
              child: _MiniBook(title: '14只\n老鼠', gradient: AppColors.coverGradients[2]),
            ),
          ),
          Positioned(
            left: 20,
            top: 20,
            child: Transform.rotate(
              angle: -0.05,
              child: _MiniBook(title: '可爱的\n数学', gradient: AppColors.coverGradients[1]),
            ),
          ),
          Positioned(
            left: 36,
            top: 6,
            child: Transform.rotate(
              angle: 0.14,
              child: _MiniBook(title: '五步\n学画', gradient: AppColors.coverGradients[0]),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniBook extends StatelessWidget {
  const _MiniBook({required this.title, required this.gradient});
  final String title;
  final Gradient gradient;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 78,
      padding: const EdgeInsets.all(6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(4),
          bottomLeft: Radius.circular(4),
          topRight: Radius.circular(8),
          bottomRight: Radius.circular(8),
        ),
        boxShadow: const [BoxShadow(color: Color(0x6B040A28), blurRadius: 16, offset: Offset(0, 8))],
      ),
      child: Text(
        title,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w700,
          height: 1.25,
          shadows: [Shadow(color: Colors.black26, blurRadius: 2)],
        ),
      ),
    );
  }
}

class _FlowRow extends StatelessWidget {
  const _FlowRow({required this.color, required this.step, required this.title, required this.subtitle});
  final Color color;
  final String step;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(step, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: appText(context, size: 15, weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(subtitle, style: appText(context, size: 12.5, color: AppColors.secondary(context), height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.trailing,
  });
  final IconData icon;
  final Color iconColor;
  final String label;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 15, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: appText(context, size: 15))),
          trailing,
        ],
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();
  @override
  Widget build(BuildContext context) => Container(height: 0.6, color: AppColors.separator(context));
}
