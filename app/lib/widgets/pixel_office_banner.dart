import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../ui/dot_scenes.dart';

/// 작은 가로형 도트 상담실 배너 (높이 70~110dp, 보통 90).
/// 기존 [CounselRoom] 도트 장면을 가로로 잘라 보여준다. 캐릭터는 배너 안에서만 나온다.
class PixelOfficeBanner extends StatelessWidget {
  const PixelOfficeBanner({super.key, this.height = 90, this.mood = CounselorMood.idle, this.nodKey = 0});
  final double height;
  final CounselorMood mood;
  final int nodKey; // 바뀔 때마다 상담사가 끄덕임

  @override
  Widget build(BuildContext context) {
    final h = height.clamp(70.0, 110.0).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.banner),
      child: Container(
        height: h,
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(AppRadius.banner),
        ),
        // 390x392 도트 장면에서 상담사 머리~책상(y 118~286)만 보이게. 캐릭터는 작게, 잘리지 않게.
        child: LayoutBuilder(builder: (context, c) {
          const top = 118.0, visible = 168.0;
          final scale = h / visible;
          final sceneW = CounselRoom.designW * scale;
          return Stack(clipBehavior: Clip.hardEdge, children: [
            Positioned(
              left: 0,
              right: 0,
              top: -top * scale,
              height: CounselRoom.designH * scale,
              child: CounselRoomFill(floorTop: 270 * scale),
            ),
            Positioned(
              left: (c.maxWidth - sceneW) / 2,
              top: -top * scale,
              width: sceneW,
              height: CounselRoom.designH * scale,
              child: FittedBox(
                child: SizedBox(
                  width: CounselRoom.designW,
                  height: CounselRoom.designH,
                  child: CounselRoom(mood: mood, nodKey: nodKey),
                ),
              ),
            ),
          ]);
        }),
      ),
    );
  }
}
