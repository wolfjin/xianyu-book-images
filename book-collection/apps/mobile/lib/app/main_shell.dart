import 'package:flutter/material.dart';
import '../core/ui/app_theme.dart';
import '../core/ui/widgets.dart';
import '../features/home/home_page.dart';
import '../features/settings/settings_page.dart';
import '../features/tasks/tasks_page.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = const [HomePage(), TasksPage(), SettingsPage()];
    return Scaffold(
      backgroundColor: AppColors.bg(context),
      body: PageBackground(
        child: SafeArea(
          bottom: false,
          child: IndexedStack(index: _index, children: pages),
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: AppColors.bar(context),
          border: Border(top: BorderSide(color: AppColors.separator(context), width: 0.6)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 68,
            child: Row(
              children: [
                _TabItem(
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home_rounded,
                  label: '首页',
                  active: _index == 0,
                  onTap: () => setState(() => _index = 0),
                ),
                _TabItem(
                  icon: Icons.access_time_outlined,
                  activeIcon: Icons.access_time_filled_rounded,
                  label: '任务',
                  active: _index == 1,
                  onTap: () => setState(() => _index = 1),
                ),
                _TabItem(
                  icon: Icons.settings_outlined,
                  activeIcon: Icons.settings_rounded,
                  label: '设置',
                  active: _index == 2,
                  onTap: () => setState(() => _index = 2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.blue : AppColors.secondary(context);
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        label: label,
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(active ? activeIcon : icon, size: 25, color: color),
              const SizedBox(height: 2),
              Text(label, style: appText(context, size: 11, weight: FontWeight.w500, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
