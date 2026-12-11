// 증거 사진·파일 보관 (12/11). 기기 안 암호화 DB(evidence_files)에만 저장하고 서버로 보내지 않는다.
// 서버로 가는 건 사진에서 읽어 한 번 더 가린 "글"뿐이다 (evidence_check.dart).
// 이 기능을 빼려면: lib/evidence/ 폴더와 case_record_screen.dart·counsel_screen.dart 의 증거 보관함 버튼을 지우면 된다.
import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

const kMaxEvidenceBytes = 10 * 1024 * 1024; // 한 파일 10MB 까지

class EvidenceFile {
  EvidenceFile({
    this.id,
    required this.caseId,
    required this.name,
    this.kind = '',
    this.note = '',
    this.readText = '',
    this.usable = true,
    this.data,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final int? id;
  final int caseId;
  final String name;
  final String kind; // 송금 내역 / 대화 캡처 ...
  final String note; // 한 줄 설명
  final String readText; // 사진에서 읽고 가린 글 (원문 아님)
  final bool usable; // false: "증거로 보기 어려운 사진" (목록엔 따로 표시)
  final Uint8List? data; // 목록을 불러올 때는 null (크니까)
  final DateTime createdAt;

  bool get isImage {
    final n = name.toLowerCase();
    return n.endsWith('.jpg') || n.endsWith('.jpeg') || n.endsWith('.png') || n.endsWith('.webp');
  }

  Map<String, Object?> toMap() => {
        'case_id': caseId,
        'name': name,
        'kind': kind,
        'note': note,
        'read_text': readText,
        'usable': usable ? 1 : 0,
        'data': data,
        'created_at': createdAt.toIso8601String(),
      };

  factory EvidenceFile.fromMap(Map<String, Object?> m) => EvidenceFile(
        id: m['id'] as int?,
        caseId: m['case_id'] as int,
        name: m['name'] as String,
        kind: (m['kind'] as String?) ?? '',
        note: (m['note'] as String?) ?? '',
        readText: (m['read_text'] as String?) ?? '',
        usable: ((m['usable'] as int?) ?? 1) == 1,
        data: m['data'] as Uint8List?,
        createdAt: DateTime.tryParse((m['created_at'] as String?) ?? '') ?? DateTime.now(),
      );
}

class EvidenceStore {
  EvidenceStore(this._db);
  final Database _db;

  Future<int> add(EvidenceFile f) async {
    final d = f.data;
    if (d == null || d.isEmpty) throw ArgumentError('파일 내용이 비어 있어요');
    if (d.length > kMaxEvidenceBytes) throw ArgumentError('파일이 너무 커요 (10MB 까지)');
    return _db.insert('evidence_files', f.toMap());
  }

  /// 목록용: 파일 내용(data)은 빼고 가져온다
  Future<List<EvidenceFile>> list(int caseId) async {
    final rows = await _db.query('evidence_files',
        columns: ['id', 'case_id', 'name', 'kind', 'note', 'read_text', 'usable', 'created_at'],
        where: 'case_id = ?',
        whereArgs: [caseId],
        orderBy: 'id');
    return rows.map(EvidenceFile.fromMap).toList();
  }

  Future<Uint8List?> loadData(int id) async {
    final rows = await _db.query('evidence_files',
        columns: ['data'], where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : rows.first['data'] as Uint8List?;
  }

  Future<void> delete(int id) => _db.delete('evidence_files', where: 'id = ?', whereArgs: [id]);
}
