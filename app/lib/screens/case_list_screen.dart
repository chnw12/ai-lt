import 'package:flutter/material.dart';

import '../case_feature_entry.dart';
import '../counsel/counsel_screen.dart';
import '../data/case_repository.dart';
import '../data/models.dart';
import '../theme/app_colors.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/app_buttons.dart';
import '../widgets/info_widgets.dart';
import 'case_input_screen.dart';
import 'case_record_screen.dart';

/// "내 사건" 화면: 이 기기에 저장된 사건 목록.
class CaseListScreen extends StatefulWidget {
  const CaseListScreen({super.key, required this.repo});
  final CaseRepository repo;

  @override
  State<CaseListScreen> createState() => _CaseListScreenState();
}

class _CaseListScreenState extends State<CaseListScreen> {
  late Future<List<CaseRecord>> _cases;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => setState(() {
        _cases = widget.repo.listCases();
      });

  Future<void> _open({int? caseId}) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CaseInputScreen(repo: widget.repo, caseId: caseId)));
    _reload();
  }

  Future<void> _confirmDelete(CaseRecord c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('이 사건을 지울까요?'),
        content: Text('"${c.title}" 기록이 이 기기에서 지워지고 되돌릴 수 없어요.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('지우기')),
        ],
      ),
    );
    if (ok == true) {
      await widget.repo.delete(c.id!);
      _reload();
    }
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) _reload();
  }

  Widget _card(CaseRecord c) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: InformationCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Text(c.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
              ),
              PopupMenuButton<String>(
                tooltip: '고치기·지우기',
                onSelected: (v) => v == 'edit' ? _open(caseId: c.id) : _confirmDelete(c),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('고치기')),
                  PopupMenuItem(value: 'delete', child: Text('지우기')),
                ],
              ),
            ]),
            Text('${c.stage.label} · ${c.updatedAt.month}월 ${c.updatedAt.day}일 저장',
                style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                  child: SecondaryButton(
                      label: '이어서 상담',
                      onPressed: () => _push(CounselScreen(repo: widget.repo, caseId: c.id)))),
              const SizedBox(width: 8),
              Expanded(
                  child: SecondaryButton(
                      label: '기록 보기',
                      onPressed: () => _push(CaseRecordScreen(repo: widget.repo, caseId: c.id!)))),
            ]),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('내 사건')),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: FutureBuilder<List<CaseRecord>>(
              future: _cases,
              builder: (context, snap) {
                if (snap.hasError) {
                  return Center(child: Text('기록을 열지 못했어요: ${snap.error}'));
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final cases = snap.data!;
                return ListView(padding: const EdgeInsets.all(16), children: [
                  if (cases.isEmpty)
                    const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(child: Text('저장된 사건이 없어요.'))),
                  for (final c in cases) _card(c),
                  PrimaryButton(label: '새 사건 적기', icon: Icons.add_rounded, onPressed: () => _open()),
                  const SizedBox(height: 10),
                  const Text('사건 기록은 이 기기에만 암호화해서 저장돼요',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                ]);
              },
            ),
          ),
          AppBottomNav(current: AppTab.cases, onTap: (t) => goTab(context, AppTab.cases, t)),
        ]),
      ),
    );
  }
}
