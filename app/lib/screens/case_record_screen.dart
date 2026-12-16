import 'package:flutter/material.dart';

import '../data/case_repository.dart';
import '../data/models.dart';
import '../docs/doc_templates.dart';
import '../evidence/evidence_screen.dart';
import '../theme/app_colors.dart';
import '../ui/pixel.dart';
import '../widgets/info_widgets.dart';
import '../widgets/pixel_office_banner.dart';
import 'case_input_screen.dart';
import 'doc_draft_screen.dart';

/// 내 사건 기록 (목업 Case-Record.dc.html): 증거 목록(빠진 증거는 빨간 글씨), 타임라인 표,
/// 서류 초안 입구, 지금 할 일(상담 답변이 있으면).
class CaseRecordScreen extends StatefulWidget {
  const CaseRecordScreen({
    super.key,
    required this.repo,
    required this.caseId,
    this.todo = const [],
    this.saidInCounsel = const [],
    this.notice = false,
    this.fraudType,
  });
  final CaseRepository repo;
  final int caseId;
  final List<String> todo; // 마지막 상담 답변의 "지금 할 일"
  final List<String> saidInCounsel;
  final bool notice;
  final String? fraudType; // 상담에서 정해진 사기 유형 (저장 사건에는 없어서 null 이면 재판 단계에서 민사/형사를 묻는다)

  @override
  State<CaseRecordScreen> createState() => _CaseRecordScreenState();
}

class _CaseRecordScreenState extends State<CaseRecordScreen> {
  late Future<CaseBundle?> _bundle = widget.repo.load(widget.caseId);

  String _d(DateTime d) =>
      '${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';

  Future<void> _edit() async {
    await pxPush(context, (_) => CaseInputScreen(repo: widget.repo, caseId: widget.caseId));
    if (mounted) {
                    setState(() {
                      _bundle = widget.repo.load(widget.caseId);
                    });
                  }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('내 사건 · 증거와 타임라인'),
        actions: [IconButton(tooltip: '기록 고치기', onPressed: _edit, icon: const Icon(Icons.edit))],
      ),
      body: SafeArea(top: false, child: FutureBuilder<CaseBundle?>(
        future: _bundle,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('기록을 열지 못했어요: ${snap.error}'));
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: PixelDots());
          }
          final b = snap.data;
          if (b == null) return const Center(child: Text('이 사건 기록을 찾지 못했어요.'));
          final missing = b.missingEvidence.length;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const PixelOfficeBanner(height: 90),
              const SizedBox(height: 14),
              InformationCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(b.record.title,
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                  const SizedBox(height: 8),
                  Row(children: [
                    StatusBadge(b.record.stage.label),
                    const Spacer(),
                    if (b.record.damageAmount != null)
                      Text('피해 ${won(b.record.damageAmount!)}',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                  ]),
                ]),
              ),
              if (b.evidence.isNotEmpty) ...[
                const SizedBox(height: 14),
                InformationCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Expanded(
                          child: Text('증거 준비 현황',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                      Text('보유 ${b.evidence.where((e) => e.have).length}개 / 등록 ${b.evidence.length}개',
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.primary)),
                    ]),
                    const SizedBox(height: 10),
                    TaskProgressBar(
                        done: b.evidence.where((e) => e.have).length, total: b.evidence.length),
                    const SizedBox(height: 8),
                    const Text('적어 둔 증거 중 내가 가진 수예요. AI 확인 결과나 사건 해결 정도가 아니에요.',
                        style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  ]),
                ),
              ],
              const SizedBox(height: 18),
              _h('증거 목록'),
              _box(
                b.evidence.isEmpty
                    ? [const _Line('아직 적은 증거가 없어요.', faint: true)]
                    : [
                        for (var i = 0; i < b.evidence.length; i++)
                          _Line(
                            '${i + 1}. ${b.evidence[i].label}'
                            '${b.evidence[i].note.isEmpty ? '' : ' (${b.evidence[i].note})'}'
                            '${b.evidence[i].have ? '' : ' · 아직 없음'}',
                            red: !b.evidence[i].have,
                            last: i == b.evidence.length - 1,
                          ),
                      ],
              ),
              if (missing > 0) ...[
                const SizedBox(height: 8),
                Text('빠진 증거 $missing개가 있어요. 구하면 "기록 고치기"에서 있음으로 바꿔 주세요.',
                    style: const TextStyle(fontSize: 13, color: Px.red)),
              ],
              const SizedBox(height: 10),
              PixelButton(
                onTap: () async {
                  await pxPush(context,
                      (_) => EvidenceScreen(store: widget.repo.evidence, caseId: widget.caseId));
                  // 보관함에서 넣고 뺀 증거가 "증거 준비 현황"에 바로 반영되도록 다시 읽는다
                  if (mounted) {
                    setState(() {
                      _bundle = widget.repo.load(widget.caseId);
                    });
                  }
                },
                minHeight: 44,
                shadow: 0,
                border: 2,
                child: const Row(children: [
                  Expanded(
                    child: Text('증거 보관함 (사진·파일 넣기)',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                  ),
                  Text('›', style: TextStyle(fontSize: 18)),
                ]),
              ),
              const SizedBox(height: 18),
              _h('타임라인'),
              Container(
                decoration:
                    BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
                clipBehavior: Clip.antiAlias,
                child: Table(
                  columnWidths: const {0: FixedColumnWidth(84)},
                  children: [
                    const TableRow(
                      decoration: BoxDecoration(color: Px.sand),
                      children: [_Cell('날짜', bold: true), _Cell('내용', bold: true)],
                    ),
                    if (b.timeline.isEmpty)
                      const TableRow(children: [_Cell('-'), _Cell('아직 적은 일이 없어요.')]),
                    for (final t in b.timeline)
                      TableRow(
                        decoration:
                            const BoxDecoration(border: Border(top: BorderSide(color: Px.sand))),
                        children: [
                          _Cell(t.planned ? '[예정]' : (t.date == null ? '-' : _d(t.date!))),
                          _Cell(t.content),
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              const Text('기한은 상담 답변의 법령 조회 값으로만 확인해요',
                  style: TextStyle(fontSize: 12, color: Px.sub)),
              const SizedBox(height: 18),
              _h('서류 초안'),
              PixelButton(
                onTap: () => pxPush(
                    context,
                    (_) => DocDraftScreen(
                          notice: widget.notice,
                          store: widget.repo.drafts,
                          caseId: widget.caseId,
                          facts: DocFacts(
                            stage: b.record.stage,
                            fraudType: widget.fraudType,
                            amount: b.record.damageAmount,
                            timeline: b.timeline,
                            evidence: b.evidence,
                            summary: b.record.summary,
                            saidInCounsel: widget.saidInCounsel,
                          ),
                        )),
                color: Px.blue,
                minHeight: 48,
                shadow: 0,
                border: 2,
                child: const Row(children: [
                  Expanded(
                    child: Text('위 기록으로 탄원서·진술서 초안 만들기',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                  ),
                  Text('›', style: TextStyle(color: Colors.white, fontSize: 18)),
                ]),
              ),
              const SizedBox(height: 6),
              const Text('초안은 내가 읽고 고친 뒤 직접 내는 서류예요.',
                  style: TextStyle(fontSize: 12, color: Px.sub)),
              if (widget.todo.isNotEmpty) ...[
                const SizedBox(height: 18),
                _h('지금 할 일'),
                _box([
                  for (var i = 0; i < widget.todo.length; i++)
                    _Line('${i + 1}. ${widget.todo[i]}', last: i == widget.todo.length - 1),
                ]),
              ],
            ],
          );
        },
      )),
    );
  }

  Widget _h(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
      );

  Widget _box(List<Widget> children) => Container(
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
}

class _Line extends StatelessWidget {
  const _Line(this.text, {this.red = false, this.last = false, this.faint = false});
  final String text;
  final bool red, last, faint;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration:
            BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: Px.sand))),
        child: Text(text,
            style: TextStyle(
              fontSize: 14,
              color: red ? Px.red : (faint ? Px.sub : Px.ink),
              fontWeight: red ? FontWeight.bold : FontWeight.normal,
            )),
      );
}

class _Cell extends StatelessWidget {
  const _Cell(this.text, {this.bold = false});
  final String text;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Text(text,
            style: TextStyle(fontSize: 13, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
      );
}
