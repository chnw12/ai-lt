import 'package:sqflite_common/sqlite_api.dart';

/// DB 버전. 표 구조를 바꾸면 올리고 onUpgrade 에 변경을 적는다.
const int kCaseDbVersion = 3; // 2: 증거 파일 보관(evidence_files), 3: 서류함(doc_drafts)

Future<void> configureCaseDb(Database db) async {
  // 사건을 지우면 딸린 타임라인·증거도 같이 지워지도록
  await db.execute('PRAGMA foreign_keys = ON');
}

/// 증거 사진·파일 보관 표 (DB 가 SQLCipher 로 암호화돼 있어서 파일 내용도 같이 암호화된다)
Future<void> createEvidenceFilesTable(Database db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS evidence_files (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      case_id INTEGER NOT NULL REFERENCES cases(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      kind TEXT NOT NULL DEFAULT '',
      note TEXT NOT NULL DEFAULT '',
      read_text TEXT NOT NULL DEFAULT '',
      usable INTEGER NOT NULL DEFAULT 1,
      data BLOB NOT NULL,
      created_at TEXT NOT NULL
    )
  ''');
}

/// 서류함 표 (사건을 지우면 딸린 서류도 같이 지워지고, 사건 없이 만든 서류는 case_id 가 비어 있다)
Future<void> createDocDraftsTable(Database db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS doc_drafts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      case_id INTEGER REFERENCES cases(id) ON DELETE CASCADE,
      kind TEXT NOT NULL,
      body TEXT NOT NULL,
      ai_used INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
}

Future<void> upgradeCaseSchema(Database db, int from, int to) async {
  if (from < 2) await createEvidenceFilesTable(db);
  if (from < 3) await createDocDraftsTable(db);
}

Future<void> createCaseSchema(Database db, int version) async {
  await db.execute('''
    CREATE TABLE cases (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      stage TEXT NOT NULL,
      damage_amount INTEGER,
      incident_date TEXT,
      summary TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE timeline_events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      case_id INTEGER NOT NULL REFERENCES cases(id) ON DELETE CASCADE,
      date TEXT,
      content TEXT NOT NULL,
      planned INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE evidence_items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      case_id INTEGER NOT NULL REFERENCES cases(id) ON DELETE CASCADE,
      label TEXT NOT NULL,
      note TEXT NOT NULL DEFAULT '',
      have INTEGER NOT NULL DEFAULT 1
    )
  ''');
  await createEvidenceFilesTable(db);
  await createDocDraftsTable(db);
}
