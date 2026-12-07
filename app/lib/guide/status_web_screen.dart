// 사건 조회 사이트를 앱 안에서 열어 주는 화면 (5주차). 사용자가 직접 사건번호를 넣고 조회하고,
// 결과 화면이 뜨면 "이 화면 읽기"로 화면 글을 가져간다. 앱은 로그인·본인인증·입력을 대신하지 않는다.
// 이 파일을 빼려면: status_read_screen.dart 의 사이트 열기 버튼(_openSite)과 pubspec 의 webview_flutter 를 지운다.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../ui/pixel.dart';

class CaseSite {
  const CaseSite(this.name, this.url, this.hint, {this.collect = false});

  /// true 면 사용자가 거쳐 간 결과 화면(상세보기·탭)의 글을 모아서 함께 읽는다 (법원)
  final bool collect;
  final String name;
  final String url;
  final String hint;
}

/// 시작 주소. 사이트가 바뀌었으면 열린 화면에서 직접 찾아 들어가면 된다.
const caseSites = [
  CaseSite('법원 나의 사건검색', 'https://ssgo.scourt.go.kr/ssgo/index.on?cortId=www',
      '법원·사건번호·당사자명과 자동입력방지문자를 입력해 조회해요. 상세보기·진행내용은 앱이 알아서 열어 읽어요', collect: true),
  CaseSite('경찰·검찰(공소청) 사건조회', 'https://www.kics.go.kr/?menuCd=ppm00105',
      '형사사법포털이에요. 간편인증 등으로 로그인한 뒤 사건을 조회해요'),
];

/// 이미 담은 글에 새 화면의 처음 보는 줄만 덧붙인다
void addScreenText(List<String> lines, String text) {
  final seen = lines.toSet();
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('※') || line.contains('나타낸 표')) continue;
    if (seen.add(line)) lines.add(line);
  }
}

final _noise = RegExp(r'전자소송|법적인 효력|인터넷으로 보실|^(사건번호로 검색|일반내용|진행내용|검색화면|청사배치|상세보기|맨위로|확인)$');
final _key = RegExp('선고|판결|종국|확정|송치|기소|처분|항소|상고|변론|공판|기일|배상|합의|공탁|구속|결과|죄명');
final _date = RegExp(r'\d{4}\.\d{2}\.\d{2}');
final _delivery = RegExp('송달|도달|발송');

/// 서버 한도에 맞춘다. 넘치면 안내 문구를 빼고, 중요한 줄부터 골라 원래 순서대로 담는다.
/// 순서: 맨 앞의 기본 내용 → 재판 결과·기일 낱말이 있는 줄 → 날짜 있는 줄(송달 제외) → 나머지.
/// 같은 순위 안에서는 뒤쪽(최근 진행)을 먼저 담는다.
String fitScreenText(String text, [int max = 5000]) {
  if (text.length <= max) return text;
  final lines = [
    for (final l in text.split('\n'))
      if (!_noise.hasMatch(l.trim())) l.trim()
  ];
  int rank(int i) {
    if (i < 30) return 0;
    final l = lines[i];
    if (_delivery.hasMatch(l)) return 4;
    if (_key.hasMatch(l)) return 1;
    return _date.hasMatch(l) ? 2 : 3;
  }

  final order = List<int>.generate(lines.length, (i) => i)
    ..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return rank(a) == 0 ? a.compareTo(b) : b.compareTo(a);
    });
  final picked = <int>{};
  var used = 0;
  for (final i in order) {
    final n = lines[i].length + 1;
    if (used + n > max) continue;
    picked.add(i);
    used += n;
  }
  return [
    for (var i = 0; i < lines.length; i++)
      if (picked.contains(i)) lines[i]
  ].join('\n');
}

/// 검색 입력 화면이 아니라 조회 결과 화면인지
bool looksLikeResult(String text) =>
    text.contains('사건번호') && RegExp('접수일|종국결과|기일내용|진행내용').hasMatch(text) && !text.contains('자동입력방지');

class StatusWebScreen extends StatefulWidget {
  const StatusWebScreen({super.key, required this.site});
  final CaseSite site;

  @override
  State<StatusWebScreen> createState() => _StatusWebScreenState();
}

class _StatusWebScreenState extends State<StatusWebScreen> {
  // 새 창(target=_blank, window.open)은 앱 안 웹뷰에서 열리지 않아 같은 창으로 바꿔 준다.
  // 인증 앱을 부르는 주소(카카오톡·intent 등)는 휴대폰의 해당 앱으로 넘긴다.
  static const _sameWindowJs = """
document.querySelectorAll('a[target=_blank],form[target=_blank]').forEach(function(a){a.target='_self';});
if(!window.__aiLtPatched){window.__aiLtPatched=true;window.open=function(u){if(u){location.href=u;}return window;};}
""";

  late final WebViewController _c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: (req) {
        final u = Uri.tryParse(req.url);
        if (u != null && !{'http', 'https', 'about', 'data', 'blob', 'javascript'}.contains(u.scheme)) {
          launchUrl(u, mode: LaunchMode.externalApplication).catchError((_) => false);
          return NavigationDecision.prevent;
        }
        return NavigationDecision.navigate;
      },
      onPageFinished: (_) => _c.runJavaScript(_sameWindowJs),
    ))
    ..loadRequest(Uri.parse(widget.site.url));

  // 화면과 그 안의 프레임(같은 사이트만 읽을 수 있다) 글을 모두 모은다
  static const _textJs = r"""
(function(){function t(d){var s=d.body?d.body.innerText:'';d.querySelectorAll('iframe').forEach(function(f){
try{if(f.offsetParent&&f.contentDocument)s+='\n'+t(f.contentDocument);}catch(e){}});return s;}return t(document);})()
""";

  // 이름이 label 인, 보이는 탭·버튼 중 index 번째를 누른다 (-1 이면 마지막)
  static String _clickJs(String label, [int index = -1]) => """
(function(){var l=[].filter.call(document.querySelectorAll('a,button,[role=tab],input[type=button],[onclick],.w2trigger'),function(e){
return e.offsetParent&&(e.innerText||e.value||e.title||'').trim()==='$label';});
var e=l[$index<0?l.length-1:$index];if(!e)return false;e.click();return true;})()
""";

  final _lines = <String>[];
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.site.collect) {
      // 상세보기처럼 잠깐 열었다 닫는 화면도 놓치지 않게 주기적으로 담는다
      _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _capture());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<String> _screenText() async {
    final raw = (await _c.runJavaScriptReturningResult(_textJs)).toString();
    try {
      final v = jsonDecode(raw);
      if (v is String) return v.trim();
    } catch (_) {}
    return raw.trim();
  }

  Future<void> _capture() async {
    try {
      final text = await _screenText();
      // 결과가 한 번 보인 뒤에는 상세 화면처럼 모양이 다른 화면도 담는다
      final inside = _lines.isNotEmpty && text.length > 100 && !text.contains('자동입력방지');
      if (mounted && (looksLikeResult(text) || inside)) addScreenText(_lines, text);
    } catch (_) {}
  }

  /// 탭·버튼을 누르고, 화면이 다 뜨면(글이 더 안 바뀌면) 담는다
  Future<bool> _openAndCapture(String label, [int index = -1]) async {
    if (await _c.runJavaScriptReturningResult(_clickJs(label, index)) != true) return false;
    var before = '';
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final now = await _screenText();
      if (i > 0 && now.length > 100 && now == before) break;
      before = now;
    }
    await _capture();
    return true;
  }

  /// 법원: 일반내용 → 상세보기 하나씩 → 진행내용까지 열어 읽고, 지나간 화면에서 담은 글과 합친다
  Future<String> _collectAll() async {
    final now = await _screenText();
    if (!looksLikeResult(now) && _lines.isEmpty) return now;
    addScreenText(_lines, now);
    await _openAndCapture('일반내용');
    for (var i = 0; i < 6; i++) {
      if (!await _openAndCapture('상세보기', i)) break;
      await _openAndCapture('일반내용');
    }
    await _openAndCapture('진행내용');
    await _openAndCapture('일반내용');
    return _lines.join('\n');
  }

  Future<void> _openExternal() async {
    final u = await _c.currentUrl();
    await launchUrl(Uri.parse(u ?? widget.site.url), mode: LaunchMode.externalApplication);
  }
  bool _reading = false;

  Future<void> _read() async {
    setState(() => _reading = true);
    try {
      _timer?.cancel();
      final text = widget.site.collect ? fitScreenText(await _collectAll()) : await _screenText();
      if (mounted) Navigator.of(context).pop(text.trim());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('화면 글을 가져오지 못했어요. 글을 복사해서 붙여넣어 주세요.')));
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.site.name), actions: [
          IconButton(
              tooltip: '기본 브라우저로 열기',
              icon: const Icon(Icons.open_in_browser),
              onPressed: _openExternal),
        ]),
        body: SafeArea(
          top: false,
          child: Column(children: [
            Container(
              width: double.infinity,
              color: Px.sand,
              padding: const EdgeInsets.all(8),
              child: Text('${widget.site.hint}. 조회 결과가 화면에 뜨면 아래 버튼을 눌러 주세요. '
                  '로그인·본인인증은 직접 해 주세요. 앱은 입력한 것을 저장하지 않아요. 안 열리면 위 오른쪽 버튼으로 기본 브라우저에서 열고, 결과 글을 복사해 붙여넣어도 돼요.',
                  style: const TextStyle(fontSize: 12, height: 1.4)),
            ),
            Expanded(
              child: Stack(children: [
                WebViewWidget(controller: _c),
                if (_reading && widget.site.collect)
                  const Positioned.fill(
                    child: ColoredBox(
                      color: Px.paper,
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 14),
                        Text('상세보기와 진행내용까지 읽고 있어요.\n잠시만 기다려 주세요.',
                            textAlign: TextAlign.center, style: TextStyle(fontSize: 15, height: 1.6)),
                      ]),
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: PixelButton(
                onTap: _reading ? null : _read,
                color: Px.blue,
                minHeight: 50,
                alignment: Alignment.center,
                child: Text(_reading ? '가져오는 중…' : '이 화면 읽기',
                    style: const TextStyle(fontFamily: Px.title, fontSize: 18, color: Colors.white)),
              ),
            ),
          ]),
        ),
      );
}
