// 증거 보관함 (12/11). 사진·파일을 폰 안 암호화 DB 에 넣고 목록으로 본다.
// 사진은 먼저 "가릴 곳"을 상자로 덮고 → 폰이 글자를 읽어 → 증거로 볼 만한지 확인한 뒤 보관한다.
// 원본 사진은 서버로 가지 않는다. 서버에는 가린 사진에서 읽은 글(이름·번호 한 번 더 가림)만 간다.
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../guide/guide_api.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../ui/pixel.dart';
import '../widgets/app_buttons.dart';
import '../widgets/info_widgets.dart';
import '../widgets/send_preview.dart';
import 'evidence_check.dart';
import 'evidence_store.dart';
import 'photo_mask_screen.dart';

/// 고른 파일 한 개
class PickedFile {
  PickedFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

Future<PickedFile?> pickPhoto(ImageSource source) async {
  final x = await ImagePicker().pickImage(source: source);
  if (x == null) return null;
  return PickedFile(x.name, await x.readAsBytes());
}

Future<PickedFile?> pickAnyFile() async {
  final r = await FilePicker.pickFiles(withData: true);
  final f = r?.files.single;
  if (f == null || f.bytes == null) return null;
  return PickedFile(f.name, f.bytes!);
}

class EvidenceScreen extends StatefulWidget {
  const EvidenceScreen({
    super.key,
    required this.store,
    required this.caseId,
    this.api,
    this.reader,
    this.photoPicker = pickPhoto,
    this.filePicker = pickAnyFile,
  });
  final EvidenceStore store;
  final int caseId;
  final GuideApi? api;
  final TextReader? reader;
  final Future<PickedFile?> Function(ImageSource) photoPicker;
  final Future<PickedFile?> Function() filePicker;

  @override
  State<EvidenceScreen> createState() => _EvidenceScreenState();
}

class _EvidenceScreenState extends State<EvidenceScreen> {
  late final GuideApi _api = widget.api ?? GuideApi();
  late final TextReader _reader = widget.reader ?? MlKitTextReader();
  late Future<List<EvidenceFile>> _list = widget.store.list(widget.caseId);
  String? _working; // 처리 중 안내 글

  void _reload() => setState(() {
        _list = widget.store.list(widget.caseId);
      });

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _addMenu() async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Align(
                alignment: Alignment.centerLeft,
                child: Text('어떤 증거를 넣을까요?',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary))),
            const SizedBox(height: 10),
            SelectionCard(
                icon: Icons.photo_library_outlined,
                title: '사진 고르기 (송금·대화 캡처)',
                subtitle: '고른 뒤 가릴 곳을 정해요',
                onTap: () => Navigator.pop(c, 'gallery')),
            const SizedBox(height: 8),
            SelectionCard(
                icon: Icons.photo_camera_outlined,
                title: '사진 찍기',
                onTap: () => Navigator.pop(c, 'camera')),
            const SizedBox(height: 8),
            SelectionCard(
                icon: Icons.attach_file_rounded,
                title: '파일 고르기 (PDF 등)',
                subtitle: '글자는 읽지 않고 보관만 해요',
                onTap: () => Navigator.pop(c, 'file')),
          ]),
        ),
      ),
    );
    if (pick == null || !mounted) return;
    try {
      if (pick == 'file') {
        final f = await widget.filePicker();
        if (f != null) await _saveFile(f);
      } else {
        final f = await widget.photoPicker(pick == 'camera' ? ImageSource.camera : ImageSource.gallery);
        if (f != null) await _addPhoto(f);
      }
    } on ArgumentError catch (e) {
      if (mounted) _toast('${e.message}');
    } catch (_) {
      if (mounted) _toast('파일을 가져오지 못했어요. 다시 해 주세요.');
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  Future<void> _saveFile(PickedFile f) async {
    if (f.bytes.length > kMaxEvidenceBytes) throw ArgumentError('파일이 너무 커요 (10MB 까지)');
    await widget.store.add(EvidenceFile(
        caseId: widget.caseId, name: f.name, kind: '파일', note: '글자는 읽지 않았어요 (보관만)', data: f.bytes));
    if (mounted) {
      _toast('보관했어요');
      _reload();
    }
  }

  Future<void> _addPhoto(PickedFile f) async {
    if (f.bytes.length > kMaxEvidenceBytes) throw ArgumentError('사진이 너무 커요 (10MB 까지)');
    final boxes = <MaskBox>[]; // 다시 가리기로 돌아와도 앞서 그린 상자를 남긴다
    while (true) {
      final masked = await Navigator.of(context)
          .push<Uint8List>(MaterialPageRoute(builder: (_) => PhotoMaskScreen(bytes: f.bytes, keepBoxes: boxes)));
      if (masked == null || !mounted) return;
      setState(() {
        _working = '폰 안에서 글자를 읽고 있어요';
      });
      final v = await checkEvidencePhoto(masked,
          reader: _reader, api: _api, confirm: (t) async => mounted ? confirmSend(context, t) : null);
      if (!mounted) return;
      setState(() => _working = null);
      final choice = await Navigator.of(context).push<EvidenceChoice>(
          MaterialPageRoute(builder: (_) => EvidenceResultScreen(verdict: v, fileName: f.name)));
      if (!mounted) return;
      if (choice == EvidenceChoice.redo) continue;
      if (choice != EvidenceChoice.keep) return;
      await widget.store.add(EvidenceFile(
          caseId: widget.caseId,
          name: f.name,
          kind: v.kind,
          note: v.note,
          readText: v.readText,
          usable: v.usable,
          data: f.bytes)); // 보관은 원본(폰 안 암호화). 가린 사진은 글자 읽기에만 쓰고 저장하지 않는다.
      if (mounted) {
        _toast(v.usable ? '증거로 보관했어요' : '증거 아님으로 보관했어요');
        _reload();
      }
      return;
    }
  }

  Future<void> _open(EvidenceFile e) async {
    final data = await widget.store.loadData(e.id!);
    if (!mounted || data == null) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => _EvidenceViewer(file: e, data: data, onDelete: () => _delete(e))));
  }

  /// 지우기 확인 후 지운다. 지웠으면 true
  Future<bool> _delete(EvidenceFile e) async {
    final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                  title: const Text('이 증거를 지울까요?'),
                  content: const Text('폰에서 지워지고 되돌릴 수 없어요.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
                    TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('지우기')),
                  ],
                )) ??
        false;
    if (!ok) return false;
    await widget.store.delete(e.id!);
    if (mounted) _reload();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('증거 보관함')),
      body: SafeArea(
        child: _working != null
            ? _processing()
            : Column(children: [
                Expanded(
                  child: FutureBuilder<List<EvidenceFile>>(
                    future: _list,
                    builder: (context, snap) {
                      if (snap.hasError) return const Center(child: Text('보관함을 열지 못했어요.'));
                      if (snap.connectionState != ConnectionState.done) {
                        return const Center(child: PixelDots());
                      }
                      final items = snap.data!;
                      return ListView(padding: const EdgeInsets.all(16), children: [
                        InformationCard(
                          color: AppColors.primarySoft,
                          child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Icon(Icons.lock_outline_rounded, size: 20, color: AppColors.primary),
                              SizedBox(width: 8),
                              Expanded(
                                  child: Text('이 폰 안에서 암호화되어 저장돼요',
                                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                            ]),
                            SizedBox(height: 6),
                            Text(
                                '사진·파일은 서버로 올라가지 않아요. 사진에서 읽은 글만 번호를 가려 AI 확인에 보내요. 이름은 상자로 덮어 주세요. 보관하는 건 원본이에요.',
                                style: TextStyle(fontSize: 13, height: 1.6, color: AppColors.textSecondary)),
                          ]),
                        ),
                        const SizedBox(height: 12),
                        if (items.isEmpty) _empty(),
                        for (final e in items) _tile(e),
                      ]);
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: PrimaryButton(label: '증거 넣기', icon: Icons.add_rounded, onPressed: _addMenu),
                ),
              ]),
      ),
    );
  }

  Widget _empty() => const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Column(children: [
          Icon(Icons.folder_open_rounded, size: 56, color: AppColors.textDisabled),
          SizedBox(height: 10),
          Text('아직 넣은 증거가 없어요.', style: TextStyle(fontSize: 16, color: AppColors.textSecondary)),
          SizedBox(height: 4),
          Text('송금 내역이나 대화 캡처부터 넣어 보세요.',
              style: TextStyle(fontSize: 13, color: AppColors.textDisabled)),
        ]),
      );

  Widget _processing() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const PixelDots(size: 28, color: AppColors.primary),
            const SizedBox(height: 16),
            Text(_working!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
            const SizedBox(height: 8),
            const Text('사진은 서버로 보내지 않아요.\n읽은 글에서 연락처·계좌번호를 가린 뒤 증거인지 확인해요.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, height: 1.6, color: AppColors.textSecondary)),
          ]),
        ),
      );

  Widget _tile(EvidenceFile e) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: InformationCard(
          padding: EdgeInsets.zero,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.card),
            onTap: () => _open(e),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(children: [
                _Thumb(file: e, store: widget.store),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.kind,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: e.usable ? AppColors.textPrimary : AppColors.emergencyText)),
                    if (e.note.isNotEmpty)
                      Text(e.note, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    Text(e.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: AppColors.textDisabled)),
                    const SizedBox(height: 4),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      const StatusBadge('보관 완료'),
                      StatusBadge(analysisStatus(kind: e.kind, note: e.note, usable: e.usable)),
                    ]),
                  ]),
                ),
                IconButton(
                    tooltip: '지우기',
                    onPressed: () => _delete(e),
                    icon: const Icon(Icons.delete_outline_rounded)),
              ]),
            ),
          ),
        ),
      );
}

/// 목록의 작은 사진 / 파일 아이콘
class _Thumb extends StatelessWidget {
  const _Thumb({required this.file, required this.store});
  final EvidenceFile file;
  final EvidenceStore store;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(file.isImage ? Icons.image_outlined : Icons.description_outlined,
        color: file.usable ? AppColors.primary : AppColors.emergency);
    final box = BoxDecoration(
        color: AppColors.primarySoft, borderRadius: BorderRadius.circular(8));
    if (!file.isImage) return Container(width: 56, height: 56, decoration: box, child: icon);
    return FutureBuilder<Uint8List?>(
      future: store.loadData(file.id!),
      builder: (c, s) => Container(
        width: 56,
        height: 56,
        clipBehavior: Clip.antiAlias,
        decoration: box,
        child: s.data == null
            ? icon
            : Image.memory(s.data!,
                fit: BoxFit.cover, cacheWidth: 160, errorBuilder: (_, __, ___) => icon),
      ),
    );
  }
}

class _EvidenceViewer extends StatelessWidget {
  const _EvidenceViewer({required this.file, required this.data, required this.onDelete});
  final EvidenceFile file;
  final Uint8List data;
  final Future<bool> Function() onDelete;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: Text(file.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)), actions: [
          IconButton(
              tooltip: '지우기',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () async {
                if (await onDelete() && context.mounted) Navigator.pop(context);
              }),
        ]),
        body: SafeArea(
          child: file.isImage
              ? InteractiveViewer(
                  child: Center(
                      child: Image.memory(data,
                          errorBuilder: (_, __, ___) => const Text('사진을 열 수 없어요'))))
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('${(data.length / 1024).round()}KB 파일이에요. 이 앱에서는 미리 볼 수 없고, 경찰에 낼 때 원본을 쓰세요.',
                      style: const TextStyle(fontSize: 15, height: 1.6))),
        ),
      );
}

enum EvidenceChoice { keep, skip, redo }

/// 증거 확인 결과 (서버 확인 뒤): 보관할지 정한다
class EvidenceResultScreen extends StatelessWidget {
  const EvidenceResultScreen({super.key, required this.verdict, required this.fileName});
  final EvidenceVerdict verdict;
  final String fileName;

  @override
  Widget build(BuildContext context) {
    final ok = verdict.usable;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('증거 확인 결과')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.all(16), children: [
              InformationCard(
                color: ok ? AppColors.successLight : AppColors.warning,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(ok ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded,
                        color: ok ? AppColors.success : AppColors.warningText),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(
                            verdict.note.startsWith(kAiFailedNote)
                                ? 'AI 확인은 못 했어요'
                                : verdict.note == kNotSentNote
                                ? 'AI 확인은 하지 않았어요'
                                : ok ? '증거로 볼 수 있어요' : '증거로 보기 어려운 사진이에요',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                  ]),
                  const SizedBox(height: 8),
                  Text('${verdict.kind}\n${verdict.note}', style: const TextStyle(fontSize: 14, height: 1.6)),
                ]),
              ),
              const SizedBox(height: 12),
              InformationCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const SectionTitle('폰이 읽은 글 (가린 뒤)'),
                  const SizedBox(height: 6),
                  Text(verdict.readText.isEmpty ? '읽힌 글이 없어요.' : verdict.readText,
                      maxLines: 12,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, height: 1.6, color: AppColors.textSecondary)),
                ]),
              ),
              if (!ok) ...[
                const SizedBox(height: 12),
                const Text('가릴 곳이 너무 넓었거나 사진이 흐리면 이렇게 나올 수 있어요. 다시 가려 볼 수도 있고, "증거 아님"으로 표시해서 보관할 수도 있어요.',
                    style: TextStyle(fontSize: 13, height: 1.6, color: AppColors.textSecondary)),
              ],
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              PrimaryButton(
                  label: ok ? '증거로 보관' : '그래도 보관 (증거 아님)',
                  onPressed: () => Navigator.pop(context, EvidenceChoice.keep)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    child: SecondaryButton(
                        label: '다시 가리기', onPressed: () => Navigator.pop(context, EvidenceChoice.redo))),
                const SizedBox(width: 8),
                Expanded(
                    child: SecondaryButton(
                        label: '넘어가기', onPressed: () => Navigator.pop(context, EvidenceChoice.skip))),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}
