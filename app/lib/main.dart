import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'case_feature_entry.dart';
import 'qa/qa_screen.dart';
import 'docs/doc_templates.dart';
import 'screens/doc_draft_screen.dart';
import 'screens/emergency_screen.dart';
import 'theme/app_colors.dart';
import 'ui/pixel.dart';
import 'widgets/app_bottom_nav.dart';
import 'widgets/app_buttons.dart';
import 'widgets/info_widgets.dart';
import 'widgets/pixel_office_banner.dart';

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

/// 홈 (리디자인): 제목 · 작은 도트 상담실 배너 · 긴급 대응 · 상담 시작 · 이어하기 · 궁금한 것 · 하단 메뉴
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Row(children: [
                  Icon(Icons.balance_rounded, size: 30, color: AppColors.textPrimary),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text('AI 변호인단',
                        style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                            letterSpacing: -0.3)),
                  ),
                ]),
                const SizedBox(height: 6),
                const Text('사기 피해 절차 안내 · 법률 자문이 아니에요',
                    style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
                const SizedBox(height: 16),
                const PixelOfficeBanner(height: 100),
                const SizedBox(height: 20),
                EmergencyButton(
                  label: '긴급 대응',
                  subtitle: '방금 속았다면 먼저 · 112 · 지급정지',
                  onPressed: () => pxPush(context, (_) => const EmergencyScreen()),
                ),
                const SizedBox(height: 12),
                PrimaryButton(
                  label: '상담 시작하기',
                  subtitle: '상담사와 1:1로 이야기해요',
                  arrow: true,
                  onPressed: () => openCounsel(context),
                ),
                const SizedBox(height: 12),
                SelectionCard(
                  icon: Icons.folder_open_rounded,
                  title: '이어하기 (불러오기)',
                  onTap: () => showSaveSlots(context),
                ),
                const SizedBox(height: 12),
                // 5주차: 일반 법률 질문 (빼려면 이 버튼과 qa/ 폴더만 지우면 됨)
                SelectionCard(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: '궁금한 것만 물어보기',
                  onTap: () => pxPush(context, (_) => const QaScreen()),
                ),
              ]),
            ),
          ),
          AppBottomNav(
            current: AppTab.home,
            onTap: (t) {
              switch (t) {
                case AppTab.home:
                  break;
                case AppTab.cases:
                  showSaveSlots(context);
                case AppTab.counsel:
                  openCounsel(context);
                case AppTab.docs:
                  pxPush(context, (_) => const DocDraftScreen(facts: DocFacts()));
              }
            },
          ),
        ]),
      ),
    );
  }
}
