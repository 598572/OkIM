import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/voice/voice_player.dart';

/// 语音点按决策纯函数（微信语义）。
/// 修复前：pause 不清活动状态 → UI isPlaying 恒 true（停不下来）；
///         暂停态再点走 seek(0) → 续播变成重播。
void main() {
  group('voiceTapAction', () {
    test('不是同一条消息 → 停旧播新（无论旧消息是否在播）', () {
      expect(
        voiceTapAction(isSameMsg: false, isPlaying: true),
        VoiceTapAction.stopAndPlay,
      );
      expect(
        voiceTapAction(isSameMsg: false, isPlaying: false),
        VoiceTapAction.stopAndPlay,
      );
    });

    test('同一条消息正在播 → 暂停', () {
      expect(
        voiceTapAction(isSameMsg: true, isPlaying: true),
        VoiceTapAction.pause,
      );
    });

    test('同一条消息已暂停 → 从当前位置续播（不是重播）', () {
      expect(
        voiceTapAction(isSameMsg: true, isPlaying: false),
        VoiceTapAction.resume,
      );
    });
  });
}
