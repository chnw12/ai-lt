import 'package:flutter/material.dart';

import 'counsel/counsel_screen.dart';
import 'data/case_db.dart';
import 'data/case_repository.dart';
import 'screens/case_input_screen.dart';
import 'screens/case_list_screen.dart';

/// 홈 화면에서 부르는 입구 두 개.
///   상담 시작 전 사건 적기:  openNewCase(context)
///   이어하기 버튼:          openCaseList(context)
Future<CaseRepository> _repo() async => CaseRepository(await CaseDb.open());

Future<void> openNewCase(BuildContext context) async {
  final repo = await _repo();
  if (!context.mounted) return;
  await Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => CaseInputScreen(repo: repo)));
}

Future<void> openCaseList(BuildContext context) async {
  final repo = await _repo();
  if (!context.mounted) return;
  await Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => CaseListScreen(repo: repo)));
}

/// 홈의 "상담 시작하기" 버튼. caseId 를 주면 그 사건 기록(가린 상태)을 같이 보낸다.
Future<void> openCounsel(BuildContext context, {int? caseId, bool textOnly = false}) async {
  final repo = await _repo();
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          CounselScreen(repo: repo, caseId: caseId, startTextOnly: textOnly)));
}
