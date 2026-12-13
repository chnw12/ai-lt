import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// 흰 카드 + 얇은 테두리 + 둥근 모서리
class InformationCard extends StatelessWidget {
  const InformationCard({super.key, required this.child, this.color = AppColors.surface, this.borderColor = AppColors.border, this.padding = const EdgeInsets.all(AppSpacing.cardPad)});
  final Widget child;
  final Color color, borderColor;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: borderColor),
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: child,
      );
}

/// 캡슐 상태 배지 (경찰 수사 중 · 예정 · 초안 …)
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.text, {super.key, this.bg = AppColors.progress, this.fg = AppColors.progressText});
  const StatusBadge.draft(this.text, {super.key})
      : bg = AppColors.draft,
        fg = AppColors.draftText;
  const StatusBadge.warn(this.text, {super.key})
      : bg = AppColors.warning,
        fg = AppColors.warningText;
  final String text;
  final Color bg, fg;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.badge)),
        child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg)),
      );
}

/// 아이콘 + 제목 + 보조 설명 + 오른쪽 화살표 (상황 선택 버튼). 높이 60 이상.
class SelectionCard extends StatelessWidget {
  const SelectionCard({super.key, required this.icon, required this.title, this.subtitle, required this.onTap, this.selected = false});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? AppColors.primaryLight : AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.button),
            side: BorderSide(color: selected ? AppColors.primary : AppColors.border, width: selected ? 1.5 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                        color: AppColors.primaryLight, borderRadius: BorderRadius.circular(11)),
                    child: Icon(icon, color: AppColors.primary, size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                      if (subtitle != null)
                        Text(subtitle!,
                            style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
                    ]),
                  ),
                  Icon(selected ? Icons.check_rounded : Icons.chevron_right_rounded,
                      color: selected ? AppColors.primary : AppColors.textDisabled),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// 체크 항목 한 줄 (터치 영역 48dp 이상)
class ChecklistRow extends StatelessWidget {
  const ChecklistRow({super.key, required this.label, required this.checked, this.onChanged, this.trailing});
  final String label;
  final bool checked;
  final ValueChanged<bool>? onChanged;
  final String? trailing;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!checked),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(children: [
            Icon(checked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                size: 26, color: checked ? AppColors.primary : AppColors.textDisabled),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 16, color: AppColors.textBody))),
            if (trailing != null)
              Text(trailing!, style: const TextStyle(fontSize: 13, color: AppColors.emergencyText)),
          ]),
        ),
      );
}

/// 진행 막대 (사용자가 끝낸 할 일의 비율. 사건 해결률이 아님)
class TaskProgressBar extends StatelessWidget {
  const TaskProgressBar({super.key, required this.done, required this.total});
  final int done, total;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: LinearProgressIndicator(
          value: total == 0 ? 0 : done / total,
          minHeight: 10,
          backgroundColor: const Color(0xFFE5E7EB),
          color: AppColors.primary,
        ),
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textPrimary, height: 1.3)),
      );
}
