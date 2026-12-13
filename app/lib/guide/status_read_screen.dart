// 사건 조회 화면 읽기 (5주차). 경찰청·검찰(공소청)·법원 사건 조회 화면이나 통지 문자를 복사해 붙이면
// 서버 /status 가 지금 결과(불송치·송치·불기소·기소·판결 등)를 찾고, 이어서 후속 안내(할 일·법령 기한)를 보여준다.
// 사이트에 로그인하거나 긁어오지 않는다. 보내기 전에 이름·연락처·계좌·사건번호를 가린다.
// 이 파일을 빼려면: 이 파일과 followup_screen.dart 의 "조회 화면·문자 붙여넣기" 버튼(_readScreen)만 지우면 된다.
import 'package:flutter/material.dart';

import '../counsel/counsel_api.dart';
import '../counsel/redactor.dart';
import '../data/models.dart';
import '../docs/doc_templates.dart';
import '../ui/pixel.dart';
import 'case_progress.dart';
import 'followup_screen.dart';
import 'guide_api.dart';
import 'status_web_screen.dart';

final _rowDate = RegExp(r'^(\d{4}\.\d{2}\.\d{2})\.?\s+(\S.*)$');

/// 법원 표처럼 "날짜 + 내용" 순서인 줄. 서버는 날짜 앞 글을 설명으로 붙여 표에서는 한 줄씩 밀리므로
/// 표 줄이 있으면 앱이 같은 줄의 설명을 보여준다. 기일·선고 줄을 먼저 고르고 날짜 순으로 놓는다.
List<(String date, String what)> tableDates(String text, [int max = 8]) {
  // 같은 날의 같은 기일은 일반내용·상세·진행내용에 겹쳐 나오므로 설명이 가장 긴 한 줄만 남긴다
  final byKey = <String, (String, String)>{};
  for (final line in text.split('\n')) {
    final m = _rowDate.firstMatch(line.trim());
    if (m == null || RegExp('송달|도달|발송').hasMatch(line)) continue;
    final row = (m.group(1)!, m.group(2)!.replaceAll(RegExp(r'\s+'), ' ').trim());
    final kind = RegExp('공판기일|선고기일|변론재개').firstMatch(row.$2)?.group(0) ?? row.$2;
    final key = '${row.$1} $kind';
    final old = byKey[key];
    if (old == null || row.$2.length > old.$2.length) byKey[key] = row;
  }
  final rows = byKey.values.toList();
  int rank((String, String) r) => RegExp('기일|선고|판결').hasMatch(r.$2) ? 0 : 1;
  rows.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : b.$1.compareTo(a.$1));
  return rows.take(max).toList()..sort((a, b) => a.$1.compareTo(b.$1));
}

/// 근거 글에 결과를 알 수 있는 말이 없으면(예: "피고인선택") 표에서 그런 말이 있는 가장 최근 줄로 바꾼다
String clearerQuote(Outcome o, String quote, List<(String, String)> rows) {
  final words = RegExp(switch (o) {
    Outcome.indicted => '기소|공소|공판|선고기일|재판',
    Outcome.verdict => '선고|판결|종국',
    Outcome.enforcement => '집행',
    Outcome.policeNoReferral => '불송치',
    Outcome.policeSuspended => '수사중지|수사 중지',
    Outcome.policeReferred => '송치',
    Outcome.prosecutionNoIndict => '불기소|혐의|각하|기소유예',
  });
  if (words.hasMatch(quote)) return quote;
  for (final r in rows.reversed) {
    if (words.hasMatch(r.$2)) return '${r.$1} ${r.$2}';
  }
  return quote;
}

class StatusReadScreen extends StatefulWidget {
  const StatusReadScreen({super.key, required this.stage, this.facts, this.api});
  final CaseStage stage;
  final DocFacts? facts;
  final GuideApi? api;

  @override
  State<StatusReadScreen> createState() => _StatusReadScreenState();
}

class _StatusReadScreenState extends State<StatusReadScreen> {
  late final GuideApi _api = widget.api ?? GuideApi();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  StatusRead? _res;
  List<(String, String)> _rows = const [];
  CaseProgress? _progress;
  String? _error;
  bool _loading = false;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 조회 사이트를 앱 안에서 열고, 사용자가 조회한 화면의 글을 가져와 바로 읽는다
  Future<void> _openSite(CaseSite site) async {
    final text = await pxPush<String>(context, (_) => StatusWebScreen(site: site));
    if (text == null || !mounted) return;
    if (text.length < 5) {
      setState(() => _error = '화면에서 글을 찾지 못했어요. 조회 결과가 뜬 뒤에 눌러 주세요.');
      return;
    }
    _input.text = text.length > 5000 ? text.substring(0, 5000) : text;
    await _read();
  }

  Future<void> _read() async {
    final text = _input.text.trim();
    if (text.isEmpty || _loading) return;
    final masked = Redactor().redact(text).text; // 원본은 기기 안에만 남는다
    setState(() {
      _loading = true;
      _error = null;
      _res = null;
    });
    try {
      final r = await _api.readStatus(masked);
      if (mounted) {
        setState(() {
          _res = r;
          _rows = tableDates(masked);
          _progress = r.outcome == null ? null : readProgress(r.outcome!, _rows);
        });
        // 결과가 화면 아래에 생기므로 보이게 내려 준다
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
        });
      }
    } on CounselApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 읽은 진행 상황을 사건에 저장하고 그 지점에서 상담을 이어간다
  void _continueCounsel(Outcome o) =>
      Navigator.of(context).pop(FollowupResult(o, CaseStage.trial, progress: _progress));

  Future<void> _openFollowup(Outcome o) async {
    final r = await pxPush<FollowupResult>(
        context,
        (_) => FollowupScreen(
            stage: widget.stage, facts: widget.facts, api: widget.api, initial: o));
    if (r != null && mounted) {
      // 선고 대기 중에는 '판결 이후'로 넘기지 않고 재판 중으로 둔다
      final stage = _progress?.awaitingVerdict == true ? CaseStage.trial : r.nextStage;
      Navigator.of(context).pop(FollowupResult(r.outcome, stage, progress: _progress));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Px.paper,
        appBar: AppBar(title: const Text('내 사건 조회 읽기')),
        body: SafeArea(
          top: false,
          child: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
            const Text('내 사건을 조회하는 사이트를 열어 조회한 뒤, "이 화면 읽기"를 누르면 앱이 지금 단계를 정리해요.',
                style: TextStyle(fontSize: 15, height: 1.6)),
            const SizedBox(height: 10),
            for (final site in caseSites)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: PixelButton(
                  onTap: () => _openSite(site),
                  minHeight: 52,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${site.name} 열기', style: const TextStyle(fontFamily: Px.title, fontSize: 18)),
                    Text(site.hint, style: const TextStyle(fontSize: 12, color: Px.sub)),
                  ]),
                ),
              ),
            const SizedBox(height: 6),
            const Text('또는 화면이나 통지 문자의 글을 복사해 아래에 붙여 주세요.',
                style: TextStyle(fontSize: 14, height: 1.5)),
            const SizedBox(height: 6),
            const Text('앱은 사이트에 로그인·인증을 대신하지 않고 입력한 것도 저장하지 않아요. 읽은 글의 이름·연락처·계좌·사건번호는 보내기 전에 ■■■ 로 가려요.',
                style: TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
            const SizedBox(height: 10),
            TextField(
              controller: _input,
              minLines: 6,
              maxLines: 10,
              maxLength: 5000,
              decoration: const InputDecoration(
                  border: OutlineInputBorder(), hintText: '여기에 붙여넣기', filled: true, fillColor: Colors.white),
            ),
            const SizedBox(height: 6),
            PixelButton(
              onTap: _loading ? null : _read,
              color: Px.blue,
              minHeight: 52,
              alignment: Alignment.center,
              child: Text(_loading ? '읽는 중이에요…' : '결과 찾기',
                  style: const TextStyle(fontFamily: Px.title, fontSize: 18, color: Colors.white)),
            ),
            const SizedBox(height: 14),
            if (_error != null) Text(_error!, style: const TextStyle(color: Px.red, fontSize: 14, height: 1.5)),
            if (_res != null) ..._result(_res!),
          ]),
        ),
      );

  List<Widget> _result(StatusRead r) {
    final o = r.outcome;
    if (o == null) {
      return [
        _box('결과를 찾지 못했어요', [
          const Text('붙인 글만으로는 불송치·송치·불기소·기소·판결 중 어느 것인지 확실하지 않아요. 추측하지 않을게요.\n'
              '"처분결과"나 "결정" 칸이 함께 들어가게 다시 복사하거나, 아래에서 직접 골라 주세요.',
              style: TextStyle(fontSize: 14, height: 1.6)),
        ]),
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('받은 결과 직접 고르기')),
      ];
    }
    final pg = _progress;
    return [
      if (pg != null) ...[
        _box('지금 진행 상황', [
          Text(pg.headline, style: const TextStyle(fontFamily: Px.title, fontSize: 19, height: 1.4)),
          const SizedBox(height: 4),
          Text(pg.detail, style: const TextStyle(fontSize: 14, height: 1.6)),
          const SizedBox(height: 6),
          const Text('날짜는 화면에 적힌 그대로예요. 이 진행 상황은 내 사건에 저장할 수 있어요.',
              style: TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
        ]),
        const SizedBox(height: 10),
      ],
      _box('읽은 결과', [
        Align(alignment: Alignment.centerLeft, child: PixelTag(o.label, size: 18)),
        const SizedBox(height: 6),
        Text('근거가 된 글: "${clearerQuote(o, r.matchedText, _rows)}"', style: const TextStyle(fontSize: 13, height: 1.5)),
        if (r.agency.isNotEmpty)
          Text('기관: ${r.agency}', style: const TextStyle(fontSize: 13, height: 1.5)),
      ]),
      if (r.dates.isNotEmpty || _rows.isNotEmpty) ...[
        const SizedBox(height: 10),
        _box('화면에 적힌 날짜', [
          for (final line in _rows.isNotEmpty
              ? [for (final row in _rows) '${row.$1} ${row.$2}']
              : [for (final d in r.dates) '${d.$1.isEmpty ? '' : '${d.$1} '}${d.$2}'])
            Text('· $line', style: const TextStyle(fontSize: 14, height: 1.5)),
          const Text('날짜는 화면에 적힌 그대로예요. 기한은 이 날짜를 직접 확인해서 세어 주세요.',
              style: TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
        ]),
      ],
      const SizedBox(height: 6),
      Text(r.method == 'ai' ? 'AI 가 읽었어요. 맞는지 꼭 확인해 주세요.' : '글에서 낱말로 찾았어요. 맞는지 확인해 주세요.',
          style: const TextStyle(fontSize: 12, color: Px.sub)),
      const SizedBox(height: 10),
      if (pg != null) ...[
        PixelButton(
          onTap: () => _continueCounsel(o),
          color: Px.blue,
          minHeight: 52,
          alignment: Alignment.center,
          child: const Text('이 진행 상황 저장하고 상담하기 ›',
              style: TextStyle(fontFamily: Px.title, fontSize: 18, color: Colors.white)),
        ),
        const SizedBox(height: 8),
        PixelButton(
          onTap: () => _openFollowup(pg.awaitingVerdict ? Outcome.verdict : o),
          minHeight: 48,
          alignment: Alignment.center,
          child: Text(pg.awaitingVerdict ? '선고가 나면 할 일 보기 ›' : '"${o.label}" 할 일 보기 ›',
              style: const TextStyle(fontFamily: Px.title, fontSize: 16)),
        ),
      ] else
        PixelButton(
          onTap: () => _openFollowup(o),
          color: Px.blue,
          minHeight: 52,
          alignment: Alignment.center,
          child: Text('"${o.label}" 할 일 보기 ›',
              style: const TextStyle(fontFamily: Px.title, fontSize: 18, color: Colors.white)),
        ),
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('틀렸어요, 직접 고를게요')),
    ];
  }

  Widget _box(String title, List<Widget> children) => Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Px.ink, width: 2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontFamily: Px.title, fontSize: 18)),
          const SizedBox(height: 4),
          ...children,
        ]),
      );
}
