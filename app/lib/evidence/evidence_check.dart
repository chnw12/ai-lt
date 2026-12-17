// 증거 사진 → 글 읽기 → 가리기 → (서버) 증거로 볼 만한지 확인. 12/11
// 사진 원본은 서버로 보내지 않는다. 폰 안에서 글만 읽고, 이름·번호를 ■■■ 로 가린 글만 보낸다.
import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../counsel/counsel_api.dart';
import '../counsel/redactor.dart';
import '../guide/guide_api.dart';

/// 사진에서 글자를 읽는 곳. 테스트에서는 가짜로 바꿔 끼운다.
abstract class TextReader {
  Future<String> read(Uint8List png);
}

/// 구글 ML Kit (한글). 인터넷 없이 폰 안에서 돈다.
class MlKitTextReader implements TextReader {
  @override
  Future<String> read(Uint8List png) async {
    final dir = await Directory.systemTemp.createTemp('ev');
    final f = File('${dir.path}/p.png');
    await f.writeAsBytes(png);
    final rec = TextRecognizer(script: TextRecognitionScript.korean);
    try {
      final r = await rec.processImage(InputImage.fromFilePath(f.path));
      return r.text;
    } finally {
      await rec.close();
      await dir.delete(recursive: true); // 임시 사진은 바로 지운다
    }
  }
}

/// AI 확인에 실패한 증거의 설명 앞머리 (목록의 상태 표시가 이것으로 구분한다)
const kAiFailedNote = '서버에 연결하지 못해 AI 확인은 못 했어요';

const kNotSentNote = 'AI 확인은 하지 않았어요 (글을 보내지 않음)';

/// 저장된 증거의 내용 분석 상태 (파일 보관과는 별개)
String analysisStatus({required String kind, required String note, required bool usable}) {
  if (kind == '파일') return '내용 분석 안 함';
  if (note == kNotSentNote) return 'AI 확인 안 함';
  if (note.startsWith('서버에 연결하지 못해')) return 'AI 확인 실패';
  return usable ? 'AI 확인 완료' : '증거로 보기 어려움';
}

/// 증거 한 장의 판정 결과
class EvidenceVerdict {
  EvidenceVerdict(this.kind, this.note, this.usable, this.readText);
  final String kind;
  final String note;
  final bool usable;
  final String readText; // 가린 글
}

const _related = [
  '송금', '이체', '입금', '계좌', '원', '카카오', '카톡', '문자', '대화', '거래', '판매', '구매', '택배',
  '환불', '계약', '영수', '투자', '수익', '대출', '보내', '안전', '결제', '은행', '채팅',
];

/// 서버 evidence.py 의 enough_text 와 같은 규칙: 글자가 너무 적거나 관련 낱말이 없으면 증거로 안 본다.
bool enoughEvidenceText(String t) {
  final s = t.replaceAll(RegExp(r'\s+'), '');
  return s.length >= 12 && _related.any(s.contains);
}

/// png: 사용자가 가린 사진. 읽은 글을 한 번 더 가린 뒤 서버에 물어본다.
/// 서버가 안 될 때는 규칙만으로 판정하고 note 에 그 사실을 적는다.
Future<EvidenceVerdict> checkEvidencePhoto(
  Uint8List png, {
  required TextReader reader,
  required GuideApi api,
  Redactor? redactor,
  /// 보내기 전 확인. 고친 글을 돌려주면 그것만 보내고, null 이면 보내지 않는다.
  Future<String?> Function(String masked)? confirm,
}) async {
  final raw = await reader.read(png);
  var masked = (redactor ?? Redactor()).redact(raw).text;
  if (!enoughEvidenceText(masked)) {
    return EvidenceVerdict('증거로 보기 어려움', '글자가 거의 없거나 송금·대화 내용이 보이지 않아요', false, masked);
  }
  if (confirm != null) {
    final ok = await confirm(masked);
    if (ok == null) return EvidenceVerdict('사진 증거', kNotSentNote, true, masked);
    masked = ok;
  }
  try {
    final r = await api.readEvidence(masked);
    return EvidenceVerdict(r.label, r.note, r.usable, masked);
  } on CounselApiException {
    return EvidenceVerdict('사진 증거', '$kAiFailedNote (글자 규칙으로만 봤어요)', true, masked);
  }
}
