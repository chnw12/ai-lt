import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/models.dart';
import 'review_box.dart';
import 'verification_box.dart';

/// 서버 주소. 실행할 때 --dart-define=API_BASE=https://... 로 바꾼다.
/// 기본은 오라클 서버. 내 PC 서버로 시험할 때: --dart-define=API_BASE=http://10.0.2.2:8000
const String kApiBase =
    String.fromEnvironment('API_BASE',
        defaultValue: 'https://168-107-3-79.sslip.io');

class CounselRequest {
  CounselRequest({
    required this.stage,
    required this.message,
    this.notice = false,
    this.caseSummary = '',
    this.timeline = const [],
    this.evidence = const [],
    this.history = const [],
    this.fraudType,
  });

  final CaseStage stage;
  final String message; // 이미 가린 글
  final bool notice;
  final String caseSummary; // 이미 가린 글
  final List<TimelineEvent> timeline; // 내용은 이미 가린 글
  final List<EvidenceItem> evidence;
  final List<(String role, String text)> history; // 이미 가린 글
  final String? fraudType; // 사용자가 고른 사기 유형 키 (없으면 서버 AI가 고름)

  Map<String, Object?> toJson() => {
        'stage': stage.name,
        'message': message,
        'event': notice ? 'notice' : 'none',
        'case_summary': caseSummary,
        'timeline': [
          for (final t in timeline)
            {
              'date': t.date?.toIso8601String().substring(0, 10),
              'content': t.content,
              'planned': t.planned,
            }
        ],
        'evidence': [
          for (final e in evidence) {'label': e.label, 'have': e.have}
        ],
        'history': [
          for (final h in history) {'role': h.$1, 'text': h.$2}
        ],
        if (fraudType != null && fraudType!.isNotEmpty) 'fraud_type': fraudType,
      };
}

class Citation {
  Citation(this.title, this.quote, this.url);
  final String title;
  final String quote;
  final String? url;
}

class Deadline {
  Deadline(this.name, this.value);
  final String name;
  final String value;
}

class AgentStep {
  AgentStep(this.name, this.did, this.status);
  final String name;
  final String did;
  final String status;
}

/// 서류 추천 상태. 서류 이름(docHint)과 사용자 안내 문구(note)를 따로 받는다.
class DocAdvice {
  const DocAdvice({required this.state, this.note = '', this.procedure, this.blocked = const {}});
  final String state; // recommend(추천 가능) | hold(추천 보류) | unavailable(추천 불가)
  final String note;
  final String? procedure; // civil | criminal | null
  final Map<String, String> blocked; // 만들면 안 되는 서류(DocKind 이름) → 사유

  static DocAdvice? fromJson(Object? j) => j is Map
      ? DocAdvice(
          state: j['state'] as String,
          note: (j['note'] as String?) ?? '',
          procedure: j['procedure'] as String?,
          blocked: ((j['blocked'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, v as String)),
        )
      : null;
}

class CounselAnswer {
  CounselAnswer({
    required this.stageLabel,
    required this.reply,
    required this.todo,
    required this.deadlines,
    required this.citations,
    required this.questions,
    required this.docHint,
    this.doc,
    required this.howMade,
    required this.disclaimer,
    this.fraudLabel,
    this.fraudType,
    this.typeTips = const [],
    this.typeHelp = const [],
    this.tipsByAi = false,
    this.review,
    this.rawVerification,
  });

  final String stageLabel;
  final String reply;
  final List<String> todo;
  final List<Deadline> deadlines;
  final List<Citation> citations;
  final List<String> questions;
  final String? docHint;
  final DocAdvice? doc; // 옛 서버 응답엔 없음
  final List<AgentStep> howMade;
  final String disclaimer;
  final String? fraudLabel; // 사기 유형 (5주차). 서버가 "기타"로 판단하면 null
  final String? fraudType; // 사기 유형 키 (서류 추천에 쓴다). 옛 서버 응답엔 없음
  final List<String> typeTips; // 유형별 먼저 챙길 것 (규칙으로 만든 글, tipsByAi 면 AI가 정리)
  final List<(String name, String contact, String what)> typeHelp; // 유형별 도움받을 곳
  final bool tipsByAi; // true 면 "AI가 정리한 안내" 표시
  final ReviewInfo? review; // 교차검토 (꺼져 있으면 null)
  final Object? rawVerification;
  Verification get verification =>
      Verification.from(rawVerification, citations: citations.length, reviewStatus: review?.status);

  /// 다시 조회한 법령을 더하고 상태만 바꾼다 (답 글은 그대로)
  CounselAnswer rechecked(List<(String, String)> articles, Object verification) => CounselAnswer(
        stageLabel: stageLabel,
        reply: reply,
        todo: todo,
        deadlines: deadlines,
        citations: [...citations, for (final (t, q) in articles) Citation('(다시 확인) $t', q, null)],
        questions: questions,
        docHint: docHint,
        doc: doc,
        howMade: howMade,
        disclaimer: disclaimer,
        fraudLabel: fraudLabel,
        fraudType: fraudType,
        typeTips: typeTips,
        typeHelp: typeHelp,
        tipsByAi: tipsByAi,
        review: review,
        rawVerification: verification,
      );

  factory CounselAnswer.fromJson(Map<String, dynamic> j) => CounselAnswer(
        stageLabel: j['stage_label'] as String,
        reply: j['reply'] as String,
        todo: (j['todo'] as List).cast<String>(),
        deadlines: [
          for (final d in j['deadlines'] as List)
            Deadline(d['name'] as String, d['value'] as String)
        ],
        citations: [
          for (final c in j['citations'] as List)
            Citation(c['title'] as String, c['quote'] as String,
                c['url'] as String?)
        ],
        questions: (j['questions'] as List).cast<String>(),
        docHint: j['doc_hint'] as String?,
        doc: DocAdvice.fromJson(j['doc']),
        howMade: [
          for (final s in j['how_made'] as List)
            AgentStep(
                s['name'] as String, s['did'] as String, s['status'] as String)
        ],
        disclaimer: j['disclaimer'] as String,
        fraudLabel: (j['fraud_label'] == null || j['fraud_label'] == '기타 사기')
            ? null
            : j['fraud_label'] as String?,
        fraudType: j['fraud_type'] as String?,
        typeTips: ((j['type_tips'] as List?) ?? const []).cast<String>(),
        typeHelp: [
          for (final h in (j['type_help'] as List?) ?? const [])
            (h['name'] as String, h['contact'] as String, h['what'] as String)
        ],
        tipsByAi: (j['tips_by_ai'] as bool?) ?? false,
        review: ReviewInfo.fromJson(j['review']),
        rawVerification: j['verification'],
      );
}

class CounselApiException implements Exception {
  CounselApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode; // 서버가 답한 상태 코드 (연결 실패·시간 초과면 null)
  @override
  String toString() => message;
}

class CounselApi {
  CounselApi({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _base = baseUrl ?? kApiBase;

  final http.Client _client;
  final String _base;

  Future<CounselAnswer> ask(CounselRequest req) async {
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$_base/counsel'),
            headers: {'Content-Type': 'application/json; charset=utf-8'},
            body: jsonEncode(req.toJson()),
          )
          // 서버가 45초 안에 답하거나 안내를 돌려준다. 그보다 조금 더 기다린다.
          .timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw CounselApiException('AI 답변이 시간 안에 오지 않았어요. 아래 기본 안내를 먼저 보고, 잠시 뒤 다시 시도해 주세요.');
    } catch (_) {
      throw CounselApiException('서버에 연결하지 못했어요. 인터넷을 확인하고 다시 시도해 주세요.');
    }
    final body = utf8.decode(res.bodyBytes);
    if (res.statusCode != 200) {
      String msg = '확인 중 문제가 생겼어요 (${res.statusCode}).';
      try {
        final d = jsonDecode(body)['detail'];
        if (d is String) msg = d;
      } catch (_) {}
      throw CounselApiException(msg, statusCode: res.statusCode);
    }
    return CounselAnswer.fromJson(jsonDecode(body) as Map<String, dynamic>);
  }
}
