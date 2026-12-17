import 'package:flutter/material.dart';

import '../data/case_repository.dart';
import '../data/models.dart';
import '../theme/app_colors.dart';

/// 사건 입력 화면. 새 사건(caseId 없음) 또는 이어하기(caseId 있음).
/// 저장 버튼을 누르면 기기 안 암호화 DB 에만 저장한다. 서버로는 아무것도 안 보낸다.
class CaseInputScreen extends StatefulWidget {
  const CaseInputScreen({super.key, required this.repo, this.caseId});

  final CaseRepository repo;
  final int? caseId;

  @override
  State<CaseInputScreen> createState() => _CaseInputScreenState();
}

class _CaseInputScreenState extends State<CaseInputScreen> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _amount = TextEditingController();
  final _summary = TextEditingController();

  int? _id;
  DateTime? _createdAt;
  CaseStage _stage = CaseStage.beforeReport;
  DateTime? _incidentDate;
  final List<_TimelineRow> _timeline = [];
  final List<_EvidenceRow> _evidence = [];

  bool _loading = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.caseId != null) _load(widget.caseId!);
  }

  Future<void> _load(int id) async {
    setState(() => _loading = true);
    final b = await widget.repo.load(id);
    if (!mounted) return;
    if (b != null) {
      final r = b.record;
      _id = r.id;
      _createdAt = r.createdAt;
      _title.text = r.title;
      _amount.text = r.damageAmount?.toString() ?? '';
      _summary.text = r.summary;
      _stage = r.stage;
      _incidentDate = r.incidentDate;
      _timeline
        ..clear()
        ..addAll(b.timeline.map(_TimelineRow.from));
      _evidence
        ..clear()
        ..addAll(b.evidence.map(_EvidenceRow.from));
    }
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _summary.dispose();
    for (final r in _timeline) {
      r.dispose();
    }
    for (final r in _evidence) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final record = CaseRecord(
        id: _id,
        title: _title.text.trim(),
        stage: _stage,
        damageAmount: int.tryParse(_amount.text.replaceAll(',', '').trim()),
        incidentDate: _incidentDate,
        summary: _summary.text.trim(),
        createdAt: _createdAt,
      );
      final id = await widget.repo.save(CaseBundle(
        record: record,
        timeline: _timeline
            .where((r) => r.content.text.trim().isNotEmpty)
            .map((r) => r.toEvent())
            .toList(),
        evidence: _evidence
            .where((r) => r.label.text.trim().isNotEmpty)
            .map((r) => r.toItem())
            .toList(),
      ));
      _id = id;
      _createdAt ??= record.createdAt;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('이 기기에 암호화해서 저장했어요. 서버로는 보내지 않아요.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('저장하지 못했어요: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<DateTime?> _pickDate(DateTime? initial) => showDatePicker(
        context: context,
        initialDate: initial ?? DateTime.now(),
        firstDate: DateTime(2000),
        lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
      );

  String _fmt(DateTime? d) => d == null
      ? '날짜 고르기'
      : '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final missing = _evidence.where((e) => !e.have).length;
    return Scaffold(
      appBar: AppBar(title: Text(_id == null ? '새 사건 적기' : '내 사건 고치기')),
      body: SafeArea(top: false, child: _loading
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: Column(children: [
               Expanded(child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const _Notice(
                      '여기 적은 내용은 이 폰 안에만 암호화되어 저장돼요. '
                      '이름·연락처·계좌번호는 적지 않아도 돼요.'),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _title,
                    decoration: const InputDecoration(
                      labelText: '사건 이름',
                      hintText: '예: 중고거래 35만원',
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? '사건 이름을 적어 주세요' : null,
                  ),
                  const SizedBox(height: 16),
                  Text('지금 어디까지 왔나요?',
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final s in CaseStage.values)
                        ChoiceChip(
                          label: Text(s.label),
                          selected: _stage == s,
                          onSelected: (_) => setState(() => _stage = s),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(
                      child: TextFormField(
                        controller: _amount,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: '피해 금액(원)', hintText: '350000'),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null;
                          return int.tryParse(v.replaceAll(',', '').trim()) ==
                                  null
                              ? '숫자만 적어 주세요'
                              : null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton(
                      onPressed: () async {
                        final d = await _pickDate(_incidentDate);
                        if (d != null) setState(() => _incidentDate = d);
                      },
                      child: Text('피해 날짜: ${_fmt(_incidentDate)}'),
                    ),
                  ]),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _summary,
                    minLines: 3,
                    maxLines: 8,
                    decoration: const InputDecoration(
                      labelText: '무슨 일이 있었나요?',
                      hintText: '편하게 적어 주세요. 나중에 상담에서 더 물어볼게요.',
                      alignLabelWithHint: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 24),
                  _SectionHeader(
                    title: '타임라인',
                    onAdd: () => setState(() => _timeline.add(_TimelineRow())),
                  ),
                  for (final row in _timeline)
                    _timelineTile(row),
                  if (_timeline.isEmpty)
                    const _Empty('날짜별로 있었던 일을 하나씩 추가해요.'),
                  const SizedBox(height: 24),
                  _SectionHeader(
                    title: '증거 목록',
                    onAdd: () => setState(() => _evidence.add(_EvidenceRow())),
                  ),
                  for (final row in _evidence) _evidenceTile(row),
                  if (_evidence.isEmpty)
                    const _Empty('가지고 있는 증거, 아직 없는 증거를 적어요. 파일은 올리지 않아요.'),
                  if (missing > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('빠진 증거 $missing개가 있어요.',
                          style: const TextStyle(color: AppColors.emergencyText)),
                    ),
                  const SizedBox(height: 8),
                  const Text('가상 사건으로 테스트해 주세요. 절차 정보 안내이며 결과를 단정하지 않아요.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      textAlign: TextAlign.center),
                ],
              )),
              // 저장 버튼은 아래에 고정 (길게 적어도 항상 보인다)
              Container(
                decoration: const BoxDecoration(
                    color: AppColors.surface, border: Border(top: BorderSide(color: AppColors.divider))),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '저장 중…' : '이 기기에 저장하기'),
                  ),
                ),
              ),
            ]),
            )),
    );
  }

  Widget _timelineTile(_TimelineRow row) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
          child: Column(children: [
            Row(children: [
              TextButton(
                onPressed: () async {
                  final d = await _pickDate(row.date);
                  if (d != null) setState(() => row.date = d);
                },
                child: Text(_fmt(row.date)),
              ),
              const Spacer(),
              const Text('예정'),
              Checkbox(
                value: row.planned,
                onChanged: (v) => setState(() => row.planned = v ?? false),
              ),
              IconButton(
                tooltip: '지우기',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                  _timeline.remove(row);
                  row.dispose();
                }),
              ),
            ]),
            TextField(
              controller: row.content,
              decoration: const InputDecoration(hintText: '예: 판매자 연락 두절'),
            ),
          ]),
        ),
      );

  Widget _evidenceTile(_EvidenceRow row) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
          child: Column(children: [
            Row(children: [
              Expanded(
                child: TextField(
                  controller: row.label,
                  style: TextStyle(color: row.have ? null : Colors.red),
                  decoration:
                      const InputDecoration(hintText: '예: 판매자와 나눈 채팅 캡처'),
                ),
              ),
              IconButton(
                tooltip: '지우기',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                  _evidence.remove(row);
                  row.dispose();
                }),
              ),
            ]),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: row.note,
                  decoration: const InputDecoration(hintText: '메모 (예: 11/02~11/05)'),
                ),
              ),
              const SizedBox(width: 8),
              const Text('가지고 있어요'),
              Switch(
                value: row.have,
                onChanged: (v) => setState(() => row.have = v),
              ),
            ]),
          ]),
        ),
      );
}

class _TimelineRow {
  _TimelineRow({this.date, String content = '', this.planned = false})
      : content = TextEditingController(text: content);

  factory _TimelineRow.from(TimelineEvent e) =>
      _TimelineRow(date: e.date, content: e.content, planned: e.planned);

  DateTime? date;
  bool planned;
  final TextEditingController content;

  TimelineEvent toEvent() =>
      TimelineEvent(date: date, content: content.text.trim(), planned: planned);

  void dispose() => content.dispose();
}

class _EvidenceRow {
  _EvidenceRow({String label = '', String note = '', this.have = true})
      : label = TextEditingController(text: label),
        note = TextEditingController(text: note);

  factory _EvidenceRow.from(EvidenceItem e) =>
      _EvidenceRow(label: e.label, note: e.note, have: e.have);

  bool have;
  final TextEditingController label;
  final TextEditingController note;

  EvidenceItem toItem() => EvidenceItem(
      label: label.text.trim(), note: note.text.trim(), have: have);

  void dispose() {
    label.dispose();
    note.dispose();
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.onAdd});
  final String title;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Row(children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const Spacer(),
        TextButton.icon(
            onPressed: onAdd, icon: const Icon(Icons.add), label: const Text('추가')),
      ]);
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(12),
          color: AppColors.primarySoft,
        ),
        child: Row(children: [
          const Icon(Icons.lock_outline, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ]),
      );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(text, style: const TextStyle(color: Colors.black54)),
      );
}
