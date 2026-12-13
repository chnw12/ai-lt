import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ai_lt/main.dart';
import 'package:ai_lt/screens/emergency_screen.dart';
import 'package:ai_lt/theme/app_colors.dart';
import 'package:ai_lt/widgets/pixel_office_banner.dart';

Widget _wrap(Widget w) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true, size: Size(360, 800)),
        child: w,
      ),
    );

void main() {
  testWidgets('홈: 긴급 대응이 상담 시작하기보다 위에 있고 세 가지 입구와 하단 메뉴가 있다', (t) async {
    await t.binding.setSurfaceSize(const Size(360, 800));
    await t.pumpWidget(_wrap(const HomeScreen()));
    await t.pump();
    final em = t.getTopLeft(find.text('긴급 대응')).dy;
    final start = t.getTopLeft(find.text('상담 시작하기')).dy;
    expect(em < start, isTrue);
    expect(find.text('이어하기 (불러오기)'), findsOneWidget);
    expect(find.text('궁금한 것만 물어보기'), findsOneWidget);
    for (final l in ['홈', '내 사건', '상담', '서류 작성']) {
      expect(find.text(l), findsOneWidget);
    }
  });

  testWidgets('도트 배너는 70~110dp 안에서만 커진다', (t) async {
    await t.pumpWidget(_wrap(const Column(children: [PixelOfficeBanner(height: 300)])));
    await t.pump();
    final h = t.getSize(find.byType(PixelOfficeBanner)).height;
    expect(h, 110);
  });

  testWidgets('긴급 대응: 처음엔 체크가 모두 비어 있고, 누른 것만 체크되며, 112 를 건다', (t) async {
    String? dialed;
    await t.pumpWidget(_wrap(EmergencyScreen(dial: (n) async => dialed = n)));
    await t.pump();
    expect(find.byIcon(Icons.check_box_rounded), findsNothing);
    expect(find.byIcon(Icons.check_box_outline_blank_rounded), findsNWidgets(3));
    await t.tap(find.text('추가 송금 멈추기'));
    await t.pump();
    expect(find.byIcon(Icons.check_box_rounded), findsOneWidget);
    await t.tap(find.text('112 긴급 신고'));
    await t.pump();
    expect(dialed, '112');
  });

  test('주 버튼 색은 청록 #006B68', () {
    expect(AppColors.primary.toARGB32(), 0xFF006B68);
  });
}

