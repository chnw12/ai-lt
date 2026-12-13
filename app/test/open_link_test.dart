// 번호·사이트 주소를 눌러 이동하기. 실제 전화·브라우저는 열지 않는다.
import 'package:ai_lt/guide/help_agencies.dart';
import 'package:ai_lt/ui/open_link.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('번호는 tel:, 주소는 https:, 그 밖은 null', () {
    expect(contactUri('1577-1295').toString(), 'tel:15771295');
    expect(contactUri('thecheat.co.kr').toString(), 'https://thecheat.co.kr');
    expect(contactUri('법원'), isNull);
  });

  testWidgets('열지 못하면 복사로 대신한다', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() =>
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () =>
                        openContact(context, '경찰 112', '112', launcher: (_) async => false),
                    child: const Text('누르기'))))));
    await t.tap(find.text('누르기'));
    await t.pumpAndSettle();
    expect(copied, '112');
    expect(find.text('경찰 112 112 를 복사했어요'), findsOneWidget);
  });

  testWidgets('도움받을 곳의 줄을 누르면 전화·사이트를 연다', (t) async {
    final opened = <String>[];
    debugLauncher = (u) async {
      opened.add(u.toString());
      return true;
    };
    addTearDown(() => debugLauncher = null);
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: HelpAgencies(initiallyOpen: true)))));
    for (final name in ['범죄피해자지원센터', '더치트 (민간 사기 정보 공유)']) {
      await t.ensureVisible(find.textContaining(name));
      await t.pumpAndSettle();
      await t.tap(find.textContaining(name));
      await t.pumpAndSettle();
    }
    expect(opened, ['tel:15771295', 'https://thecheat.co.kr']);
    expect(find.byType(SnackBar), findsNothing);
  });
}
