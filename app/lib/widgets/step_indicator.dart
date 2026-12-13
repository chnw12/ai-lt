import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 서류 작성 단계 표시: ① 고르기 ─ ② 확인 ─ ③ 초안
class StepIndicator extends StatelessWidget {
  const StepIndicator({super.key, required this.current, this.labels = const ['고르기', '확인', '초안']});
  final int current; // 0부터
  final List<String> labels;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${labels.length}단계 중 ${current + 1}단계, ${labels[current.clamp(0, labels.length - 1)]}',
        child: Row(children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0)
              Expanded(
                  child: Container(
                      height: 2, color: i <= current ? AppColors.primary : AppColors.border)),
            Column(mainAxisSize: MainAxisSize.min, children: [
              CircleAvatar(
                radius: 13,
                backgroundColor: i <= current ? AppColors.primary : AppColors.disabled,
                child: i < current
                    ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
                    : Text('${i + 1}',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: i <= current ? Colors.white : AppColors.textSecondary)),
              ),
              const SizedBox(height: 2),
              Text(labels[i],
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: i == current ? FontWeight.w700 : FontWeight.w400,
                      color: i == current ? AppColors.textPrimary : AppColors.textSecondary)),
            ]),
          ],
        ]),
      );
}
