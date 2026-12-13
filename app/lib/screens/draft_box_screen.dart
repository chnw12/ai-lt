// 서류함 + "서류 작성" 탭의 첫 화면 (12/13). 쓰던 서류를 사건별로 보고, 다시 열어 고치거나 지운다.
// 서류는 폰 안 암호화 DB 에만 저장되고 서버로 가지 않는다.
import 'package:flutter/material.dart';

import '../data/case_repository.dart';
import '../docs/doc_templates.dart';
import '../docs/draft_store.dart';
import '../theme/app_colors.dart';
import '../ui/pixel.dart';
import '../widgets/app_buttons.dart';
import '../widgets/info_widgets.dart';
import '../case_feature_entry.dart';
import '../widgets/app_bottom_nav.dart';
import 'doc_draft_screen.dart';

class DraftBoxScreen extends StatefulWidget {
  const DraftBoxScreen({super.key, required this.repo, this.caseId, this.facts = const DocFacts(), this.notice = false});
  final CaseRepository repo;
  final int? caseId; // 주면 그 사건 서류만
  final DocFacts facts; // 새 서류를 만들 때 쓸 상담·사건 내용
  final bool notice;

  @override
  State<DraftBoxScreen> createState() => _DraftBoxScreenState();
}

class _DraftBoxScreenState extends State<DraftBoxScreen> {
  late Future<(List<SavedDraft>, Map<int, String>)> _data = _load();

  Future<(List<SavedDraft>, Map<int, String>)> _load() async {
    final drafts = await widget.repo.drafts.list(caseId: widget.caseId);
    final names = <int, String>{};
    for (final c in await widget.repo.listCases()) {
      if (c.id != null) names[c.id!] = c.title;
    }
    return (drafts, names);
  }

  void _reload() => setState(() {
        _data = _load();
      });

  Future<void> _new() async {
    await pxPush(
        context,
        (_) => DocDraftScreen(
            facts: widget.facts,
            notice: widget.notice,
            store: widget.repo.drafts,
            caseId: widget.caseId));
    if (mounted) _reload();
  }

  Future<void> _open(SavedDraft d) async {
    await pxPush(
        context,
        (_) => DocDraftScreen(
            facts: widget.facts,
            store: widget.repo.drafts,
            caseId: d.caseId,
            resume: d));
    if (mounted) _reload();
  }

  Future<void> _delete(SavedDraft d) async {
    final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                  title: const Text('이 서류를 지울까요?'),
                  content: const Text('서류함에서 지워지고 되돌릴 수 없어요.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
                    TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('지우기')),
                  ],
                )) ??
        false;
    if (!ok) return;
    await widget.repo.drafts.delete(d.id!);
    if (mounted) _reload();
  }

  static String _date(DateTime t) => '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('서류함')),
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: FutureBuilder<(List<SavedDraft>, Map<int, String>)>(
                future: _data,
                builder: (context, snap) {
                  if (snap.hasError) return const Center(child: Text('서류함을 열지 못했어요.'));
                  if (!snap.hasData) return const Center(child: PixelDots());
                  final (drafts, names) = snap.data!;
                  return ListView(padding: const EdgeInsets.all(16), children: [
                    const InformationCard(
                      color: AppColors.primarySoft,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.lock_outline_rounded, size: 20, color: AppColors.primary),
                        SizedBox(width: 8),
                        Expanded(
                            child: Text('쓰던 서류는 이 폰 안에서 암호화되어 저장돼요. 서버로 올라가지 않아요.',
                                style: TextStyle(fontSize: 13, height: 1.6, color: AppColors.textSecondary))),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    if (drafts.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Column(children: [
                          Icon(Icons.description_outlined, size: 56, color: AppColors.textDisabled),
                          SizedBox(height: 10),
                          Text('저장한 서류가 없어요.', style: TextStyle(fontSize: 16, color: AppColors.textSecondary)),
                          SizedBox(height: 4),
                          Text('서류 초안을 만들고 "서류함에 저장"을 누르면 여기에 모여요.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: AppColors.textDisabled)),
                        ]),
                      ),
                    for (final d in drafts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: InformationCard(
                          padding: EdgeInsets.zero,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _open(d),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                              child: Row(children: [
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(d.kind.label,
                                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 2),
                                    Text(
                                        '${d.caseId == null ? '사건 연결 없음' : (names[d.caseId] ?? '사건 ${d.caseId}')} · ${_date(d.updatedAt)} 수정',
                                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                                    const SizedBox(height: 4),
                                    Wrap(spacing: 6, children: [
                                      const StatusBadge.draft('초안'),
                                      if (d.body.contains('[')) const StatusBadge.warn('빈칸 있음'),
                                    ]),
                                  ]),
                                ),
                                IconButton(
                                    tooltip: '서류 지우기',
                                    onPressed: () => _delete(d),
                                    icon: const Icon(Icons.delete_outline_rounded)),
                              ]),
                            ),
                          ),
                        ),
                      ),
                  ]);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: PrimaryButton(label: '새 서류 만들기', icon: Icons.add_rounded, onPressed: _new),
            ),
            if (widget.caseId == null)
              AppBottomNav(current: AppTab.docs, onTap: (t) => goTab(context, AppTab.docs, t)),
          ]),
        ),
      );
}
