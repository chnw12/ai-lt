import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'case_feature_entry.dart';
import 'qa/qa_screen.dart';
import 'ui/dot_scenes.dart';
import 'ui/pixel.dart';

void main() => runApp(const AiLtApp());

class AiLtApp extends StatelessWidget {
  const AiLtApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'AI 변호인단',
        debugShowCheckedModeBanner: false,
        theme: pixelTheme(),
        // 날짜 고르기·복사 메뉴 같은 기본 화면을 한국어로
        locale: const Locale('ko', 'KR'),
        supportedLocales: const [Locale('ko', 'KR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const HomeScreen(),
      );
}

/// 홈 (목업 1번, Main.dc.html): 도시 낮 풍경 도트 + 둠칫둠칫 캐릭터
/// "상담 시작하기" 1개 + 그 아래 "이어하기 (불러오기)" (게임 저장 슬롯 방식)
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFA3BFEB),
      body: Stack(children: [
        const Positioned.fill(child: HomeBackdrop()),
        SafeArea(
          child: LayoutBuilder(builder: (context, c) {
            final short = c.maxHeight < 640;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: c.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
                          decoration: pxBox(border: 4, shadow: 5),
                          child: const Text('AI 변호인단',
                              style: TextStyle(
                                  fontFamily: Px.title,
                                  fontSize: 40,
                                  letterSpacing: 2,
                                  color: Px.ink)),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Center(
                        child: Container(
                          color: Px.ink,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          child: const Text('사기 피해 절차 안내 · 법률 자문이 아니에요',
                              style: TextStyle(fontSize: 13, color: Colors.white)),
                        ),
                      ),
                      SizedBox(height: short ? 24 : 96),
                      Center(child: GuideDancer(size: short ? 96 : 120)),
                      SizedBox(height: short ? 20 : 40),
                      PixelButton(
                        onTap: () => openCounsel(context),
                        minHeight: 72,
                        shadow: 4,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                        child: const Row(children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('상담 시작하기',
                                    style: TextStyle(
                                        fontFamily: Px.title, fontSize: 26, color: Px.ink)),
                                SizedBox(height: 2),
                                Text('상담사와 1:1로 이야기해요 · 상담 중에 "글로만 보기"로 바꿀 수 있어요',
                                    style: TextStyle(fontSize: 13, color: Px.sub)),
                              ],
                            ),
                          ),
                          Text('▶',
                              style: TextStyle(fontFamily: Px.title, fontSize: 22, color: Px.ink)),
                        ]),
                      ),
                      const SizedBox(height: 14),
                      PixelButton(
                        onTap: () => showSaveSlots(context),
                        color: Px.blue,
                        minHeight: 52,
                        shadow: 4,
                        alignment: Alignment.center,
                        child: const Text('이어하기 (불러오기)',
                            style:
                                TextStyle(fontFamily: Px.title, fontSize: 20, color: Colors.white)),
                      ),
                      const SizedBox(height: 14),
                      // 5주차: 일반 법률 질문 (빼려면 이 버튼과 qa/ 폴더만 지우면 됨)
                      PixelButton(
                        onTap: () => pxPush(context, (_) => const QaScreen()),
                        minHeight: 48,
                        shadow: 4,
                        alignment: Alignment.center,
                        child: const Text('궁금한 것만 물어보기',
                            style: TextStyle(fontFamily: Px.title, fontSize: 19, color: Px.ink)),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      ]),
    );
  }
}
