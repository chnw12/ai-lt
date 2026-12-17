// 5주차에 붙인 서버 기능 3개를 부르는 곳: 결과별 후속 안내, 일반 질문, 서류 초안 AI 다듬기.
// 상담(/counsel)과 같은 서버 주소(kApiBase)를 쓴다. 보내는 글은 모두 이미 가린 글이어야 한다.
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../counsel/counsel_api.dart';
import '../data/models.dart';
import '../counsel/review_box.dart';
import '../counsel/verification_box.dart';

/// 수사·재판 결과 (서버 followup.py 의 OUTCOMES 와 같은 이름)
enum Outcome {
  policeNoReferral('police_no_referral', '불송치 결정', '경찰이 사건을 검사에게 넘기지 않기로 했어요'),
  policeSuspended('police_suspended', '수사중지 결정', '상대를 못 찾아 수사를 잠시 멈췄어요'),
  policeReferred('police_referred', '송치 결정', '경찰이 사건을 검사에게 넘겼어요'),
  prosecutionNoIndict('prosecution_no_indict', '불기소 처분', '검사가 재판에 넘기지 않기로 했어요'),
  indicted('indicted', '기소 (재판 시작)', '검사가 상대를 재판에 넘겼어요'),
  verdict('verdict', '판결 선고', '1심 판결이 나왔어요'),
  enforcement('enforcement', '상대가 돈을 안 줄 때 (강제집행)', '판결·배상명령이 나왔는데 상대가 돈을 안 줘요');

  const Outcome(this.code, this.label, this.plain);
  final String code;
  final String label;
  final String plain; // 통지서 이름을 몰라도 고를 수 있게 쉬운 말

  /// 이 결과를 받는 단계 (서버 followup.py OUTCOMES 의 stage 와 같음). 서류 초안의 "지금 단계"에 쓴다.
  CaseStage get stage => switch (this) {
        policeNoReferral || policeSuspended || policeReferred => CaseStage.police,
        prosecutionNoIndict || indicted => CaseStage.prosecution,
        verdict => CaseStage.trial,
        enforcement => CaseStage.afterVerdict,
      };
}

class FollowupAnswer {
  FollowupAnswer({
    required this.label,
    required this.means,
    required this.todo,
    required this.deadlines,
    required this.citations,
    required this.docs,
    required this.nextStage,
    required this.note,
    required this.lookupFailed,
    required this.disclaimer,
  });
  final String label;
  final String means;
  final List<String> todo;
  final List<Deadline> deadlines;
  final List<Citation> citations;
  final List<String> docs; // DocKind 이름 (plea, restitution, statement, objection)
  final String? nextStage; // CaseStage 이름
  final String note;
  final bool lookupFailed;
  final String disclaimer;

  factory FollowupAnswer.fromJson(Map<String, dynamic> j) => FollowupAnswer(
        label: j['label'] as String,
        means: j['means'] as String,
        todo: (j['todo'] as List).cast<String>(),
        deadlines: [
          for (final d in j['deadlines'] as List)
            Deadline(d['name'] as String, d['value'] as String)
        ],
        citations: [
          for (final c in j['citations'] as List)
            Citation(c['title'] as String, c['quote'] as String, c['url'] as String?)
        ],
        docs: (j['docs'] as List).cast<String>(),
        nextStage: j['next_stage'] as String?,
        note: (j['note'] as String?) ?? '',
        lookupFailed: (j['lookup_failed'] as bool?) ?? false,
        disclaimer: j['disclaimer'] as String,
      );
}

class QaAnswer {
  QaAnswer(this.answer, this.citations, this.suggestions, this.scope, this.disclaimer, [this.review, this.rawVerification]);
  final Object? rawVerification;
  Verification get verification =>
      Verification.from(rawVerification, citations: citations.length, reviewStatus: review?.status);
  final String answer;
  final List<Citation> citations;
  final List<String> suggestions;
  final String scope; // general | my_case | off_topic
  final String disclaimer;
  final ReviewInfo? review; // 교차검토 (꺼져 있으면 null)
  String? suggestedStage; // 서버가 대화에서 읽은 새 단계 (없으면 null)

  /// 다시 조회한 법령을 더하고 상태만 바꾼다 (답 글은 그대로)
  QaAnswer rechecked(List<(String, String)> articles, Object verification) => QaAnswer(
      answer,
      [...citations, for (final (t, q) in articles) Citation('(다시 확인) $t', q, null)],
      suggestions,
      scope,
      disclaimer,
      review,
      verification)
    ..suggestedStage = suggestedStage;

  factory QaAnswer.fromJson(Map<String, dynamic> j) => QaAnswer(
        j['answer'] as String,
        [
          for (final c in j['citations'] as List)
            Citation(c['title'] as String, c['quote'] as String, c['url'] as String?)
        ],
        (j['suggestions'] as List).cast<String>(),
        j['scope'] as String,
        j['disclaimer'] as String,
        ReviewInfo.fromJson(j['review']),
        j['verification'],
      )..suggestedStage = j['suggested_stage'] as String?;
}

/// 사건 조회 화면 읽기 결과 (서버 status.py)
class StatusRead {
  StatusRead(this.outcome, this.matchedText, this.agency, this.dates, this.redactedCount, this.method);
  final Outcome? outcome; // 못 읽었으면 null
  final String matchedText; // 판단 근거가 된 화면 속 글
  final String agency;
  final List<(String context, String text)> dates; // 화면에 적힌 날짜 그대로
  final int redactedCount;
  final String method; // rule | ai | none

  factory StatusRead.fromJson(Map<String, dynamic> j) {
    final code = j['outcome'] as String?;
    return StatusRead(
      code == null ? null : Outcome.values.where((o) => o.code == code).firstOrNull,
      (j['matched_text'] as String?) ?? '',
      (j['agency'] as String?) ?? '',
      [
        for (final d in (j['dates'] as List? ?? const []))
          ((d['context'] as String?) ?? '', d['text'] as String)
      ],
      (j['redacted_count'] as int?) ?? 0,
      (j['method'] as String?) ?? 'none',
    );
  }
}

class EvidenceRead {
  EvidenceRead(this.label, this.note, this.usable);
  final String label; // 송금·입금 내역 / 대화 캡처 ... / 증거로 보기 어려움
  final String note;
  final bool usable;
}

class DraftPolish {
  DraftPolish(this.paragraphs, this.fixed, this.notes);
  final List<String> paragraphs;
  final int fixed;
  final List<String> notes;
}

class GuideApi {
  GuideApi({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _base = baseUrl ?? kApiBase;

  final http.Client _client;
  final String _base;

  Future<Map<String, dynamic>> _post(String path, Map<String, Object?> body) async {
    final http.Response res;
    try {
      res = await _client
          .post(Uri.parse('$_base$path'),
              headers: {'Content-Type': 'application/json; charset=utf-8'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 90));
    } catch (_) {
      throw CounselApiException('서버에 연결하지 못했어요. 인터넷을 확인하고 다시 시도해 주세요.');
    }
    final text = utf8.decode(res.bodyBytes);
    if (res.statusCode != 200) {
      var msg = res.statusCode == 404
          ? '서버가 아직 이 기능을 모르는 버전이에요. 서버를 새로 올린 뒤 다시 해 주세요.'
          : '확인 중 문제가 생겼어요 (${res.statusCode}). 잠시 뒤 다시 시도해 주세요.';
      try {
        final d = jsonDecode(text)['detail'];
        if (d is String) msg = d;
      } catch (_) {}
      throw CounselApiException(msg);
    }
    return jsonDecode(text) as Map<String, dynamic>;
  }

  Future<FollowupAnswer> followup(Outcome o) async =>
      FollowupAnswer.fromJson(await _post('/followup', {'outcome': o.code}));

  /// text 는 이미 가린 조회 화면·통지 문자 글
  Future<StatusRead> readStatus(String text) async =>
      StatusRead.fromJson(await _post('/status', {'text': text}));

  /// question·history 는 이미 가린 글
  Future<QaAnswer> ask(String question, List<(String role, String text)> history,
          {String? stage}) async =>
      QaAnswer.fromJson(await _post('/ask', {
        'question': question,
        if (stage != null) 'stage': stage,
        'history': [
          for (final h in history) {'role': h.$1, 'text': h.$2}
        ],
      }));

  /// text 는 사진에서 읽고 이미 가린 글. 사진 원본은 보내지 않는다.
  Future<EvidenceRead> readEvidence(String text) async {
    final j = await _post('/evidence/read', {'text': text});
    return EvidenceRead(j['label'] as String, j['note'] as String, j['usable'] as bool);
  }

  /// 실패한 법령만 다시 조회 (AI 를 부르지 않는다). 돌려주는 것: 새 조문, 새 상태(note 포함)
  Future<(List<(String, String)>, Map<String, dynamic>)> recheckLaws(Verification v) async {
    final j = await _post('/laws/recheck',
        {'queries': v.failedQueries, 'law_count': v.lawCount, 'citation': v.citation, 'review': v.review});
    return (
      [for (final a in j['articles'] as List) (a['title'] as String, a['quote'] as String)],
      {...j['verification'] as Map<String, dynamic>, 'note': j['note']},
    );
  }

  /// facts 는 이미 가린 사실 한 줄씩
  Future<DraftPolish> draft(String kind, List<String> facts, {int? amount}) async {
    final j = await _post('/draft', {'kind': kind, 'facts': facts, 'amount': amount});
    return DraftPolish((j['paragraphs'] as List).cast<String>(), j['fixed'] as int,
        (j['notes'] as List).cast<String>());
  }
}
