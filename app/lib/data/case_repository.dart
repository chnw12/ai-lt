import 'package:sqflite_common/sqlite_api.dart';

import '../docs/draft_store.dart';
import '../evidence/evidence_store.dart';
import 'models.dart';

/// 사건 저장·불러오기·지우기. 화면은 이 클래스만 쓴다.
/// (DB 를 밖에서 받아서, 테스트에서는 암호화 없는 메모리 DB 로 바꿔 끼울 수 있음)
class CaseRepository {
  CaseRepository(this._db);
  final Database _db;

  /// 증거 사진·파일 보관 (같은 암호화 DB)
  EvidenceStore get evidence => EvidenceStore(_db);

  /// 서류함 (쓰던 서류 초안, 같은 암호화 DB)
  DraftStore get drafts => DraftStore(_db);

  /// 새 사건이면 추가, 있던 사건이면 덮어쓴다. 타임라인·증거는 통째로 바꾼다.
  /// 저장된 사건 id 를 돌려준다.
  Future<int> save(CaseBundle bundle) async {
    return _db.transaction((txn) async {
      final record = bundle.record.copyWith(updatedAt: DateTime.now());
      int caseId;
      var keepAuto = <Map<String, Object?>>[];
      if (record.id == null) {
        caseId = await txn.insert('cases', record.toMap());
      } else {
        caseId = record.id!;
        final n = await txn.update('cases', record.toMap(),
            where: 'id = ?', whereArgs: [caseId]);
        if (n == 0) {
          throw StateError('사건 $caseId 을(를) 찾을 수 없어요');
        }
        await txn.delete('timeline_events',
            where: 'case_id = ?', whereArgs: [caseId]);
        // 보관함이 자동으로 만든 항목은 화면에 오래된 목록이 남아 있어도 잃지 않게 다시 넣는다
        keepAuto = await txn.query('evidence_items',
            where: 'case_id = ? AND note = ?', whereArgs: [caseId, EvidenceStore.kAutoNote]);
        await txn.delete('evidence_items',
            where: 'case_id = ?', whereArgs: [caseId]);
      }
      for (final e in bundle.timeline) {
        final m = e.toMap(caseId)..remove('id');
        await txn.insert('timeline_events', m);
      }
      for (final e in bundle.evidence) {
        final m = e.toMap(caseId)..remove('id');
        await txn.insert('evidence_items', m);
      }
      final labels = bundle.evidence.map((e) => e.label).toSet();
      for (final r in keepAuto) {
        if (labels.contains(r['label'])) continue;
        await txn.insert('evidence_items', {
          'case_id': caseId,
          'label': r['label'],
          'note': r['note'],
          'have': r['have'],
        });
      }
      return caseId;
    });
  }

  /// "이어하기" 목록용. 최근에 고친 사건이 먼저.
  Future<List<CaseRecord>> listCases() async {
    final rows = await _db.query('cases', orderBy: 'updated_at DESC');
    return rows.map(CaseRecord.fromMap).toList();
  }

  Future<CaseBundle?> load(int caseId) async {
    final rows =
        await _db.query('cases', where: 'id = ?', whereArgs: [caseId]);
    if (rows.isEmpty) return null;
    final timeline = await _db.query('timeline_events',
        where: 'case_id = ?',
        whereArgs: [caseId],
        // 날짜 있는 것 날짜순, 날짜 없는 예정 항목은 맨 뒤
        orderBy: 'date IS NULL, date, id');
    final evidence = await _db.query('evidence_items',
        where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id');
    return CaseBundle(
      record: CaseRecord.fromMap(rows.first),
      timeline: timeline.map(TimelineEvent.fromMap).toList(),
      evidence: evidence.map(EvidenceItem.fromMap).toList(),
    );
  }

  Future<void> delete(int caseId) async {
    await _db.delete('cases', where: 'id = ?', whereArgs: [caseId]);
  }
}
