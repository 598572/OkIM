import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_group.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_logic.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_request.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_service.dart';

/// 可控桩服务
class _FakePlazaService extends PlazaService {
  _FakePlazaService({
    this.groups,
    this.joinResult = true,
    this.joinError,
    this.mine,
  });

  List<PlazaGroup>? groups;
  bool joinResult;
  String? joinError;
  List<PlazaJoinRequest>? mine;

  @override
  Future<ApiResponse<List<PlazaGroup>>> listGroups() async {
    if (groups == null) {
      return ApiResponse.error('获取推荐群失败');
    }
    return ApiResponse.success(groups!);
  }

  @override
  Future<ApiResponse<void>> join(String groupId, {String? message}) async {
    if (joinResult) {
      return ApiResponse.success(null);
    }
    return ApiResponse.error(joinError ?? '加入失败，请稍后重试');
  }

  @override
  Future<ApiResponse<List<PlazaJoinRequest>>> myJoinRequests() async {
    return ApiResponse.success(mine ?? const []);
  }
}

/// 群广场模型/控制器测试（D4 微信级 + 审核制：申请/待审/已加入按钮态）
void main() {
  group('PlazaGroup 模型', () {
    test('fromJson 完整解析', () {
      final g = PlazaGroup.fromJson({
        'groupId': 'g1',
        'groupName': '深圳 · 周末徒步群',
        'memberCount': 128,
        'category': 'city',
        'onlineCount': 0,
        'joined': true,
      });
      expect(g.groupId, 'g1');
      expect(g.groupName, '深圳 · 周末徒步群');
      expect(g.memberCount, 128);
      expect(g.category, 'city');
      expect(g.onlineCount, 0);
      expect(g.joined, isTrue);
    });

    test('fromJson 缺省字段兜底（null 安全）', () {
      final g = PlazaGroup.fromJson(const {'groupName': '摄影交流圈'});
      expect(g.groupId, '');
      expect(g.memberCount, 0);
      expect(g.category, 'interest');
      expect(g.joined, isFalse);
    });
  });

  group('PlazaController', () {
    test('加载成功：列表替换 + 按分类分组', () async {
      final service = _FakePlazaService(groups: [
        const PlazaGroup(groupId: 'g1', groupName: '深圳 · 骑行搭子', memberCount: 64, category: 'city', onlineCount: 12, joined: true),
        const PlazaGroup(groupId: 'g2', groupName: '深夜音乐电台', memberCount: 142, category: 'interest'),
      ]);
      final controller = PlazaController(service: service);
      await controller.loadGroups();

      expect(controller.groups.length, 2);
      expect(controller.groups[0].joined, isTrue);
      expect(controller.section('city').length, 1);
      expect(controller.section('interest').length, 1);
    });

    test('加载失败：无种子兜底，置 loadFailed 驱动失败态', () async {
      final controller = PlazaController(service: _FakePlazaService());
      await controller.loadGroups();

      expect(controller.groups, isEmpty);
      expect(controller.loadFailed, isTrue);
    });

    test('提交申请成功：按钮态变「申请中」，不再直接置已加入', () async {
      final service = _FakePlazaService(groups: [
        const PlazaGroup(groupId: 'g1', groupName: '深圳 · 骑行搭子', memberCount: 64, category: 'city'),
      ]);
      final controller = PlazaController(service: service);
      await controller.loadGroups();

      final result = await controller.join('g1');

      expect(result, PlazaJoinResult.success);
      expect(controller.pendingIds.contains('g1'), isTrue);
      expect(controller.buttonStateOf(controller.groups[0]),
          PlazaJoinButtonState.pending);
      expect(controller.joinMessage, '申请已发送，等待群主确认');
    });

    test('已在群中：不调接口直接判重复', () async {
      final service = _FakePlazaService(groups: [
        const PlazaGroup(groupId: 'g1', groupName: '深圳 · 骑行搭子', memberCount: 64, category: 'city', joined: true),
      ]);
      final controller = PlazaController(service: service);
      await controller.loadGroups();

      final result = await controller.join('g1');

      expect(result, PlazaJoinResult.alreadyJoined);
      expect(controller.buttonStateOf(controller.groups[0]),
          PlazaJoinButtonState.joined);
    });

    test('服务端重复加入（msg 含「已加入」）：判已加入', () async {
      final service = _FakePlazaService(
        groups: [const PlazaGroup(groupId: 'g1', groupName: '摄影交流圈', memberCount: 89, category: 'interest')],
        joinResult: false,
        joinError: '你已加入该群',
      );
      final controller = PlazaController(service: service);
      await controller.loadGroups();

      final result = await controller.join('g1');

      expect(result, PlazaJoinResult.alreadyJoined);
      expect(controller.groups[0].joined, isTrue);
    });

    test('服务端重复待审（msg 含「待审核」）：判申请中', () async {
      final service = _FakePlazaService(
        groups: [const PlazaGroup(groupId: 'g1', groupName: '摄影交流圈', memberCount: 89, category: 'interest')],
        joinResult: false,
        joinError: '已有待审核的申请，请等待群主确认',
      );
      final controller = PlazaController(service: service);
      await controller.loadGroups();

      final result = await controller.join('g1');

      expect(result, PlazaJoinResult.pendingDuplicate);
      expect(controller.pendingIds.contains('g1'), isTrue);
    });

    test('申请失败：状态不变', () async {
      final service = _FakePlazaService(
        groups: [const PlazaGroup(groupId: 'g1', groupName: '摄影交流圈', memberCount: 89, category: 'interest')],
        joinResult: false,
        joinError: '群成员数量已达上限',
      );
      final controller = PlazaController(service: service);
      await controller.loadGroups();

      final result = await controller.join('g1');

      expect(result, PlazaJoinResult.failed);
      expect(controller.buttonStateOf(controller.groups[0]),
          PlazaJoinButtonState.idle);
    });

    test('mine 列表回填：待审 → 申请中；已同意 → 已加入；已拒绝 → 可重新申请', () async {
      final service = _FakePlazaService(
        groups: [
          const PlazaGroup(groupId: 'g1', groupName: '群一', memberCount: 10),
          const PlazaGroup(groupId: 'g2', groupName: '群二', memberCount: 10),
          const PlazaGroup(groupId: 'g3', groupName: '群三', memberCount: 10),
        ],
        mine: const [
          PlazaJoinRequest(requestId: 'r1', groupId: 'g1', status: 0),
          PlazaJoinRequest(requestId: 'r2', groupId: 'g2', status: 1),
          PlazaJoinRequest(requestId: 'r3', groupId: 'g3', status: 2),
        ],
      );
      final controller = PlazaController(service: service);
      await controller.loadGroups();

      expect(controller.buttonStateOf(controller.groups[0]),
          PlazaJoinButtonState.pending);
      expect(controller.buttonStateOf(controller.groups[1]),
          PlazaJoinButtonState.joined);
      // 已拒绝：回到可申请
      expect(controller.buttonStateOf(controller.groups[2]),
          PlazaJoinButtonState.idle);
    });
  });
}
