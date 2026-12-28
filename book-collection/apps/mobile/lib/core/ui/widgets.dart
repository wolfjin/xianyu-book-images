import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'app_theme.dart';

class PageBackground extends StatelessWidget {
  const PageBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(gradient: AppColors.pageGradient(context)),
      child: child,
    );
  }
}

class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = 22,
    this.margin,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AppColors.cardBorder(context)),
        boxShadow: [
          BoxShadow(
            color: AppColors.isDark(context) ? const Color(0x66000000) : AppColors.cardShadow,
            blurRadius: 28,
            offset: const Offset(0, 12),
            spreadRadius: -16,
          ),
        ],
      ),
      child: child,
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(
        text,
        style: appText(context, size: 13, weight: FontWeight.w600, color: AppColors.secondary(context)),
      ),
    );
  }
}

enum PillTone { neutral, blue, green, orange, red, light }

class AppPill extends StatelessWidget {
  const AppPill(this.label, {super.key, this.tone = PillTone.neutral});
  final String label;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final dark = AppColors.isDark(context);
    Color bg;
    Color fg;
    switch (tone) {
      case PillTone.blue:
        bg = const Color(0x21007AFF);
        fg = AppColors.blue;
        break;
      case PillTone.green:
        bg = const Color(0x2634C759);
        fg = dark ? const Color(0xFF4CD964) : const Color(0xFF1C8C3B);
        break;
      case PillTone.orange:
        bg = const Color(0x26FF9500);
        fg = dark ? const Color(0xFFFFB340) : const Color(0xFFC77700);
        break;
      case PillTone.red:
        bg = const Color(0x26FF3B30);
        fg = const Color(0xFFFF3B30);
        break;
      case PillTone.light:
        bg = const Color(0x2EFFFFFF);
        fg = Colors.white;
        break;
      case PillTone.neutral:
        bg = AppColors.fill(context);
        fg = AppColors.secondary(context);
        break;
    }
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      alignment: Alignment.center,
      child: Text(label, style: appText(context, size: 12, weight: FontWeight.w600, color: fg, height: 1)),
    );
  }
}

class AppPrimaryButton extends StatelessWidget {
  const AppPrimaryButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.white = false,
    this.height = 52,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool white;
  final double height;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final bg = white ? Colors.white : AppColors.blue;
    final fg = white ? const Color(0xFF1D2B6B) : Colors.white;
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Container(
            height: height,
            width: double.infinity,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: enabled
                  ? [
                      BoxShadow(
                        color: (white ? const Color(0xFF081030) : AppColors.blue).withValues(alpha: 0.35),
                        blurRadius: white ? 20 : 20,
                        offset: const Offset(0, 8),
                        spreadRadius: -6,
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 20, color: fg),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: appText(context, size: 17, weight: FontWeight.w600, color: fg, height: 1.1),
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

class AppBackButton extends StatelessWidget {
  const AppBackButton({super.key, this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '返回',
      child: InkWell(
        onTap: onTap ?? () => Navigator.of(context).maybePop(),
        borderRadius: BorderRadius.circular(22),
        child: const SizedBox(
          width: 44,
          height: 44,
          child: Icon(Icons.chevron_left_rounded, color: AppColors.blue, size: 30),
        ),
      ),
    );
  }
}

class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.title,
    this.gradient,
    this.imageBytes,
    this.filePath,
    this.width,
    this.height,
    this.fontSize = 12,
    this.borderRadius = 12,
  });

  final String title;
  final Gradient? gradient;
  final Uint8List? imageBytes;
  final String? filePath;
  final double? width;
  final double? height;
  final double fontSize;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final g = gradient ?? AppColors.coverGradientFor(title);
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imageBytes != null)
              Image.memory(
                imageBytes!,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.high,
                isAntiAlias: true,
              )
            else if (filePath != null)
              Image.file(
                File(filePath!),
                fit: BoxFit.cover,
                cacheWidth: 540,
                gaplessPlayback: true,
                filterQuality: FilterQuality.high,
                isAntiAlias: true,
                errorBuilder: (_, _, _) => DecoratedBox(decoration: BoxDecoration(gradient: g)),
              )
            else
              DecoratedBox(decoration: BoxDecoration(gradient: g)),
            // spine
            Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: 0.09,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.black.withValues(alpha: 0.32),
                        Colors.white.withValues(alpha: 0.22),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // gloss
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Colors.white.withValues(alpha: 0.28), Colors.transparent],
                  stops: const [0, 0.46],
                ),
              ),
            ),
            if (imageBytes == null && filePath == null)
              Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: const EdgeInsets.all(9),
                  child: Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: fontSize,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                      shadows: const [Shadow(color: Colors.black26, blurRadius: 3, offset: Offset(0, 1))],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class AppSwitch extends StatelessWidget {
  const AppSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: value,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 51,
          height: 31,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? AppColors.green : AppColors.fill(context),
            borderRadius: BorderRadius.circular(99),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 27,
              height: 27,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 6, offset: Offset(0, 2))],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class IconTile extends StatelessWidget {
  const IconTile({super.key, required this.icon, this.colors = const [AppColors.blue, AppColors.indigo], this.size = 29});
  final IconData icon;
  final List<Color> colors;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Icon(icon, size: size * 0.56, color: Colors.white),
    );
  }
}

class NoteText extends StatelessWidget {
  const NoteText(this.text, {super.key, this.center = false});
  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 14, 6, 0),
      child: Text(
        text,
        textAlign: center ? TextAlign.center : TextAlign.left,
        style: appText(context, size: 12, color: AppColors.tertiary(context), height: 1.5),
      ),
    );
  }
}
