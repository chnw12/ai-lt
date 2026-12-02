import 'package:flutter/material.dart';

import 'case_feature_entry.dart';

void main() => runApp(const AiLtApp());

class AiLtApp extends StatelessWidget {
  const AiLtApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'AI 변호인단',
        theme: ThemeData(colorSchemeSeed: const Color(0xFF3E6FD8), useMaterial3: true),
        home: const HomeScreen(),
      );
}

/// 홈 (목업 1번): 상담 시작하기 + 이어하기
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFBFD9F2),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.person, size: 96), // TODO: 도트 캐릭터 (둠칫둠칫)
                const SizedBox(height: 16),
                const Text('AI 변호인단',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                const SizedBox(height: 32),
                FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.all(18)),
                  onPressed: () => openCounsel(context),
                  child: const Text('상담 시작하기', style: TextStyle(fontSize: 18)),
                ),
                const SizedBox(height: 6),
                const Text('상담사와 1:1로 이야기해요 · 상담 중에 글로만 보기로 바꿀 수 있어요',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 13)),
                const SizedBox(height: 16),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white, padding: const EdgeInsets.all(16)),
                  onPressed: () => openCaseList(context),
                  child: const Text('이어하기'),
                ),
              ],
            ),
          ),
        ),
      );
}
