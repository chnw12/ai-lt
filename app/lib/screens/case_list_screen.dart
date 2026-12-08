import 'package:flutter/material.dart';

import '../data/case_repository.dart';
import '../data/models.dart';
import 'case_input_screen.dart';

/// "이어하기" 화면. 게임 저장 슬롯처럼 이 기기에 저장된 사건을 고른다.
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
        _cases = widget.repo.listCases(); // 화살표(=>)로 쓰면 Future 가 반환돼 setState 오류가 난다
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('이어하기')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(),
        icon: const Icon(Icons.add),
        label: const Text('새 사건'),
      ),
      body: SafeArea(top: false, child: FutureBuilder<List<CaseRecord>>(
        future: _cases,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text('기록을 열지 못했어요: ${snap.error}'));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final cases = snap.data!;
          if (cases.isEmpty) {
            return const Center(child: Text('저장된 사건이 없어요.'));
          }
          return ListView.separated(
            itemCount: cases.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final c = cases[i];
              final d = c.updatedAt;
              return ListTile(
                title: Text(c.title),
                subtitle: Text(
                    '${c.stage.label} · ${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} 저장'),
                onTap: () => _open(caseId: c.id),
                trailing: IconButton(
                  tooltip: '지우기',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _confirmDelete(c),
                ),
              );
            },
          );
        },
      )),
    );
  }
}
