import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// 주요 실행 버튼: 청록 배경, 높이 56 이상, 오른쪽 화살표(선택).
class PrimaryButton extends StatelessWidget {
  const PrimaryButton(
      {super.key, required this.label, required this.onPressed, this.icon, this.arrow = false, this.subtitle});
  final String label;
  final String? subtitle;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool arrow;

  @override
  Widget build(BuildContext context) => _Base(
        onPressed: onPressed,
        bg: AppColors.primary,
        fg: AppColors.onPrimary,
        radius: AppRadius.button,
        minHeight: 56,
        label: label,
        subtitle: subtitle,
        icon: icon,
        arrow: arrow,
      );
}

/// 보조 버튼: 흰 배경 + 청록 1.5dp 테두리.
class SecondaryButton extends StatelessWidget {
  const SecondaryButton({super.key, required this.label, required this.onPressed, this.icon});
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => _Base(
        onPressed: onPressed,
        bg: AppColors.surface,
        fg: AppColors.primary,
        border: const BorderSide(color: AppColors.primary, width: 1.5),
        radius: AppRadius.secondary,
        minHeight: 52,
        label: label,
        icon: icon,
      );
}

/// 긴급 버튼: 긴급 대응에만 쓴다.
class EmergencyButton extends StatelessWidget {
  const EmergencyButton({super.key, required this.label, required this.onPressed, this.subtitle, this.icon = Icons.call_rounded});
  final String label;
  final String? subtitle;
  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) => _Base(
        onPressed: onPressed,
        bg: AppColors.emergency,
        fg: Colors.white,
        radius: AppRadius.button,
        minHeight: 60,
        label: label,
        subtitle: subtitle,
        icon: icon,
        arrow: subtitle != null,
      );
}

class _Base extends StatelessWidget {
  const _Base({
    required this.onPressed,
    required this.bg,
    required this.fg,
    required this.radius,
    required this.minHeight,
    required this.label,
    this.border,
    this.icon,
    this.arrow = false,
    this.subtitle,
  });
  final VoidCallback? onPressed;
  final Color bg, fg;
  final double radius, minHeight;
  final String label;
  final String? subtitle;
  final BorderSide? border;
  final IconData? icon;
  final bool arrow;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      child: Material(
        color: enabled ? bg : AppColors.disabled,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius), side: border ?? BorderSide.none),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(children: [
                if (icon != null) ...[
                  Icon(icon, color: enabled ? fg : AppColors.textDisabled, size: 24),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(label,
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: enabled ? fg : AppColors.textDisabled)),
                      if (subtitle != null)
                        Text(subtitle!,
                            style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.9))),
                    ],
                  ),
                ),
                if (arrow) Icon(Icons.chevron_right_rounded, color: fg, size: 26),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
