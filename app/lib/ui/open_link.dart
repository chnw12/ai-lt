// 번호·사이트 주소를 눌러 바로 이동 (전화 걸기 / 브라우저). 안 열리면 복사로 대신한다.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// 전화번호면 tel:, 사이트 주소면 https:, 그 밖이면 null.
Uri? contactUri(String contact) {
  final c = contact.trim();
  if (RegExp(r'^[0-9][0-9\-]{2,}$').hasMatch(c)) return Uri(scheme: 'tel', path: c.replaceAll('-', ''));
  if (RegExp(r'^(https?://)?[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)+(/\S*)?$').hasMatch(c)) {
    return Uri.parse(c.startsWith('http') ? c : 'https://$c');
  }
  return null;
}

/// 테스트에서 화면의 줄을 눌렀을 때 실제 앱을 열지 않고 확인하려고 바꿔 끼운다.
@visibleForTesting
Future<bool> Function(Uri uri)? debugLauncher;

/// 눌렀을 때: 이동을 시도하고, 못 열면 복사한다.
Future<void> openContact(BuildContext context, String name, String contact,
    {Future<bool> Function(Uri uri)? launcher}) async {
  final uri = contactUri(contact);
  var opened = false;
  if (uri != null) {
    try {
      opened = await (launcher ??
          debugLauncher ??
          (u) => launchUrl(u, mode: LaunchMode.externalApplication))(uri);
    } catch (_) {
      opened = false;
    }
  }
  if (opened || !context.mounted) return;
  await copyContact(context, name, contact);
}

Future<void> copyContact(BuildContext context, String name, String contact) async {
  await Clipboard.setData(ClipboardData(text: contact));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$name $contact 를 복사했어요')));
}
