// 서류 초안 틀 (목업 7번, Doc-Draft.dc.html).
// 지금은 AI 없이 기기 안에서 양식 틀에 "상담에서 들은 말"과 "사건 기록"만 채운다.
// 서버로 아무것도 보내지 않는다. 이름·사건번호는 노란 빈칸으로 남기고 사용자가 직접 채운다.
// (5주차: 사용자가 원하면 "AI로 문장 다듬기"로 본문만 서버 /draft 에 보냄)
import '../data/models.dart';

enum DocKind {
  plea('엄벌 탄원서', '탄 원 서', '재판 중 · 판사에게 내가 입은 피해와 마음을 전하는 글'),
  restitution('배상명령 신청서', '배상명령신청서', '재판 중 · 형사재판에서 피해금도 함께 돌려 달라고 신청 · 신청 기한은 법령 조회 값으로만 안내'),
  statement('진술서 (피해 경위서)', '진 술 서', '고소 전·수사 중 · 있었던 일을 날짜순으로 정리해 경찰에 내는 글'),
  objection('이의신청서', '이의신청서', '불송치 통지를 받았을 때 · 다시 살펴 달라고 신청하는 글');

  const DocKind(this.label, this.title, this.when);
  final String label;
  final String title; // 서류 맨 위 제목
  final String when;
}

/// 지금 단계에 맞는 추천 서류 (목업: 재판 중이면 탄원서·배상명령, 불송치 통지면 이의신청서)
Set<DocKind> recommendedDocs(CaseStage stage, {bool notice = false}) {
  if (notice && stage == CaseStage.police) return {DocKind.objection};
  return switch (stage) {
    CaseStage.trial => {DocKind.plea, DocKind.restitution},
    CaseStage.beforeReport || CaseStage.police => {DocKind.statement},
    CaseStage.prosecution || CaseStage.afterVerdict => {DocKind.statement},
  };
}

/// 상담에서 못 들은 것만 버튼으로 묻는 질문
class DocQuestion {
  const DocQuestion(this.id, this.q, this.options, {this.multi = false});
  final String id;
  final String q;
  final List<String> options;
  final bool multi;
}

const _agree =
    DocQuestion('agree', '상대방에게 사과를 받거나 돈을 돌려받은 적이 있나요?', ['아직 없어요', '일부 받았어요', '합의하는 중이에요']);

List<DocQuestion> questionsFor(DocKind k, {int? amount}) => switch (k) {
      DocKind.plea => const [
          DocQuestion('life', '이 일 뒤로 생활이 어떻게 달라졌나요? (여러 개 골라도 돼요)',
              ['생활비가 부족해졌어요', '잠을 잘 못 자요', '사람을 믿기 어려워졌어요', '일에 집중이 안 돼요'],
              multi: true),
          _agree,
        ],
      DocKind.restitution => [
        DocPara([
          const Seg('배상의 대상과 내용: 피고인의 범죄로 입은 피해 '),
          Seg('[피해 내용 · 치료비·위자료 등 적어 주세요]', SegKind.blank),
        ]),
        DocPara([
          const Seg('청구 금액: '),
          f.amount == null || one('amount') == '다른 비용도 있어요'
              ? const Seg('[청구할 금액]', SegKind.blank)
              : Seg(won(f.amount!), SegKind.chat),
          const Seg(' (피고인은 신청인에게 위 금액을 지급하라는 배상명령을 구합니다.)'),
        ]),
        const DocPara([Seg('신청 이유')]),
        story,
        agree == null
            ? const DocPara([Seg('[변제·합의 여부를 적어 주세요]', SegKind.blank)])
            : DocPara([Seg(agree, SegKind.chat)]),
        DocPara([
          const Seg('첨부 자료(증거서류): '),
          if (have.isNotEmpty) Seg(have.join(', '), SegKind.chat),
          for (final m in missing) ...[const Seg(', '), Seg('[$m · 아직 없음]', SegKind.blank)],
          if (have.isEmpty && missing.isEmpty) const Seg('[첨부할 자료]', SegKind.blank),
        ]),
      ],
    DocKind.objection => [
        const DocPara([Seg('불송치 결정에 대하여 다음과 같이 이의를 신청합니다.')]),
        story,
        const DocPara([Seg('불송치 이유: '), Seg('[통지서에 적힌 이유를 옮겨 적어 주세요]', SegKind.blank)]),
        const DocPara([Seg('다시 살펴 주셨으면 하는 점: '), Seg('[내 생각을 적어 주세요]', SegKind.blank)]),
      ],
    DocKind.statement => [
        story,
        DocPara([
          const Seg('증거: '),
          if (have.isNotEmpty) Seg(have.join(', '), SegKind.chat),
          for (final m in missing) ...[const Seg(', '), Seg('[$m]', SegKind.blank)],
          if (have.isEmpty && missing.isEmpty) const Seg('[가지고 있는 증거]', SegKind.blank),
        ]),
        const DocPara([Seg('위 내용은 사실과 다름이 없습니다.')]),
      ],
  };

  const end = [
    DocPara([
      Seg('20'),
      Seg('[  ]', SegKind.blank),
      Seg('년 '),
      Seg('[  ]', SegKind.blank),
      Seg('월 '),
      Seg('[  ]', SegKind.blank),
      Seg('일'),
    ], right: true),
    DocPara([Seg('작성자 '), Seg('[내 이름]', SegKind.blank), Seg(' (서명)')], right: true),
  ];
  const endRest = [
    DocPara([Seg('신청인 '), Seg('[내 이름]', SegKind.blank), Seg(' (서명 또는 날인)')], right: true),
  ];
  return [...head, ...body, ...(k == DocKind.restitution ? [end.first, ...endRest] : end)];
}

String draftPlainText(DocKind k, List<DocPara> paras) =>
    '${k.title}\n\n${paras.map((p) => p.plain).join('\n\n')}';
