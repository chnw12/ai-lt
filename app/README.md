# 앱 코드 (Flutter, app/ 폴더용): 사건 입력·암호화 저장 + 1:1 상담

사건 내용은 **폰 안에만** 저장해요. 저장 파일은 SQLCipher로 암호화되고, 열쇠는 폰 보안 저장소
(안드로이드 Keystore / iOS Keychain)에 있어요. 서버로는 아무것도 보내지 않아요.
증거는 원본 파일 없이 "이름·메모·있음/없음"만 적어요 (설계 문서 권고).

## 처음 만들 때 (저장소가 비어 있으니 한 번만)
```
flutter create --org kr.ac.daelim --project-name ai_lt app_tmp   # 안드로이드·iOS 폴더 만들기
```
그다음 `app_tmp/` 안의 `android/`, `ios/` 등 폴더를 이 `app/` 으로 옮기고, `lib/`, `test/`, `pubspec.yaml` 은 이 폴더 것을 그대로 쓴다.
(`flutter create` 가 만든 `lib/main.dart`, `test/widget_test.dart` 는 버림)

1. `pubspec.yaml` 은 이미 필요한 패키지가 들어 있음
2. (참고) 따로 붙일 때 필요한 패키지

```yaml
dependencies:
  sqflite_sqlcipher: ^3.1.0
  sqflite_common: ^2.5.0
  flutter_secure_storage: ^9.2.0
  path: ^1.9.0
  http: ^1.2.0

dev_dependencies:
  sqflite_common_ffi: ^2.3.0
```

3. `app/android/app/build.gradle` 에서 `minSdkVersion` 이 23 이상인지 확인
4. `app/android/app/src/main/AndroidManifest.xml` 의 `<application` 에 백업 끄기 추가
   (폰 백업으로 암호화 열쇠·DB가 다른 곳에 복사되는 걸 막음)
```xml
<application android:allowBackup="false" android:fullBackupContent="false" ...>
```
5. 홈 화면(`lib/main.dart`)에 이미 연결돼 있음. 다른 화면에서 부를 때:
```dart
import 'package:ai_lt/case_feature_entry.dart';
// 상담 시작하기 → openCounsel(context);            (사건 기록과 같이: openCounsel(context, caseId: id))
// 사건 적기     → openNewCase(context);
// 이어하기     → openCaseList(context);
```
6. 실행
```
cd app
flutter pub get
flutter test
flutter run --dart-define=API_BASE=http://10.0.2.2:8000     # 에뮬레이터 → 내 PC 서버
# 오라클 서버면 API_BASE=https://서버주소
```

## 파일
- `lib/data/models.dart` 사건·타임라인·증거 모델, 단계(고소 전/경찰/검찰/재판/판결 이후)
- `lib/data/db_schema.dart` 표 3개 (cases, timeline_events, evidence_items)
- `lib/data/secure_key.dart` 열쇠 만들기·보관 (256비트 무작위, 보안 저장소)
- `lib/data/case_db.dart` 암호화 DB 열기, 모두 지우기(열쇠까지)
- `lib/data/case_repository.dart` 저장(새로/덮어쓰기)·이어하기 목록·불러오기·지우기
- `lib/screens/case_input_screen.dart` 사건 입력 화면
- `lib/screens/case_list_screen.dart` 이어하기 화면 (저장 슬롯처럼)
- `test/case_repository_test.dart` 저장 규칙 테스트 7개 (가상 사건 데이터)
- `lib/counsel/counsel_screen.dart` 1:1 상담 화면 (도트 상담실 / 글로만 보기 전환, 상담 메모 미리보기, 확인 중 5단계, 답변 카드)
- `lib/counsel/redactor.dart` 보내기 전 가리기 (전화·계좌·주민번호·사건번호·이메일·이름). 서버도 같은 규칙으로 한 번 더 가림
- `lib/counsel/counsel_api.dart` 서버 `POST /counsel` 호출
- `test/redactor_test.dart` 가리기 테스트

## 안드로이드에서 http 서버(로컬 PC) 쓸 때
`AndroidManifest.xml` `<application` 에 `android:usesCleartextTraffic="true"` (테스트 때만. 오라클 서버는 https 로)
그리고 `<manifest>` 안에 `<uses-permission android:name="android.permission.INTERNET"/>` 가 있는지 확인

## 암호화 확인 (폰/에뮬레이터에서 1번)
앱에서 사건 하나 저장 후:
```
adb shell run-as <패키지이름> ls databases
adb shell run-as <패키지이름> cat databases/ai_lt_cases.db | head -c 64
```
"SQLite format 3" 글자가 안 보이고 알 수 없는 글자만 나오면 암호화된 거예요.

## 아직 안 한 것
- 앱 지우면 기록도 사라져요 (서버 무저장이라 의도된 동작). 다른 폰으로 옮기기는 없음
- 캡처 사진 저장, 상담 대화 저장은 다음 단계
- 도트 상담실은 그림 자리만 있음 (캐릭터 그림 오면 `_DotRoom` 안만 바꾸기)
- 서류 초안 만들기 버튼은 자리만 있음
