import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

enum AppTab { home, cases, counsel, docs }

/// 하단 메뉴 4칸: 홈 · 내 사건 · 상담 · 서류 작성
class AppBottomNav extends StatelessWidget {
  const AppBottomNav({super.key, required this.current, required this.onTap});
  final AppTab current;
  final ValueChanged<AppTab> onTap;

  static const _items = [
    (AppTab.home, Icons.home_outlined, Icons.home_rounded, '홈'),
    (AppTab.cases, Icons.folder_outlined, Icons.folder_rounded, '내 사건'),
    (AppTab.counsel, Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded, '상담'),
    (AppTab.docs, Icons.description_outlined, Icons.description_rounded, '서류 작성'),
  ];

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
            color: AppColors.surface, border: Border(top: BorderSide(color: AppColors.divider))),
        child: SafeArea(
          top: false,
          child: Row(children: [
            for (final (tab, off, on, label) in _items)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: tab == current,
                  child: InkWell(
                    onTap: () => onTap(tab),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(tab == current ? on : off,
                            size: 26, color: tab == current ? AppColors.primary : AppColors.textSecondary),
                        const SizedBox(height: 2),
                        Text(label,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: tab == current ? FontWeight.w700 : FontWeight.w500,
                                color: tab == current ? AppColors.primary : AppColors.textSecondary)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}
