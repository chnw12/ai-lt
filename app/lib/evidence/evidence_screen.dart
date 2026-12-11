// 증거 보관함 (12/11). 사진·파일을 폰 안 암호화 DB 에 넣고 목록으로 본다.
// 사진은 먼저 "가릴 곳"을 상자로 덮고 → 폰이 글자를 읽어 → 증거로 볼 만한지 확인한 뒤 보관한다.
// 원본 사진은 서버로 가지 않는다. 서버에는 가린 사진에서 읽은 글(이름·번호 한 번 더 가림)만 간다.
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../guide/guide_api.dart';
import '../ui/pixel.dart';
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

  void _reload() => setState(() => _list = widget.store.list(widget.caseId));

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _addMenu() async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('사진 고르기 (송금·대화 캡처)'),
              onTap: () => Navigator.pop(c, 'gallery')),
          ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('사진 찍기'),
              onTap: () => Navigator.pop(c, 'camera')),
          ListTile(
              leading: const Icon(Icons.attach_file),
              title: const Text('파일 고르기 (PDF 등)'),
              onTap: () => Navigator.pop(c, 'file')),
        ]),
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
    await widget.store.add(EvidenceFile(
        caseId: widget.caseId, name: f.name, kind: '파일', note: '글자는 읽지 않았어요 (보관만)', data: f.bytes));
    if (mounted) {
      _toast('보관했어요');
      _reload();
    }
  }

  Future<void> _addPhoto(PickedFile f) async {
    if (f.bytes.length > kMaxEvidenceBytes) throw ArgumentError('사진이 너무 커요 (10MB 까지)');
    final masked = await Navigator.of(context)
        .push<Uint8List>(MaterialPageRoute(builder: (_) => PhotoMaskScreen(bytes: f.bytes)));
    if (masked == null || !mounted) return;
    setState(() => _working = '폰 안에서 글자를 읽고 있어요 (사진은 서버로 보내지 않아요)');
    final v = await checkEvidencePhoto(masked, reader: _reader, api: _api);
    if (!mounted) return;
    setState(() => _working = null);
    var keep = true;
    if (!v.usable) {
      keep = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                    title: const Text('증거로 보기 어려운 사진이에요'),
                    content: Text('${v.note}\n\n목록에는 "증거 아님"으로 표시해서 보관할 수도 있어요.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('넘어가기')),
                      TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('그래도 보관')),
                    ],
                  )) ??
          false;
    }
    if (!keep) return;
    await widget.store.add(EvidenceFile(
        caseId: widget.caseId,
        name: f.name,
        kind: v.kind,
        note: v.note,
        readText: v.readText,
        usable: v.usable,
        data: f.bytes));
    if (mounted) {
      _toast(v.usable ? '증거로 보관했어요' : '증거 아님으로 보관했어요');
      _reload();
    }
  }

  Future<void> _open(EvidenceFile e) async {
    final data = await widget.store.loadData(e.id!);
    if (!mounted || data == null) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(e.name, style: const TextStyle(fontSize: 15)),
        content: SingleChildScrollView(
          child: e.isImage
              ? Image.memory(data, errorBuilder: (_, __, ___) => const Text('사진을 열 수 없어요'))
              : Text('${(data.length / 1024).round()}KB 파일이에요. 이 앱에서는 미리 볼 수 없고, 경찰에 낼 때 원본을 쓰세요.'),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('닫기'))],
      ),
    );
  }

  Future<void> _delete(EvidenceFile e) async {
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
    if (!ok) return;
    await widget.store.delete(e.id!);
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Px.paper,
      appBar: AppBar(title: const Text('증거 보관함')),
      body: SafeArea(
        child: Column(children: [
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
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: pxBox(shadow: 3),
                    child: const Text(
                        '송금 내역·대화 캡처·계약서를 모아 두세요. 파일은 이 폰 안에서 암호화되어 저장되고, 서버로 올라가지 않아요.\n'
                        '사진은 이름·계좌번호를 상자로 가린 뒤 폰이 글자만 읽어요.',
                        style: TextStyle(fontSize: 13, height: 1.6, color: Px.sub)),
                  ),
                  const SizedBox(height: 12),
                  if (items.isEmpty)
                    const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                            child: Text('아직 넣은 증거가 없어요.', style: TextStyle(color: Px.sub)))),
                  for (final e in items) _tile(e),
                ]);
              },
            ),
          ),
          if (_working != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                const PixelDots(size: 16),
                const SizedBox(width: 8),
                Expanded(child: Text(_working!, style: const TextStyle(fontSize: 13, color: Px.sub))),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: PixelButton(
              onTap: _working != null ? null : _addMenu,
              color: Px.blue,
              minHeight: 52,
              alignment: Alignment.center,
              child: const Text('증거 넣기',
                  style: TextStyle(fontFamily: Px.title, fontSize: 20, color: Colors.white)),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _tile(EvidenceFile e) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: InkWell(
          onTap: () => _open(e),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Px.ink, width: 2)),
            child: Row(children: [
              Icon(e.isImage ? Icons.image : Icons.insert_drive_file, color: e.usable ? Px.ink : Px.red),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.kind,
                      style: TextStyle(
                          fontWeight: FontWeight.bold, color: e.usable ? Px.ink : Px.red)),
                  if (e.note.isNotEmpty)
                    Text(e.note, style: const TextStyle(fontSize: 12, color: Px.sub)),
                  Text(e.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Px.faint)),
                ]),
              ),
              IconButton(
                  tooltip: '지우기', onPressed: () => _delete(e), icon: const Icon(Icons.delete_outline)),
            ]),
          ),
        ),
      );
}
