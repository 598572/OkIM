import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:xzll_im_flutter_client/models/domain/remote_participant_track.dart';

/// 6.1 LiveKitService 多参与者改造：参与者列表纯逻辑单测。
///
/// upsert/remove/reconcile 均为纯函数（不依赖 GetX / livekit native），
/// 事件接线部分（Room.events → 列表更新）响应式结构单测钉不住，走真机验证。
class _FakeVideoTrack extends Fake implements VideoTrack {}

class _FakeAudioTrack extends Fake implements AudioTrack {}

RemoteParticipantTrack _track(
  String identity, {
  String? name,
  VideoTrack? video,
  AudioTrack? audio,
  bool hasAudio = false,
  bool videoMuted = false,
}) {
  return RemoteParticipantTrack(
    identity: identity,
    name: name,
    videoTrack: video,
    audioTrack: audio,
    hasAudio: hasAudio,
    videoMuted: videoMuted,
  );
}

void main() {
  group('RemoteParticipantTrack 相等性', () {
    test('字段全同（含同一 track 实例）→ 相等', () {
      final video = _FakeVideoTrack();
      final a = _track('1001', name: '张三', video: video, hasAudio: true);
      final b = _track('1001', name: '张三', video: video, hasAudio: true);
      expect(a, equals(b));
    });

    test('identity/name/hasAudio/videoMuted/track 任一不同 → 不等', () {
      final video = _FakeVideoTrack();
      final audio = _FakeAudioTrack();
      final base = _track('1001', name: '张三', video: video, audio: audio);
      expect(base == _track('1002', name: '张三', video: video, audio: audio), isFalse);
      expect(base == _track('1001', name: '李四', video: video, audio: audio), isFalse);
      expect(base == _track('1001', name: '张三', video: video, audio: audio, hasAudio: true), isFalse);
      expect(base == _track('1001', name: '张三', video: video, audio: audio, videoMuted: true), isFalse);
      expect(base == _track('1001', name: '张三', video: _FakeVideoTrack(), audio: audio), isFalse);
      expect(base == _track('1001', name: '张三', video: video, audio: _FakeAudioTrack()), isFalse);
      expect(base == _track('1001', name: '张三'), isFalse);
    });
  });

  group('upsertRemoteParticipantTrack', () {
    test('空列表追加新参与者', () {
      final result = upsertRemoteParticipantTrack(
        [],
        _track('1001', name: '张三'),
      );
      expect(result.length, 1);
      expect(result.first.identity, '1001');
      expect(result.first.name, '张三');
    });

    test('同 identity 原位更新，其它参与者与顺序不受影响', () {
      final video2 = _FakeVideoTrack();
      final current = [
        _track('1001', name: '张三'),
        _track('1002', name: '李四'),
        _track('1003', name: '王五'),
      ];
      final result = upsertRemoteParticipantTrack(
        current,
        _track('1002', name: '李四', video: video2, hasAudio: true),
      );
      expect(result.length, 3);
      expect(result.map((e) => e.identity).toList(), ['1001', '1002', '1003']);
      expect(result[1].videoTrack, same(video2));
      expect(result[1].hasAudio, isTrue);
    });

    test('不同 identity 追加在尾部', () {
      final current = [_track('1001')];
      final result = upsertRemoteParticipantTrack(current, _track('1002'));
      expect(result.map((e) => e.identity).toList(), ['1001', '1002']);
    });

    test('纯函数：不改入参列表', () {
      final current = [_track('1001')];
      upsertRemoteParticipantTrack(current, _track('1002'));
      expect(current.length, 1);
    });
  });

  group('removeRemoteParticipantTrack', () {
    test('移除存在的 identity，其余保留', () {
      final current = [
        _track('1001'),
        _track('1002'),
      ];
      final result = removeRemoteParticipantTrack(current, '1001');
      expect(result.map((e) => e.identity).toList(), ['1002']);
    });

    test('移除不存在的 identity → 原样返回', () {
      final current = [_track('1001')];
      final result = removeRemoteParticipantTrack(current, '9999');
      expect(result.map((e) => e.identity).toList(), ['1001']);
    });
  });

  group('reconcileRemoteParticipantTracks（全量对账）', () {
    test('快照新增追加、更新以快照为准、不在快照的清退', () {
      final videoNew = _FakeVideoTrack();
      final current = [
        _track('1001', name: '张三'),
        _track('1002', name: '李四'), // 将被更新
        _track('1003'), // 已离场，应清退
      ];
      final snapshot = [
        _track('1002', name: '李四', video: videoNew, hasAudio: true),
        _track('1001', name: '张三'),
        _track('1004', name: '赵六'), // 新入房
      ];
      final result = reconcileRemoteParticipantTracks(current, snapshot);
      // 已存在的保持原相对顺序，新参与者按快照顺序追加
      expect(result.map((e) => e.identity).toList(), ['1001', '1002', '1004']);
      expect(result[1].videoTrack, same(videoNew));
      expect(result[1].hasAudio, isTrue);
      expect(result.where((e) => e.identity == '1003'), isEmpty);
    });

    test('快照为空 → 全部清退为空列表', () {
      final current = [_track('1001'), _track('1002')];
      expect(reconcileRemoteParticipantTracks(current, []), isEmpty);
    });

    test('纯函数：不改入参列表', () {
      final current = [_track('1001')];
      reconcileRemoteParticipantTracks(current, [_track('1002')]);
      expect(current.length, 1);
    });

    test('内容无变化 → 返回与入参相等（服务层据此跳过赋值）', () {
      final video = _FakeVideoTrack();
      final current = [_track('1001', video: video, hasAudio: true)];
      final snapshot = [_track('1001', video: video, hasAudio: true)];
      expect(reconcileRemoteParticipantTracks(current, snapshot), equals(current));
    });
  });
}
