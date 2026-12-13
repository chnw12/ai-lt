import 'package:flutter/material.dart';

import 'counsel/counsel_screen.dart';
import 'screens/draft_box_screen.dart';
import 'widgets/app_bottom_nav.dart';
import 'data/case_db.dart';
import 'data/case_repository.dart';
import 'screens/case_input_screen.dart';
import 'screens/case_list_screen.dart';
import 'screens/save_slots.dart';
import 'ui/pixel.dart';

/// 홈 화면에서 부르는 입구들. 화면 이동은 모두 도트 와이프(pxPush)로.
///   상담 시작하기:          openCounsel(context)
///   이어하기 (불러오기):    showSaveSlots(context)  → 저장 슬롯 창
///   사건 적기:              openNewCase(context)
///   사건 관리(지우기):      openCaseList(context)
Future<CaseRepository> _repo() async => CaseRepository(await CaseDb.open());

Future<void> openNewCase(BuildContext context) async {
  final repo = await _repo();
  if (!context.mounted) return;
  await pxPush(context, (_) => CaseInputScreen(repo: repo));
}

Future<void> openCaseList(BuildContext context) async {
  final repo = await _repo();
  if (!context.mounted) return;
  await pxPush(context, (_) => CaseListScreen(repo: repo));
}

/// 홈의 "이어하기 (불러오기)": 게임 저장 슬롯처럼 사건을 골라 상담을 이어간다.
Future<void> showSaveSlots(BuildContext context) async {
  final CaseRepository repo;
  try {
    repo = await _repo();
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장된 기록을 열지 못했어요: $e')));
    return;
  }
  if (!context.mounted) return;
  await showSaveSlotDialog(context, repo);
}

/// 홈의 "상담 시작하기" 버튼. caseId 를 주면 그 사건 기록(가린 상태)을 같이 보낸다.
Future<void> openCounsel(BuildContext context, {int? caseId, bool textOnly = false}) async {
  final repo = await _repo();
  if (!context.mounted) return;
  await pxPush(context, (_) => CounselScreen(repo: repo, caseId: caseId, startTextOnly: textOnly));
}

/// 하단 메뉴 "서류 작성": 서류함(저장한 서류 목록 + 새 서류 만들기)
Future<void> openDocs(BuildContext context) async {
  final repo = await _repo();
  if (!context.mounted) return;
  await pxPush(context, (_) => DraftBoxScreen(repo: repo));
}

/// 하단 메뉴 4칸이 가는 곳 (모든 메뉴 화면이 같은 규칙을 쓴다).
/// 홈은 맨 처음 화면으로 돌아가고, 나머지는 지금 화면 위에 연다.
void goTab(BuildContext context, AppTab current, AppTab to) {
  if (to == current) return;
  switch (to) {
    case AppTab.home:
      Navigator.of(context).popUntil((r) => r.isFirst);
    case AppTab.cases:
      showSaveSlots(context);
    case AppTab.counsel:
      openCounsel(context);
    case AppTab.docs:
      openDocs(context);
  }
}
