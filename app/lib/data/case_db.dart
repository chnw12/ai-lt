import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'db_schema.dart';
import 'secure_key.dart';

/// 암호화된 사건 DB(SQLCipher)를 여는 곳. 앱 전체에서 하나만 연다.
class CaseDb {
  CaseDb._();

  static const fileName = 'ai_lt_cases.db';
  static Database? _db;

  static Future<Database> open({SecureKeyStore? keys}) async {
    if (_db != null && _db!.isOpen) return _db!;
    final keyStore = keys ?? SecureKeyStore();
    final password = await keyStore.getOrCreateDbKey();
    final path = p.join(await getDatabasesPath(), fileName);

    _db = await openDatabase(
      path,
      password: password, // 이 값이 없으면 파일을 열어도 내용이 안 보임
      version: kCaseDbVersion,
      onConfigure: configureCaseDb,
      onCreate: createCaseSchema,
      onUpgrade: upgradeCaseSchema,
    );
    return _db!;
  }

  /// 이 기기의 사건 기록과 열쇠를 모두 지운다. 되돌릴 수 없음.
  static Future<void> wipeAll({SecureKeyStore? keys}) async {
    await _db?.close();
    _db = null;
    final path = p.join(await getDatabasesPath(), fileName);
    await deleteDatabase(path);
    await (keys ?? SecureKeyStore()).deleteDbKey();
  }
}
