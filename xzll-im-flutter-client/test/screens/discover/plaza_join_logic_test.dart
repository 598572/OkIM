import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_logic.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_request.dart';

/// 群广场审核制纯逻辑：按钮三态 / mine 列表映射 / join 错误文案归类。
void main() {
  group('plazaJoinButtonState 三态判定', () {
    test('已加入优先级最高', () {
      expect(
        plazaJoinButtonState(joined: true, hasPendingRequest: true),
        PlazaJoinButtonState.joined,
      );
      expect(
        plazaJoinButtonState(joined: true, hasPendingRequest: false),
        PlazaJoinButtonState.joined,
      );
    });

    test('有待审申请 → 申请中', () {
      expect(
        plazaJoinButtonState(joined: false, hasPendingRequest: true),
        PlazaJoinButtonState.pending,
      );
    });

    test('两者皆无 → 可申请', () {
      expect(
        plazaJoinButtonState(joined: false, hasPendingRequest: false),
        PlazaJoinButtonState.idle,
      );
    });
  });

  group('mine 列表 → 按钮态映射', () {
    const mine = [
      PlazaJoinRequest(requestId: 'r1', groupId: 'g1', status: 0),
      PlazaJoinRequest(requestId: 'r2', groupId: 'g2', status: 1),
      PlazaJoinRequest(requestId: 'r3', groupId: 'g3', status: 2),
      PlazaJoinRequest(requestId: 'r4', groupId: '', status: 0),
    ];

    test('待审集合只含 status=0 的群', () {
      expect(pendingGroupIds(mine), {'g1'});
    });

    test('已同意集合只含 status=1 的群', () {
      expect(approvedGroupIds(mine), {'g2'});
    });

    test('已拒绝与空 groupId 不映射', () {
      final pending = pendingGroupIds(mine);
      final approved = approvedGroupIds(mine);
      expect(pending.contains('g3'), isFalse);
      expect(approved.contains('g3'), isFalse);
      expect(pending.contains(''), isFalse);
    });

    test('同群多条申请：后到覆盖先到（最新状态生效）', () {
      const updated = [
        PlazaJoinRequest(requestId: 'r1', groupId: 'g1', status: 0),
        PlazaJoinRequest(requestId: 'r1b', groupId: 'g1', status: 2),
      ];
      expect(pendingGroupIds(updated), isEmpty);
      expect(approvedGroupIds(updated), isEmpty);
    });
  });

  group('classifyJoinError 错误文案归类', () {
    test('已加入类', () {
      expect(classifyJoinError('你已加入该群'), PlazaJoinErrorKind.alreadyJoined);
      expect(classifyJoinError('你已是群成员'), PlazaJoinErrorKind.alreadyJoined);
    });

    test('重复待审类', () {
      expect(classifyJoinError('已有待审核的申请'), PlazaJoinErrorKind.duplicatePending);
      expect(classifyJoinError('申请等待群主确认中'), PlazaJoinErrorKind.duplicatePending);
      expect(classifyJoinError('审核中，请勿重复提交'), PlazaJoinErrorKind.duplicatePending);
    });

    test('其余归普通失败', () {
      expect(classifyJoinError('群成员数量已达上限'), PlazaJoinErrorKind.failed);
      expect(classifyJoinError(''), PlazaJoinErrorKind.failed);
    });
  });
}
