import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// 접고 펼치는 카드 (법률 근거, 도움받을 곳, AI 처리 설명 …). 터치 영역 48dp 이상.
class FoldCard extends StatefulWidget {
  const FoldCard({super.key, required this.title, required this.child, this.summary, this.initiallyOpen = false});
  final String title;
  final String? summary;
  final Widget child;
  final bool initiallyOpen;

  @override
  State<FoldCard> createState() => _FoldCardState();
}

class _FoldCardState extends State<FoldCard> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            button: true,
            expanded: _open,
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(children: [
                    Expanded(
                      child: Text(widget.title,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                    ),
                    if (widget.summary != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(widget.summary!,
                            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                      ),
                    Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        color: AppColors.textSecondary),
                  ]),
                ),
              ),
            ),
          ),
          if (_open)
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 14), child: widget.child),
        ]),
      );
}
