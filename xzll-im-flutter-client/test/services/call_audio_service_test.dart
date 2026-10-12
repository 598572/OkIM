import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/services/call_audio_service.dart';

/// ch7w 音视频域修复批 4（CH7W-034）来电震动测试：
/// startRingtone 除播放铃声外必须触发系统震动；震动实现可注入替换（测试环境无 native）。
/// AudioPlayer 平台通道在测试环境无响应实现，startRingtone 的音频段会挂起且不可控，
/// 故不 await 整个流程——震动调用位于音频播放之前、同步触发，断言其副作用即可。
void main() {
  test('CH7W-034 来电振铃 startRingtone 触发系统震动（vibrate 可注入替换）', () async {
    var vibrated = false;
    final original = CallAudioService.vibrate;
    CallAudioService.vibrate = () async => vibrated = true;
    try {
      final svc = CallAudioService();
      // 不 await：音频段在测试环境挂起属 just_audio 平台行为，与震动链路解耦
      svc.startRingtone().ignore();
      expect(vibrated, isTrue);
    } finally {
      CallAudioService.vibrate = original;
    }
  });
}
