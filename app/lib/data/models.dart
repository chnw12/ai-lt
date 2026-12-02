// 사건 데이터 모델. 이 데이터는 기기 안 암호화 DB에만 저장되고 서버로 보내지 않는다.

/// 지금 사건이 어느 단계에 있는지 (목업 "지금 위치" 라벨과 같은 순서)
enum CaseStage {
  beforeReport('고소 전'),
  police('경찰 수사 중'),
  prosecution('검찰 처분'),
  trial('재판 중'),
  afterVerdict('판결 이후');

  const CaseStage(this.label);
  final String label;

  static CaseStage fromName(String name) =>
      CaseStage.values.firstWhere((s) => s.name == name,
          orElse: () => CaseStage.beforeReport);
}

class CaseRecord {
  CaseRecord({
    this.id,
    required this.title,
    required this.stage,
    this.damageAmount,
    this.incidentDate,
    this.summary = '',
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final int? id;
  final String title; // 사용자가 붙인 이름 (예: "중고거래 35만원")
  final CaseStage stage;
  final int? damageAmount; // 원 단위
  final DateTime? incidentDate;
  final String summary; // 무슨 일이 있었는지 자유 입력
  final DateTime createdAt;
  final DateTime updatedAt;

  CaseRecord copyWith({
    int? id,
    String? title,
    CaseStage? stage,
    int? damageAmount,
    DateTime? incidentDate,
    String? summary,
    DateTime? updatedAt,
  }) =>
      CaseRecord(
        id: id ?? this.id,
        title: title ?? this.title,
        stage: stage ?? this.stage,
        damageAmount: damageAmount ?? this.damageAmount,
        incidentDate: incidentDate ?? this.incidentDate,
        summary: summary ?? this.summary,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'title': title,
        'stage': stage.name,
        'damage_amount': damageAmount,
        'incident_date': incidentDate?.toIso8601String(),
        'summary': summary,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  factory CaseRecord.fromMap(Map<String, Object?> m) => CaseRecord(
        id: m['id'] as int?,
        title: m['title'] as String,
        stage: CaseStage.fromName(m['stage'] as String),
        damageAmount: m['damage_amount'] as int?,
        incidentDate: m['incident_date'] == null
            ? null
            : DateTime.parse(m['incident_date'] as String),
        summary: (m['summary'] as String?) ?? '',
        createdAt: DateTime.parse(m['created_at'] as String),
        updatedAt: DateTime.parse(m['updated_at'] as String),
      );
}

/// 타임라인 한 줄 (날짜 + 내용). planned=true 면 "[예정]" 항목.
class TimelineEvent {
  TimelineEvent({
    this.id,
    this.caseId,
    this.date,
    required this.content,
    this.planned = false,
  });

  final int? id;
  final int? caseId;
  final DateTime? date;
  final String content;
  final bool planned;

  Map<String, Object?> toMap(int caseId) => {
        if (id != null) 'id': id,
        'case_id': caseId,
        'date': date?.toIso8601String(),
        'content': content,
        'planned': planned ? 1 : 0,
      };

  factory TimelineEvent.fromMap(Map<String, Object?> m) => TimelineEvent(
        id: m['id'] as int?,
        caseId: m['case_id'] as int?,
        date: m['date'] == null ? null : DateTime.parse(m['date'] as String),
        content: m['content'] as String,
        planned: (m['planned'] as int? ?? 0) == 1,
      );
}

/// 증거 목록 한 줄. have=false 면 "아직 없음" (빨간 글씨로 표시).
/// 원본 파일은 여기 넣지 않는다 (설계 원칙: 원본 증거 첨부 금지, 이름·설명만).
class EvidenceItem {
  EvidenceItem({
    this.id,
    this.caseId,
    required this.label,
    this.note = '',
    this.have = true,
  });

  final int? id;
  final int? caseId;
  final String label; // 예: "판매자와 나눈 채팅 캡처"
  final String note; // 예: "11/02~11/05"
  final bool have;

  Map<String, Object?> toMap(int caseId) => {
        if (id != null) 'id': id,
        'case_id': caseId,
        'label': label,
        'note': note,
        'have': have ? 1 : 0,
      };

  factory EvidenceItem.fromMap(Map<String, Object?> m) => EvidenceItem(
        id: m['id'] as int?,
        caseId: m['case_id'] as int?,
        label: m['label'] as String,
        note: (m['note'] as String?) ?? '',
        have: (m['have'] as int? ?? 1) == 1,
      );
}

/// 사건 하나와 딸린 타임라인·증거를 한 번에 다룰 때 쓰는 묶음
class CaseBundle {
  CaseBundle({
    required this.record,
    this.timeline = const [],
    this.evidence = const [],
  });

  final CaseRecord record;
  final List<TimelineEvent> timeline;
  final List<EvidenceItem> evidence;

  List<EvidenceItem> get missingEvidence =>
      evidence.where((e) => !e.have).toList();
}
