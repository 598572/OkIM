import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/voice/voice_wave_bar.dart';

/// 语音波形条：播放动画不得改变 widget 尺寸。
/// 修复前：SizedBox 只限宽不限高，播放时 bar 最高到 28、静止时 8~18，
///         气泡/列表高度逐帧变化 → 整页跳动。
void main() {
  testWidgets('播放态与静止态高度恒定（气泡不跳动）', (tester) async {
    double pumpAndMeasure(bool isPlaying) {
      return tester.getSize(find.byType(VoiceWaveBar)).height;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceWaveBar(
            isPlaying: false,
            activeColor: Colors.black,
            inactiveColor: Colors.grey,
          ),
        ),
      ),
    );
    final idleHeight = pumpAndMeasure(false);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceWaveBar(
            isPlaying: true,
            activeColor: Colors.black,
            inactiveColor: Colors.grey,
          ),
        ),
      ),
    );
    // 播放态推进多帧动画，验证每帧高度都不变
    var playingHeight = pumpAndMeasure(true);
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final h = pumpAndMeasure(true);
      expect(h, playingHeight, reason: '播放动画帧间高度不应变化');
    }

    // 修复前：idle≈18（max base）、playing 可达 28 → 高度不等 (RED)
    // 修复后：固定 28，二者相等 (GREEN)
    expect(playingHeight, idleHeight);
    expect(playingHeight, 28);
    expect(tester.takeException(), isNull);
  });

  testWidgets('idle → playing → idle 切换高度稳定', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceWaveBar(
            isPlaying: false,
            activeColor: Colors.black,
            inactiveColor: Colors.grey,
          ),
        ),
      ),
    );
    final h0 = tester.getSize(find.byType(VoiceWaveBar)).height;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceWaveBar(
            isPlaying: true,
            activeColor: Colors.black,
            inactiveColor: Colors.grey,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final h1 = tester.getSize(find.byType(VoiceWaveBar)).height;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceWaveBar(
            isPlaying: false,
            activeColor: Colors.black,
            inactiveColor: Colors.grey,
          ),
        ),
      ),
    );
    final h2 = tester.getSize(find.byType(VoiceWaveBar)).height;

    expect(h1, h0);
    expect(h2, h0);
    expect(tester.takeException(), isNull);
  });
}
