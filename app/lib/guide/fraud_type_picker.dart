// 처음에 사기 유형을 직접 고르는 창 (선택). 고르면 AI 추정 대신 이 유형으로 안내한다.
// 키는 서버 counsel/fraud_types.py 의 TYPES 와 같아야 한다.
// 이 파일을 빼려면: 이 파일과 상담 화면의 _pickType 만 지우면 된다(안 고르면 AI가 고름).
import 'package:flutter/material.dart';

import '../ui/pixel.dart';

const fraudTypes = <(String, String)>[
  ('secondhand', '중고거래 사기'),
  ('shopping', '가짜 쇼핑몰·직거래 사이트'),
  ('phishing', '보이스피싱 (기관 사칭·대출 빙자)'),
  ('account_takeover', '메신저·SNS 지인 사칭 송금 요구'),
  ('smishing', '스미싱 (문자 속 링크)'),
  ('sextortion', '몸캠피싱 (영상 유포 협박)'),
  ('job_scam', '취업·알바 사기 (통장·카드 넘김 포함)'),
  ('jeonse', '전세사기'),
  ('ticket', '티켓·상품권 사기'),
  ('game_item', '게임 아이템·계정 거래 사기'),
  ('contract', '물품대금·계약금 사기 (업체)'),
  ('invest', '투자·코인 리딩방'),
  ('ponzi', '유사수신·폰지 (고수익 약속 투자 모집)'),
  ('romance', '로맨스 스캠'),
  ('acquaintance_loan', '지인에게 빌려준 돈 (차용 사기)'),
];

/// 이야기 적기의 입력 예시(가상 사건). 고른 유형에 맞춰 보여 준다.
const fraudExamples = <String, String>{
  'secondhand': '중고거래로 35만원 보냈는데 연락이 끊겼어요',
  'shopping': '쇼핑몰에서 12만원을 입금했는데 물건이 안 오고 사이트가 닫혔어요',
  'phishing': '검사라는 사람 전화를 받고 300만원을 보냈어요',
  'account_takeover': '가족인 척하는 메신저를 받고 80만원을 보냈어요',
  'smishing': '택배 문자의 링크를 눌렀더니 모르는 결제가 됐어요',
  'sextortion': '영상통화 뒤에 영상을 퍼뜨리겠다며 돈을 달라고 해요',
  'job_scam': '알바라고 해서 통장과 카드를 보냈는데 계좌가 정지됐어요',
  'jeonse': '전세 계약이 끝났는데 보증금을 못 받고 집주인과 연락이 안 돼요',
  'ticket': '공연 티켓값 20만원을 보냈는데 티켓을 안 보내요',
  'game_item': '게임 아이템값 15만원을 보냈는데 아이템을 안 줘요',
  'contract': '업체에 계약금 200만원을 보냈는데 물건도 환불도 없어요',
  'invest': '리딩방을 믿고 500만원을 넣었는데 출금이 안 돼요',
  'ponzi': '고수익을 준다는 곳에 1000만원을 맡겼는데 지급이 멈췄어요',
  'romance': '온라인에서 사귄 사람에게 150만원을 보냈는데 계속 더 달라고 해요',
  'acquaintance_loan': '지인에게 100만원을 빌려줬는데 거짓 이유였고 안 갚아요',
};

String? fraudTypeLabel(String? key) =>
    fraudTypes.where((t) => t.$1 == key).map((t) => t.$2).firstOrNull;

/// 고른 키를 돌려준다. "잘 모르겠어요"는 '' (AI가 고름), 닫으면 null.
Future<String?> showFraudTypePicker(BuildContext context, {String? current}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Px.paper,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 16), shrinkWrap: true, children: [
            const Text('어떤 사기인가요?', style: TextStyle(fontFamily: Px.title, fontSize: 22)),
            const Text('고르면 그 유형에 맞는 할 일과 도움받을 곳을 먼저 알려 드려요. 몰라도 괜찮아요.',
                style: TextStyle(fontSize: 13, color: Px.sub, height: 1.5)),
            const SizedBox(height: 10),
            for (final t in fraudTypes)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: PixelButton(
                  onTap: () => Navigator.pop(ctx, t.$1),
                  color: t.$1 == current ? Px.blueSoft : Colors.white,
                  minHeight: 44,
                  shadow: 0,
                  border: 2,
                  child: Text(t.$2, style: const TextStyle(fontSize: 14)),
                ),
              ),
            PixelButton(
              onTap: () => Navigator.pop(ctx, ''),
              minHeight: 44,
              shadow: 0,
              border: 2,
              alignment: Alignment.center,
              child: const Text('잘 모르겠어요 (상담사가 알아서 분류)', style: TextStyle(fontSize: 14, color: Px.sub)),
            ),
          ]),
        ),
      ),
    );
