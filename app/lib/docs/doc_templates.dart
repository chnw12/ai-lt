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

/// 서류 추천 결과. ask 가 true 면 민사(돈 돌려받는 소송)인지 형사(고소·형사재판)인지 먼저 물어야 한다.
class DocReco {
  const DocReco(this.docs, {this.ask = false});
  final Set<DocKind> docs;
  final bool ask;
}

/// 돈 문제(민사)로도 갈 수 있는 유형. 서버 counsel/doc_reco.py 의 CIVIL_POSSIBLE 과 같아야 한다.
const civilPossibleTypes = {'acquaintance_loan', 'contract', 'jeonse'};

/// 서버 counsel/doc_reco.py 와 같은 규칙 (골든 파일 server/tests/doc_reco_cases.json 으로 서로 맞춰 본다).
/// - 불송치 통지(경찰 단계) → 이의신청서. 전세사기피해자 결정 이의신청은 앱 서류가 아니다(외부).
/// - 민사로 확인되면 앱이 만드는 서류는 추천하지 않는다.
/// - 민사로 갈 수 있는 유형인데 경찰·검찰 단계가 아니고 민사/형사를 모르면 추천을 보류하고 묻는다.
/// - 유형을 모르면(옛 저장 사건) 재판 단계에서만 되묻고, 그 밖의 단계는 단계만 본다.
DocReco recommendDocs(CaseStage stage, {bool notice = false, String? fraudType, String? procedure}) {
  if (notice && stage == CaseStage.police) return const DocReco({DocKind.objection});
  if (procedure == 'civil') return const DocReco({});
  final criminalStage = stage == CaseStage.police || stage == CaseStage.prosecution;
  if (procedure == null && fraudType != null && civilPossibleTypes.contains(fraudType) && !criminalStage) {
    return const DocReco({}, ask: true);
  }
  if (procedure == null && stage == CaseStage.trial && (fraudType == null || fraudType == 'other')) {
    return const DocReco({}, ask: true); // 유형을 몰라 민사인지 형사재판인지 알 수 없다
  }
  return switch (stage) {
    CaseStage.trial => const DocReco({DocKind.plea, DocKind.restitution}),
    _ => const DocReco({DocKind.statement}),
  };
}

/// 지금 단계에 맞는 추천 서류 (목업: 재판 중이면 탄원서·배상명령, 불송치 통지면 이의신청서)
Set<DocKind> recommendedDocs(CaseStage stage, {bool notice = false, String? fraudType, String? procedure}) =>
    recommendDocs(stage, notice: notice, fraudType: fraudType, procedure: procedure).docs;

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
          DocQuestion(
              'amount',
              amount == null
                  ? '돌려받고 싶은 금액을 사건 기록에 적어 두셨나요?'
                  : '돌려받고 싶은 금액이 사건 기록의 ${won(amount)}이 맞나요?',
              amount == null ? const ['아직 안 적었어요'] : const ['네, 맞아요', '다른 비용도 있어요']),
          _agree,
        ],
      DocKind.objection => const [
          DocQuestion('more', '통지서에 적힌 이유를 반박할 자료가 더 있나요?', ['새 증거가 있어요', '아직 없어요']),
        ],
      DocKind.statement => const [
          DocQuestion('more', '상담 뒤에 새로 생긴 일이 있나요?', ['없어요', '연락이 다시 왔어요']),
        ],
    };

/// 초안 글 조각. chat=상담·기록에서 가져온 말(파란 줄), blank=직접 채울 곳(노란 칸)
enum SegKind { plain, chat, blank }

class Seg {
  const Seg(this.text, [this.kind = SegKind.plain]);
  final String text;
  final SegKind kind;
}

class DocPara {
  const DocPara(this.segs, {this.right = false});
  final List<Seg> segs;
  final bool right;
  String get plain => segs.map((s) => s.text).join();
}

/// 초안을 만드는 데 쓰는 재료. 모두 기기 안에 있는 값.
class DocFacts {
  const DocFacts({
    this.stage = CaseStage.beforeReport,
    this.fraudType,
    this.procedure,
    this.blocked = const {},
    this.amount,
    this.timeline = const [],
    this.evidence = const [],
    this.summary = '',
    this.saidInCounsel = const [],
  });

  final CaseStage stage;
  final String? fraudType; // 사기 유형 키 (없으면 단계만 보고 추천)
  final String? procedure; // 'civil' | 'criminal' | null(모름)
  final Map<DocKind, String> blocked; // 상담에서 만들 수 없다고 정해진 서류 → 사유
  final int? amount;
  final List<TimelineEvent> timeline;
  final List<EvidenceItem> evidence;
  final String summary;
  final List<String> saidInCounsel; // 상담에서 내가 직접 적은 말

  /// 결과(불송치 등)를 받은 단계로 바꾼 사본. 후속 안내에서 서류를 만들 때 쓴다.
  DocFacts withStage(CaseStage s) => DocFacts(
      stage: s, fraudType: fraudType, procedure: procedure, blocked: blocked, amount: amount, timeline: timeline, evidence: evidence,
      summary: summary, saidInCounsel: saidInCounsel);

  /// 민사/형사를 정한 사본
  DocFacts withProcedure(String? p) => DocFacts(
      stage: stage, fraudType: fraudType, procedure: p, blocked: blocked, amount: amount, timeline: timeline, evidence: evidence,
      summary: summary, saidInCounsel: saidInCounsel);

  /// "상담에서 가져온 내용" 확인 칸
  List<(String, String)> get overview => [
        if (amount != null) ('피해 금액', won(amount!)),
        if (timeline.isNotEmpty) ('타임라인', '${timeline.length}줄'),
        if (evidence.isNotEmpty)
          ('증거', evidence.where((e) => e.have).map((e) => e.label).join(', ').ifEmpty('아직 없음')),
        ('지금 단계', stage.label),
        if (saidInCounsel.isNotEmpty) ('상담에서 한 말', '${saidInCounsel.length}개'),
      ];
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

String won(int v) {
  final s = v.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '$b원';
}

String _date(DateTime d) => '${d.year}년 ${d.month}월 ${d.day}일';

List<Seg> _story(DocFacts f) {
  final out = <Seg>[const Seg('저는 이 사건의 피해자입니다. ')];
  final past = f.timeline.where((t) => !t.planned).toList();
  if (past.isNotEmpty) {
    for (final t in past) {
      final when = t.date == null ? '' : '${_date(t.date!)}, ';
      out.add(Seg('$when${t.content.trim()}. ', SegKind.chat));
    }
  } else if (f.summary.trim().isNotEmpty) {
    out.add(Seg(f.summary.trim(), SegKind.chat));
  } else if (f.saidInCounsel.isNotEmpty) {
    out.add(Seg(f.saidInCounsel.join(' '), SegKind.chat));
  } else {
    out.add(const Seg('[있었던 일을 날짜순으로 적어 주세요]', SegKind.blank));
  }
  return out;
}

const _lifeMap = {
  '생활비가 부족해졌어요': '생활비가 부족해졌습니다',
  '잠을 잘 못 자요': '밤에 잠을 잘 이루지 못합니다',
  '사람을 믿기 어려워졌어요': '사람을 쉽게 믿지 못하게 되었습니다',
  '일에 집중이 안 돼요': '일에 집중하기 어려워졌습니다',
};

String? _agreeText(String? a) => switch (a) {
      '일부 받았어요' => '일부만 돌려받았고, 나머지 피해는 아직 회복되지 않았습니다.',
      '합의하는 중이에요' => '현재 합의를 이야기하는 중입니다.',
      '아직 없어요' => '지금까지 사과나 피해 회복을 받지 못했습니다.',
      _ => null,
    };

/// 답변(answers: 질문 id → 고른 값 목록)으로 초안 문단을 만든다.
List<DocPara> buildDraft(DocKind k, DocFacts f, Map<String, List<String>> answers) {
  final one = (String id) => (answers[id] ?? const []).firstOrNull;
  // 배상명령 신청서는 소송촉진법 제26조 기재사항 순서를 따른다.
  const restitutionHead = <DocPara>[
    DocPara([Seg('사건번호·사건명: '), Seg('[사건번호 · 사건명 · 직접 채움]', SegKind.blank)]),
    DocPara([Seg('법원: '), Seg('[사건이 진행 중인 법원 · 직접 채움]', SegKind.blank)]),
    DocPara([
      Seg('신청인(피해자): '),
      Seg('[내 이름 · 직접 채움]', SegKind.blank),
      Seg('\n주소: '),
      Seg('[내 주소 · 직접 채움]', SegKind.blank),
    ]),
    DocPara([
      Seg('피고인: '),
      Seg('[이름 · 직접 채움]', SegKind.blank),
      Seg('\n주소: '),
      Seg('[피고인 주소 · 직접 채움]', SegKind.blank),
    ]),
  ];
  final head = k == DocKind.restitution ? restitutionHead : <DocPara>[
    const DocPara([Seg('사건번호: '), Seg('[사건번호 · 직접 채움]', SegKind.blank)]),
    if (k != DocKind.statement)
      const DocPara([Seg('피고인(상대방): '), Seg('[이름 · 직접 채움]', SegKind.blank)]),
    DocPara([
      Seg(switch (k) {
        DocKind.plea => '탄원인(피해자): ',
        _ => '고소인(피해자): ',
      }),
      const Seg('[내 이름 · 직접 채움]', SegKind.blank),
    ]),
  ];
  final story = DocPara(_story(f));
  final agree = _agreeText(one('agree'));
  final have = f.evidence.where((e) => e.have).map((e) => e.label).toList();
  final missing = f.evidence.where((e) => !e.have).map((e) => e.label).toList();

  final body = switch (k) {
    DocKind.plea => [
        const DocPara([Seg('존경하는 재판장님께')]),
        story,
        (answers['life'] ?? const []).isEmpty
            ? const DocPara([Seg('이 일로 '), Seg('[피해 뒤 달라진 생활을 적어 주세요]', SegKind.blank)])
            : DocPara([
                const Seg('이 일로 '),
                Seg('${answers['life']!.map((x) => _lifeMap[x] ?? x).join('. ')}.', SegKind.chat),
              ]),
        agree == null
            ? const DocPara([Seg('[사과·피해 회복 여부를 적어 주세요]', SegKind.blank)])
            : DocPara([Seg(agree, SegKind.chat)]),
        const DocPara([Seg('피해자의 사정을 헤아려 주시고, 피고인에게 엄한 처벌을 내려 주시기를 바랍니다.')]),
      ],
    DocKind.restitution => [
        DocPara([
          const Seg('배상의 대상과 내용: 피고인의 범죄로 입은 피해 '),
          Seg('[피해 내용 · 사기로 보낸 돈 등 적어 주세요]', SegKind.blank),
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
  const restitutionSign =
      DocPara([Seg('신청인 '), Seg('[내 이름]', SegKind.blank), Seg(' (서명 또는 날인)')], right: true);
  return [...head, ...body, ...(k == DocKind.restitution ? [end.first, restitutionSign] : end)];
}

String draftPlainText(DocKind k, List<DocPara> paras) =>
    '${k.title}\n\n${paras.map((p) => p.plain).join('\n\n')}';
