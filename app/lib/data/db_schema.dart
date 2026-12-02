import 'package:sqflite_common/sqlite_api.dart';

/// DB 버전. 표 구조를 바꾸면 올리고 onUpgrade 에 변경을 적는다.
const int kCaseDbVersion = 1;

Future<void> configureCaseDb(Database db) async {
  // 사건을 지우면 딸린 타임라인·증거도 같이 지워지도록
  await db.execute('PRAGMA foreign_keys = ON');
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
}
