import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// DB 암호화 열쇠를 폰 보안 저장소(안드로이드 Keystore / iOS Keychain)에 보관한다.
/// 열쇠는 앱을 처음 열 때 한 번 무작위로 만들고, 코드나 서버 어디에도 적지 않는다.
class SecureKeyStore {
  SecureKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                // 폰 잠금 해제 후에만 읽히고, 다른 기기 백업으로 옮겨지지 않음
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
            );

  static const _keyName = 'ai_lt_case_db_key_v1';
  final FlutterSecureStorage _storage;

  /// 열쇠가 있으면 읽고, 없으면 새로 만들어 저장한 뒤 돌려준다.
  Future<String> getOrCreateDbKey() async {
    final existing = await _storage.read(key: _keyName);
    if (existing != null && existing.isNotEmpty) return existing;

    final key = generateKey();
    await _storage.write(key: _keyName, value: key);
    return key;
  }

  /// 32바이트(256비트) 무작위 값을 base64 로
  static String generateKey() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(32, (_) => rnd.nextInt(256));
    return base64UrlEncode(bytes);
  }

  /// "이 기기에서 모두 지우기" 때 열쇠도 같이 지운다.
  Future<void> deleteDbKey() => _storage.delete(key: _keyName);
}
