// 무료로 도움받을 곳 (5주차). 기기 안에 적어 둔 목록이라 인터넷 없이도 보인다.
// 번호는 2026-12 기준. 바뀔 수 있으니 발표 전에 한 번 더 확인할 것.
// 이 파일을 빼려면: 이 파일과 HelpAgencies 를 쓰는 줄(상담 답변·후속 안내·홈)만 지우면 된다.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../ui/pixel.dart';

class Agency {
  const Agency(this.name, this.contact, this.what, {this.urgent = false, this.stages});
  final String name;
  final String contact; // 전화번호 또는 사이트
  final String what; // 무엇을 도와주는지 한 줄
  final bool urgent; // 돈을 보낸 직후 먼저 연락할 곳
  final Set<CaseStage>? stages; // null 이면 모든 단계
}

const agencies = <Agency>[
  Agency('경찰 112', '112', '방금 돈을 보냈다면 바로 신고하세요. 보이스피싱 등은 지급정지도 요청해요',
      urgent: true, stages: {CaseStage.beforeReport}),
  // 지급정지·피해구제는 보이스피싱·메신저 사칭 같은 전기통신금융사기일 때만이라 '먼저'를 붙이지 않는다 (12/3 폰 테스트)
  // 1394 는 경찰청 통합대응단의 상담·제보 번호(2026.2.1~). 긴급은 112, 금융 상담은 1332 로 역할을 나눠 적는다.
  Agency('경찰청 보이스피싱 통합대응단', '1394', '보이스피싱 피해 상담, 번호·사이트 제보. 급하면 112예요',
      stages: {CaseStage.beforeReport, CaseStage.police}),
  Agency('금융감독원', '1332', '금융 관련 상담, 보이스피싱 피해구제·환급 절차를 알려줘요',
      stages: {CaseStage.beforeReport, CaseStage.police}),
  Agency('경찰청 사이버범죄 신고시스템', 'ecrm.police.go.kr', '인터넷 사기 신고, 상대 계좌·번호 피해 이력 조회',
      stages: {CaseStage.beforeReport, CaseStage.police}),
  // 민간 서비스(경찰 신고를 대신하지 않음). 등록 방법·비용은 사이트에서 확인 (2026-12 클라우드에서 사이트 접속이 막혀 직접 확인 못 함)
  Agency('더치트 (민간 사기 정보 공유)', 'thecheat.co.kr',
      '상대 계좌·번호로 피해 신고가 있는지 찾아보고, 내 피해도 등록해 다른 사람 피해를 막아요. 경찰 신고와는 별개예요',
      stages: {CaseStage.beforeReport, CaseStage.police}),
  Agency('대한법률구조공단', '132', '무료 법률 상담, 형편에 따라 소송 도움(소송구조)'),
  Agency('범죄피해자지원센터', '1577-1295', '피해자 상담, 생계·심리 지원 연결'),
];

List<Agency> agenciesFor(CaseStage? stage) => [
      for (final a in agencies)
        if (stage == null || a.stages == null || a.stages!.contains(stage)) a
    ];

/// 접었다 펴는 "무료로 도움받을 곳" 칸. 번호를 누르면 복사된다.
class HelpAgencies extends StatefulWidget {
  const HelpAgencies({super.key, this.stage, this.initiallyOpen = false, this.generalOnly = false, this.flat = false, this.skip = const {}});
  /// true 면 접는 칸 없이 줄만 (다른 목록에 이어 붙일 때)
  final bool flat;
  /// 이미 보여 준 번호·주소는 빼고
  final Set<String> skip;
  final CaseStage? stage;
  final bool initiallyOpen;
  /// true 면 모든 단계에 맞는 곳(법률구조공단 등)만. 상담 답에 유형별 도움받을 곳이 따로 있을 때 겹치지 않게.
  final bool generalOnly;

  @override
  State<HelpAgencies> createState() => _HelpAgenciesState();
}

class _HelpAgenciesState extends State<HelpAgencies> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final list = [
      for (final a in agenciesFor(widget.stage))
        if ((!widget.generalOnly || a.stages == null) && !widget.skip.contains(a.contact)) a
    ];
    return Container(
      decoration: widget.flat
          ? null
          : BoxDecoration(color: Colors.white, border: Border.all(color: Px.ink, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!widget.flat)
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.centerLeft,
              child: Text('무료로 도움받을 곳 ${_open ? '▲' : '▼'}',
                  style: const TextStyle(fontFamily: Px.title, fontSize: 17)),
            ),
          ),
        ),
        if (_open || widget.flat) ...[
          for (final a in list)
            InkWell(
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: a.contact));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('${a.name} ${a.contact} 를 복사했어요')));
              },
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration:
                    const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFC9C3B5)))),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(a.name + (a.urgent ? '  · 먼저' : ''),
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: a.urgent ? Px.red : Px.ink)),
                      Text(a.what,
                          style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.4)),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(a.contact,
                        textAlign: TextAlign.right, style: const TextStyle(fontSize: 14, color: Px.blue)),
                  ),
                ]),
              ),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(10, 2, 10, 8),
            child: Text('누르면 번호·주소가 복사돼요. 2026년 12월 기준이라 바뀌었을 수 있어요.',
                style: TextStyle(fontSize: 11, color: Px.faint)),
          ),
        ],
      ]),
    );
  }
}
