import 'package:flutter/material.dart';

import '../counsel/counsel_screen.dart';
import '../data/case_repository.dart';
import '../data/models.dart';
import '../ui/pixel.dart';
import 'case_input_screen.dart';
import 'case_record_screen.dart';

/// "사건 불러오기" 창 (목업 Main 의 저장 슬롯). 슬롯을 누르면 그 사건으로 상담을 이어간다.
Future<void> showSaveSlotDialog(BuildContext context, CaseRepository repo) => showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: '닫기',
      barrierColor: const Color(0x990F111E),
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (ctx, _, __) => _SlotDialog(repo: repo),
    );

class _SlotDialog extends StatefulWidget {
  const _SlotDialog({required this.repo});
  final CaseRepository repo;

  @override
  State<_SlotDialog> createState() => _SlotDialogState();
}

class _SlotDialogState extends State<_SlotDialog> {
  late Future<List<CaseRecord>> _cases = widget.repo.listCases();
  bool _manage = false; // 사건 관리 중: 오른쪽 기록 버튼이 X(삭제)로 바뀐다

  /// 슬롯에 보이는 "DAY n": 피해 날(없으면 처음 저장한 날)부터 며칠째인지
  static String _day(CaseRecord c) {
    final from = c.incidentDate ?? c.createdAt;
    final d = DateTime.now().difference(DateTime(from.year, from.month, from.day)).inDays + 1;
    return 'DAY ${d < 1 ? 1 : d}';
  }

  Future<void> _confirmDelete(CaseRecord c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('삭제하시겠습니까?'),
        content: Text('"${c.title}" 기록이 이 기기에서 지워지고 되돌릴 수 없어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('삭제')),
        ],
      ),
    );
    if (ok != true || c.id == null) return;
    await widget.repo.delete(c.id!);
    if (!mounted) return;
    setState(() {
      _cases = widget.repo.listCases();
    });
  }

  Future<void> _go(Widget Function(BuildContext) page) async {
    final nav = Navigator.of(context);
    nav.pop();
    await nav.push(PixelWipeRoute(builder: page));
  }

  @override
  Widget build(BuildContext context) {
    final title = const TextStyle(fontFamily: Px.title, fontSize: 18, color: Px.ink);
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Material(
            color: Colors.transparent,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420, maxHeight: 620),
              padding: const EdgeInsets.all(18),
              decoration: pxBox(shadow: 5),
              child: FutureBuilder<List<CaseRecord>>(
                future: _cases,
                builder: (context, snap) {
                  final cases = snap.data ?? const <CaseRecord>[];
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('사건 불러오기',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontFamily: Px.title, fontSize: 26, color: Px.ink)),
                      const SizedBox(height: 10),
                      if (snap.hasError)
                        Text('기록을 열지 못했어요: ${snap.error}',
                            style: const TextStyle(color: Px.red, fontSize: 13)),
                      if (!snap.hasData && !snap.hasError)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: PixelDots()),
                        ),
                      Flexible(
                        child: ListView(shrinkWrap: true, children: [
                          for (final c in cases)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _Slot(
                                title: c.title,
                                day: _day(c),
                                sub:
                                    '${c.stage.label} · ${c.updatedAt.month}/${c.updatedAt.day} 저장',
                                titleStyle: title,
                                onTap: () =>
                                    _go((_) => CounselScreen(repo: widget.repo, caseId: c.id)),
                                manage: _manage,
                                onRecord: () =>
                                    _go((_) => CaseRecordScreen(repo: widget.repo, caseId: c.id!)),
                                onDelete: () => _confirmDelete(c),
                              ),
                            ),
                          // 빈 슬롯 → 새 사건 적기
                          InkWell(
                            onTap: () async {
                              final nav = Navigator.of(context);
                              await nav.push(PixelWipeRoute(
                                  builder: (_) => CaseInputScreen(repo: widget.repo)));
                              if (mounted) setState(() => _cases = widget.repo.listCases());
                            },
                            child: DashedBox(
                              child: Center(
                                child: Text(cases.isEmpty ? '빈 슬롯 · 눌러서 사건 적기' : '빈 슬롯 · 새 사건 적기',
                                    style: const TextStyle(color: Px.sub, fontSize: 13)),
                              ),
                            ),
                          ),
                        ]),
                      ),
                      const SizedBox(height: 10),
                      PixelButton(
                        onTap: () => Navigator.of(context).pop(),
                        color: Px.ink,
                        minHeight: 44,
                        shadow: 0,
                        border: 0,
                        alignment: Alignment.center,
                        child: const Text('닫기',
                            style:
                                TextStyle(fontFamily: Px.title, fontSize: 18, color: Colors.white)),
                      ),
                      if (cases.isNotEmpty)
                        TextButton(
                          onPressed: () => setState(() => _manage = !_manage),
                          child: Text(_manage ? '관리 끝내기' : '사건 관리 (지우기)',
                              style: const TextStyle(color: Px.sub, fontSize: 13)),
                        ),
                      const Text('사건 데이터는 이 기기에만 암호화해서 저장돼요',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Px.sub)),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Slot extends StatelessWidget {
  const _Slot({
    required this.title,
    required this.day,
    required this.sub,
    required this.titleStyle,
    required this.onTap,
    required this.onRecord,
    required this.onDelete,
    this.manage = false,
  });
  final String title, day, sub;
  final TextStyle titleStyle;
  final VoidCallback onTap, onRecord, onDelete;
  final bool manage;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(border: Border.all(color: Px.ink, width: 2)),
        child: Row(children: [
          Expanded(
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                        child: Text(title,
                            style: titleStyle, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text(day, style: titleStyle),
                  ]),
                  const SizedBox(height: 2),
                  Text(sub, style: const TextStyle(fontSize: 12, color: Px.sub)),
                ]),
              ),
            ),
          ),
          IconButton(
            tooltip: manage ? '이 사건 삭제' : '내 사건 기록 보기',
            onPressed: manage ? onDelete : onRecord,
            icon: Icon(manage ? Icons.close : Icons.article_outlined, color: manage ? Px.red : Px.ink),
          ),
        ]),
      );
}
