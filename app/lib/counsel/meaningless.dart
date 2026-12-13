// 사건과 상관없거나 뜻 없는 짧은 입력("바보", "ㅋㅋ", "테스트")을 보내기 전에 거른다. 서버 counsel/meaningless.py 와 같은 규칙.
const askMoreLine = '무슨 뜻인지 조금 더 알려 주세요.\n언제, 어디서, 얼마를, 어떻게 보냈는지 적어 주시면 정리해 드릴게요.';

final _jamoOnly = RegExp(r'^[ㄱ-ㅎㅏ-ㅣ\s.?!~,]+$');
const _filler = ['바보', '멍청', '시발', '씨발', 'ㅅㅂ', '병신', '테스트', 'test', 'asdf', 'ㅁㄴㅇ', '안녕', '하이', 'ㅎㅇ', '뭐해'];

bool isMeaningless(String text) {
  final t = text.trim();
  final core = t.replaceAll(RegExp(r'[\s.?!~,]+'), '');
  if (core.length < 2) return true;
  if (_jamoOnly.hasMatch(t)) return true;
  if (core.length <= 6 && _filler.any(core.toLowerCase().contains)) return true;
  return false;
}
