// 사건 조회 사이트를 앱 안에서 열어 주는 화면 (5주차). 사용자가 직접 사건번호를 넣고 조회하고,
// 결과 화면이 뜨면 "이 화면 읽기"로 화면 글을 가져간다. 앱은 로그인·본인인증·입력을 대신하지 않는다.
// 이 파일을 빼려면: status_read_screen.dart 의 사이트 열기 버튼(_openSite)과 pubspec 의 webview_flutter 를 지운다.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../ui/pixel.dart';

class CaseSite {
  const CaseSite(this.name, this.url, this.hint);
  final String name;
  final String url;
  final String hint;
}

/// 시작 주소. 사이트가 바뀌었으면 열린 화면에서 직접 찾아 들어가면 된다.
const caseSites = [
  CaseSite('법원 나의 사건검색', 'https://ssgo.scourt.go.kr/ssgo/index.on?cortId=www',
      '법원·사건번호·당사자명과 자동입력방지문자를 입력해 조회해요'),
  CaseSite('경찰·검찰(공소청) 사건조회', 'https://www.kics.go.kr/?menuCd=ppm00105',
      '형사사법포털이에요. 간편인증 등으로 로그인한 뒤 사건을 조회해요'),
];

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

  Future<void> _openExternal() async {
    final u = await _c.currentUrl();
    await launchUrl(Uri.parse(u ?? widget.site.url), mode: LaunchMode.externalApplication);
  }
  bool _reading = false;

  Future<void> _read() async {
    setState(() => _reading = true);
    try {
      final raw = await _c.runJavaScriptReturningResult('document.body ? document.body.innerText : ""');
      var text = raw.toString();
      if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
        text = text.substring(1, text.length - 1);
      }
      text = text.replaceAll(r'\n', '\n').replaceAll(r'\"', '"').replaceAll(r'\t', ' ').replaceAll(r'\\', r'\');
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
            Expanded(child: WebViewWidget(controller: _c)),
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
