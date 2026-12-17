import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'case_feature_entry.dart';
import 'counsel/counsel_screen.dart';
import 'data/case_db.dart';
import 'data/case_repository.dart';
import 'data/models.dart';
import 'screens/case_record_screen.dart';
import 'qa/qa_screen.dart';
import 'screens/emergency_screen.dart';
import 'theme/app_colors.dart';
import 'ui/pixel.dart';
import 'widgets/app_bottom_nav.dart';
import 'widgets/app_buttons.dart';
import 'widgets/info_widgets.dart';
import 'widgets/pixel_office_banner.dart';

/// 다른 화면에서 홈으로 돌아오면 최근 사건 카드를 다시 읽는다
final homeObserver = RouteObserver<ModalRoute<void>>();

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
        navigatorObservers: [homeObserver],
        home: const HomeScreen(),
      );
}

/// 홈: 제목 · 작은 도트 상담실 · 긴급 대응 · 새 상담 · 최근 사건 · 질문 · 하단 메뉴
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.repo});
  final CaseRepository? repo; // 테스트용. 없으면 기기 DB를 연다

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with RouteAware {
  CaseRepository? _repo;
  CaseRecord? _recent;
  int _files = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) homeObserver.subscribe(this, route);
  }

  @override
  void didPopNext() => _load();

  @override
  void dispose() {
    homeObserver.unsubscribe(this);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final repo = widget.repo ?? CaseRepository(await CaseDb.open());
      final cases = await repo.listCases();
      final recent = cases.isEmpty ? null : cases.first;
      final files = recent == null ? 0 : (await repo.evidence.list(recent.id!)).length;
      if (mounted) {
        setState(() {
          _repo = repo;
          _recent = recent;
          _files = files;
        });
      }
    } catch (_) {
      // 기록을 못 열면 최근 사건 카드만 빠진다 (내 사건에서 다시 확인)
    }
  }

  Widget _recentCard(CaseRecord c) => InformationCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(c.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
          const SizedBox(height: 4),
          Text('${c.stage.label} · ${c.updatedAt.month}월 ${c.updatedAt.day}일 저장',
              style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
          if (_files > 0)
            Text('증거 $_files개 보관 중',
                style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: SecondaryButton(
                    label: '이어서 상담',
                    onPressed: () => pxPush(context, (_) => CounselScreen(repo: _repo, caseId: c.id)))),
            const SizedBox(width: 8),
            Expanded(
                child: SecondaryButton(
                    label: '기록 보기',
                    onPressed: () => pxPush(context, (_) => CaseRecordScreen(repo: _repo!, caseId: c.id!)))),
          ]),
        ]),
      );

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
                  subtitle: '방금 속았다면 먼저 · 112 · 은행 연락',
                  onPressed: () => pxPush(context, (_) => const EmergencyScreen()),
                ),
                const SizedBox(height: 12),
                PrimaryButton(
                  label: '새로운 사건 상담하기',
                  arrow: true,
                  onPressed: () => openCounsel(context),
                ),
                if (_recent != null) ...[const SizedBox(height: 12), _recentCard(_recent!)],
                const SizedBox(height: 12),
                // 5주차: 일반 법률 질문 (빼려면 이 버튼과 qa/ 폴더만 지우면 됨)
                SelectionCard(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: '간단한 질문하기',
                  onTap: () => pxPush(context, (_) => const QaScreen()),
                ),
              ]),
            ),
          ),
          AppBottomNav(
            current: AppTab.home,
            onTap: (t) => goTab(context, AppTab.home, t),
          ),
        ]),
      ),
    );
  }
}
