// 서류 초안 틀 테스트 (가상 사건만)
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/docs/doc_templates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final facts = DocFacts(
    stage: CaseStage.trial,
    amount: 350000,
    timeline: [
      TimelineEvent(date: DateTime(2026, 11, 2), content: '중고거래 앱에서 35만원 입금 (가상)'),
      TimelineEvent(content: '판결 선고', planned: true),
    ],
    evidence: [
      EvidenceItem(label: '채팅 캡처'),
      EvidenceItem(label: '입금 확인증', have: false),
    ],
  );

  test('단계별 추천 서류', () {
    expect(recommendedDocs(CaseStage.trial, procedure: 'criminal'), {DocKind.plea, DocKind.restitution});
    expect(recommendedDocs(CaseStage.police, notice: true), {DocKind.objection});
    expect(recommendedDocs(CaseStage.beforeReport), {DocKind.statement});
  });

  test('배상명령: 금액·지난 일만 파란 줄, 빠진 증거·이름은 노란 칸', () {
    final paras = buildDraft(DocKind.restitution, facts, {'agree': ['아직 없어요']});
    final chat = paras.expand((p) => p.segs).where((s) => s.kind == SegKind.chat).map((s) => s.text);
    final blank = paras.expand((p) => p.segs).where((s) => s.kind == SegKind.blank).map((s) => s.text);
    expect(chat, contains('350,000원'));
    expect(chat.any((t) => t.contains('2026년 11월 2일')), isTrue);
    expect(chat.any((t) => t.contains('판결 선고')), isFalse); // 예정 항목은 안 넣음
    expect(blank.any((t) => t.contains('입금 확인증')), isTrue);
    expect(blank.any((t) => t.contains('내 이름')), isTrue);
  });

  test('배상명령: 법 제26조 필수 항목이 모두 있다', () {
    final text = draftPlainText(DocKind.restitution, buildDraft(DocKind.restitution, facts, {}));
    for (final w in ['사건번호·사건명', '법원:', '신청인(피해자)', '피고인:', '배상의 대상과 내용', '청구 금액', '서명 또는 날인']) {
      expect(text, contains(w));
    }
  });

  test('탄원서: 답 안 한 질문은 빈칸으로 남는다', () {
    final text = draftPlainText(DocKind.plea, buildDraft(DocKind.plea, facts, {}));
    expect(text, startsWith('탄 원 서'));
    expect(text, contains('[피해 뒤 달라진 생활을 적어 주세요]'));
    expect(text, contains('[사과·피해 회복 여부를 적어 주세요]'));
  });

  test('기록이 없으면 상담에서 적은 말을 쓴다', () {
    const f = DocFacts(saidInCounsel: ['어제 35만원 보냈어요 (가상)']);
    final text = draftPlainText(DocKind.statement, buildDraft(DocKind.statement, f, {}));
    expect(text, contains('어제 35만원 보냈어요 (가상)'));
  });

  test('금액 표기', () {
    expect(won(350000), '350,000원');
    expect(won(1000), '1,000원');
    expect(won(999), '999원');
  });
}
