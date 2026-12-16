// AI 답변을 기다리는 동안(그리고 AI 가 실패했을 때) 먼저 보여 주는 기본 안내.
// 앱 안에 적어 둔 글이라 인터넷·AI 없이 바로 뜬다. AI 답변이 아니라는 것을 맨 위에 밝히고,
// 기한 숫자·조문 번호·결과 예측은 적지 않는다. 지급정지는 전기통신금융사기일 때의 절차라 조건을 붙인다.
import 'package:flutter/material.dart';

import '../data/models.dart';
import '../guide/help_agencies.dart';
import '../theme/app_colors.dart';
import '../widgets/info_widgets.dart';

const _telecom = {'phishing', 'account_takeover', 'smishing'};
const _trade = {'secondhand', 'shopping', 'ticket', 'game_item', 'contract'};
const _money = {'acquaintance_loan', 'jeonse'};

class BasicGuideContent {
  const BasicGuideContent(this.steps, this.evidence, this.prevent);
  final List<String> steps;
  final List<String> evidence;
  final List<String> prevent;
}

BasicGuideContent basicGuideFor(CaseStage stage, String? fraudType) {
  final steps = <String>[
    ...switch (stage) {
      CaseStage.beforeReport => [
          if (_telecom.contains(fraudType)) ...[
            '돈을 보낸 은행이나 112에 바로 전화해 상대 계좌의 지급정지를 요청하세요.',
            '그다음 경찰에 피해 사실을 신고하세요.',
          ] else if (_trade.contains(fraudType)) ...[
            '증거를 챙긴 뒤 경찰서나 사이버범죄 신고시스템(ecrm.police.go.kr)에 신고하세요.',
            '물건을 사고팔다 속은 경우는 은행 지급정지 대상이 아닐 수 있어요. 되는지는 은행에 물어보세요.',
          ] else if (_money.contains(fraudType)) ...[
            '언제, 얼마를, 무슨 약속으로 건넸는지 날짜순으로 적어 두세요.',
            '돈 문제는 민사 절차일 수도, 형사 고소일 수도 있어요. 대한법률구조공단(132)에 먼저 물어볼 수 있어요.',
          ] else ...[
            '급하면 112에 먼저 신고하세요.',
            '전화·문자·메신저로 누군가를 사칭한 사람에게 속아 보냈다면 은행에 지급정지가 되는지 바로 물어보세요.',
          ],
        ],
      CaseStage.police => [
          '사건번호와 담당 수사관 연락처를 적어 두세요.',
          '새로 생긴 증거는 담당 수사관에게 내세요.',
          '경찰에서 온 문자나 통지서는 지우지 말고, 받은 날짜를 적어 두세요.',
        ],
      CaseStage.prosecution => [
          '받은 통지서의 제목(기소·불기소 등)과 받은 날짜를 확인하세요.',
          '통지서에 적힌 기한과 내는 곳을 먼저 확인하세요.',
        ],
      CaseStage.trial => [
          '재판 날짜와 사건번호를 확인해 두세요.',
          '형사재판인지 민사재판인지 확인하세요. 할 수 있는 일이 달라요.',
          '모르는 절차는 법원 민원실이나 대한법률구조공단(132)에 물어보세요.',
        ],
      CaseStage.afterVerdict => [
          '판결문이나 결정문을 챙기고 받은 날짜를 적어 두세요.',
          '다음 절차와 기한은 법원 민원실이나 대한법률구조공단(132)에 확인하세요.',
        ],
    },
  ];
  final evidence = <String>[
    '상대와 나눈 문자·메신저·통화 기록 (지우기 전에 캡처)',
    '이체 확인증이나 거래 내역',
    if (_trade.contains(fraudType)) '판매 글, 상품 설명, 상대 아이디',
    if (_telecom.contains(fraudType)) '상대가 보낸 링크, 설치하라고 한 앱 이름, 걸려 온 번호',
    if (fraudType == 'acquaintance_loan') '차용증, 갚겠다고 한 말이 담긴 대화',
    if (fraudType == 'jeonse') '임대차 계약서, 등기부등본, 전입·확정일자 자료',
    if (stage != CaseStage.beforeReport) '경찰·검찰·법원에서 받은 문자와 서류',
  ];
  final prevent = <String>[
    '돈을 더 보내지 마세요. "보내야 돌려준다"는 말도 따르지 마세요.',
    '피해금을 찾아 주겠다며 수수료를 요구하는 연락은 또 다른 사기일 수 있어요.',
    '비밀번호·인증번호·신분증 사진은 누구에게도 보내지 마세요.',
    if (_telecom.contains(fraudType)) '낯선 앱을 깔았다면 인터넷을 끄고, 신고 전화는 다른 폰으로 하세요.',
  ];
  return BasicGuideContent(steps, evidence, prevent);
}

class BasicGuide extends StatelessWidget {
  const BasicGuide({super.key, required this.stage, this.fraudType});
  final CaseStage stage;
  final String? fraudType;

  Widget _section(String title, List<String> lines) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('· $l', style: const TextStyle(fontSize: 15, height: 1.55)),
            ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final c = basicGuideFor(stage, fraudType);
    return InformationCard(
      color: AppColors.surfaceWarm,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('기본 안내',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
        const SizedBox(height: 4),
        const Text('앱에 미리 적어 둔 일반 안내예요. AI 답변이 아니고, 내 사건에 맞춰 확인한 내용도 아니에요.',
            style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.textSecondary)),
        _section('먼저 할 일', c.steps),
        _section('준비할 증거', c.evidence),
        _section('추가 피해 막기', c.prevent),
        const SizedBox(height: 14),
        const Text('긴급 신고·상담 기관',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
        const SizedBox(height: 6),
        HelpAgencies(stage: stage, flat: true),
      ]),
    );
  }
}
