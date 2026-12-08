# 앱 코드 (Flutter, app/ 폴더용): 사건 입력·암호화 저장 + 1:1 상담

사건 내용은 **폰 안에만** 저장해요. 저장 파일은 SQLCipher로 암호화되고, 열쇠는 폰 보안 저장소
(안드로이드 Keystore / iOS Keychain)에 있어요. 서버로는 아무것도 보내지 않아요.
증거는 원본 파일 없이 "이름·메모·있음/없음"만 적어요 (설계 문서 권고).

## 처음 만들 때 (한 번만)
Windows 에서 `app` 폴더로 가서:
```
powershell -ExecutionPolicy Bypass -File .\setup_app.ps1
```
`flutter create` 로 android/ios 폴더를 만들고, 아래 3~4번(minSdk 23, 인터넷 권한, 백업 끄기)까지 자동으로 고친 뒤 `flutter pub get`, `flutter test` 를 돌려요.
만들어진 `android/`, `ios/` 폴더는 커밋해 주세요.

손으로 할 때: `flutter create --org kr.ac.daelim --project-name ai_lt --platforms android,ios 임시폴더` 후 `android/`, `ios/` 만 이 폴더로 옮기고 아래 3~4번을 직접 고쳐요.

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
flutter run                                                  # 기본: 오라클 서버 https://168-107-3-79.sslip.io
flutter run --dart-define=API_BASE=http://10.0.2.2:8000      # 에뮬레이터 → 내 PC 서버로 시험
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
- `lib/ui/pixel.dart` 도트 공통 부품: 목업 색, 각진 버튼·패널, 도트 캐릭터 그림(16×16), 뚝뚝 끊기는 움직임, 검은 화면 와이프 전환
- `lib/ui/dot_scenes.dart` 홈 배경(하늘·구름·건물·보도), 둠칫둠칫 캐릭터, 도트 상담실(끄덕임·펜·김·말풍선)
- `lib/screens/save_slots.dart` 홈 "이어하기 (불러오기)" 저장 슬롯 창
- `lib/screens/case_record_screen.dart` 내 사건 기록 (증거 목록·타임라인 표·서류 초안 입구)
- `lib/screens/doc_draft_screen.dart`, `lib/docs/doc_templates.dart` 서류 초안 만들기 (지금은 기기 안에서 양식 틀만 채움)
- `assets/fonts/DoHyeon-Regular.ttf` 목업 제목 글꼴 (OFL, 무료)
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
- 캐릭터는 임시 오리지널 도트 그림. 이미지 받으면 `lib/ui/pixel.dart` 의 `Sprites` 만 바꾸기
- 폰 설정에서 "애니메이션 줄이기(삭제)"를 켜면 도트 움직임이 멈춘 그림으로 나옴 (테스트도 이 상태로 돌림)
- 서류 초안: AI 작성·교차검토, PDF 내려받기는 5주차. 지금은 "글 복사"만
- "+ 캡처 올리기"(사진으로 진행 상황 읽기)는 서버 쪽 준비 필요
