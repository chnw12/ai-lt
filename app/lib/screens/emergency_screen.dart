import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../case_feature_entry.dart';
import '../theme/app_colors.dart';
import '../widgets/app_buttons.dart';
import '../widgets/info_widgets.dart';

/// 긴급 대응 (신규): 피해 직후 바로 할 일. 체크는 처음엔 모두 비어 있고 직접 누른 것만 체크된다.
/// AI·서버를 거치지 않는다(지연 없이 바로 열림).
class EmergencyScreen extends StatefulWidget {
  const EmergencyScreen({super.key, this.dial});
  final Future<void> Function(String number)? dial; // 테스트용
  @override
  State<EmergencyScreen> createState() => _EmergencyScreenState();
}

class _EmergencyScreenState extends State<EmergencyScreen> {
  final _done = <int>{};
  static const _items = ['추가 송금 멈추기', '대화 내용 보관하기', '이체 내역 저장하기'];

  Future<void> _call(String n) async {
    if (widget.dial != null) return widget.dial!(n);
    await launchUrl(Uri(scheme: 'tel', path: n));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('피해 직후 할 일')),
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), children: [
            EmergencyButton(label: '112 긴급 신고', onPressed: () => _call('112')),
            const SizedBox(height: 12),
            const InformationCard(
              color: AppColors.primarySoft,
              child: Text(
                '전화·문자·메신저로 속아 보냈다면(보이스피싱·사칭) 송금한 은행에 바로 "지급정지"를 요청하세요. '
                '중고거래처럼 물건을 사려다 속은 경우는 대상이 아닐 수 있어요. 먼저 112에 신고하고 은행에 물어보세요.',
                style: TextStyle(fontSize: 16, height: 1.6),
              ),
            ),
            const SizedBox(height: 24),
            const SectionTitle('지금 확인하세요'),
            InformationCard(
              child: Column(children: [
                for (var i = 0; i < _items.length; i++)
                  ChecklistRow(
                    label: _items[i],
                    checked: _done.contains(i),
                    onChanged: (v) => setState(() => v ? _done.add(i) : _done.remove(i)),
                  ),
              ]),
            ),
            const SizedBox(height: 24),
            PrimaryButton(
              label: '내 상황에 맞는 안내 보기',
              arrow: true,
              onPressed: () => openCounsel(context, justScammed: true),
            ),
            const SizedBox(height: 12),
            const Text('법률 자문이 아니라 절차 안내예요.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
          ]),
        ),
      );
}
