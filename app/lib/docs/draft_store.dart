// 서류함 (12/13). 쓰던 서류 초안을 폰 안 암호화 DB(doc_drafts)에 저장해 두고 다시 열어 고친다.
// 서버로 보내지 않는다. 사건을 지우면 그 사건의 서류도 같이 지워진다(case_id 가 없는 서류는 남는다).
// 이 기능을 빼려면: 이 파일, draft_box_screen.dart, doc_draft_screen.dart 의 "서류함에 저장" 부분만 지우면 된다.
import 'package:sqflite_common/sqlite_api.dart';

import 'doc_templates.dart';

class SavedDraft {
  SavedDraft({
    this.id,
    this.caseId,
    required this.kind,
    required this.body,
    this.aiUsed = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final int? id;
  final int? caseId;
  final DocKind kind;
  final String body; // 노란 빈칸 [ ] 이 그대로 들어 있는 글
  final bool aiUsed;
  final DateTime createdAt;
  final DateTime updatedAt;

  Map<String, Object?> toMap() => {
        'case_id': caseId,
        'kind': kind.name,
        'body': body,
        'ai_used': aiUsed ? 1 : 0,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  static SavedDraft? fromMap(Map<String, Object?> m) {
    final kind = DocKind.values.where((k) => k.name == m['kind']).firstOrNull;
    if (kind == null) return null; // 알 수 없는 종류는 건너뛴다
    return SavedDraft(
      id: m['id'] as int?,
      caseId: m['case_id'] as int?,
      kind: kind,
      body: (m['body'] as String?) ?? '',
      aiUsed: ((m['ai_used'] as int?) ?? 0) == 1,
      createdAt: DateTime.tryParse((m['created_at'] as String?) ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse((m['updated_at'] as String?) ?? '') ?? DateTime.now(),
    );
  }
}

class DraftStore {
  DraftStore(this._db);
  final Database _db;

  /// 새 서류면 추가, 있던 서류(id 있음)면 덮어쓴다. 저장된 id 를 돌려준다.
  Future<int> save(SavedDraft d) async {
    if (d.body.trim().isEmpty) throw ArgumentError('내용이 비어 있어요');
    final m = d.toMap()..['updated_at'] = DateTime.now().toIso8601String();
    if (d.id == null) return _db.insert('doc_drafts', m);
    m.remove('created_at');
    final n = await _db.update('doc_drafts', m, where: 'id = ?', whereArgs: [d.id]);
    if (n == 0) return _db.insert('doc_drafts', m..['created_at'] = d.createdAt.toIso8601String());
    return d.id!;
  }

  /// caseId 를 주면 그 사건 서류만, 안 주면 전부 (최근에 고친 것 먼저)
  Future<List<SavedDraft>> list({int? caseId}) async {
    final rows = await _db.query('doc_drafts',
        where: caseId == null ? null : 'case_id = ?',
        whereArgs: caseId == null ? null : [caseId],
        orderBy: 'updated_at DESC, id DESC');
    return rows.map(SavedDraft.fromMap).whereType<SavedDraft>().toList();
  }

  Future<void> delete(int id) => _db.delete('doc_drafts', where: 'id = ?', whereArgs: [id]);
}
