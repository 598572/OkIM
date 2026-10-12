import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_group.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_logic.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_service.dart';

/// 加群结果四态（供 UI 层选择 toast 文案）
enum PlazaJoinResult {
  /// 申请已提交，等待群主确认
  success,

  /// 已在群内（本地已加入/服务端判重复）
  alreadyJoined,

  /// 已有待审申请（重复提交）
  pendingDuplicate,

  failed,
}

/// 群广场控制器（D4 微信级 + 审核制）：
/// 推荐群加载 / 我发出的申请回填按钮态 / 提交加群申请（群主审批后入群）
class PlazaController extends GetxController {
  PlazaController({PlazaService? service}) : _service = service ?? PlazaService();

  final PlazaService _service;

  /// 推荐群列表：服务端返回即替换；加载中/失败由 isLoading/loadFailed 驱动页面四态
  final RxList<PlazaGroup> groups = <PlazaGroup>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool loadFailed = false.obs;

  /// 我有待审申请的 groupId 集合（渲染「申请中」按钮态）
  final RxSet<String> pendingIds = <String>{}.obs;

  /// 最近一次 join 的服务端文案（成功 msg / 友好错误文案），供 toast 直显
  String? joinMessage;

  @override
  void onInit() {
    super.onInit();
    loadGroups();
  }

  /// 加载推荐群列表 + 我发出的申请（回填「申请中/已加入」按钮态）
  Future<void> loadGroups() async {
    isLoading(true);
    loadFailed(false);
    try {
      final result = await _service.listGroups();
      if (result.success && result.data != null) {
        groups.value = List<PlazaGroup>.of(result.data!);
      } else if (groups.isEmpty) {
        loadFailed(true);
      }
    } catch (_) {
      if (groups.isEmpty) loadFailed(true);
    } finally {
      isLoading(false);
    }
    await _loadMineRequests();
  }

  /// GET /join/mine：待审 → 申请中；已同意 → 已加入；已拒绝 → 不映射（可重新申请）
  Future<void> _loadMineRequests() async {
    try {
      final result = await _service.myJoinRequests();
      if (!result.success || result.data == null) return;
      final mine = result.data!;
      pendingIds.assignAll(pendingGroupIds(mine));
      final approved = approvedGroupIds(mine);
      if (approved.isEmpty) return;
      final joinedNow = groups.map((g) => g.groupId).toSet().intersection(approved);
      if (joinedNow.isEmpty) return;
      groups.value = [
        for (final g in groups)
          if (joinedNow.contains(g.groupId) && !g.joined) g.copyWith(joined: true) else g
      ];
    } catch (_) {
      // 申请记录加载失败不阻塞群广场主列表
    }
  }

  /// 按分类取列表：city-同城群组 / interest-兴趣圈子
  List<PlazaGroup> section(String category) =>
      groups.where((g) => g.category == category).toList();

  /// 加群按钮三态（微信级审核制：加入 / 申请中 / 已加入）
  PlazaJoinButtonState buttonStateOf(PlazaGroup group) =>
      plazaJoinButtonState(
        joined: group.joined,
        hasPendingRequest: pendingIds.contains(group.groupId),
      );

  /// 提交加群申请：成功置「申请中」；已在群/重复待审按服务端文案归类
  Future<PlazaJoinResult> join(String groupId, {String? message}) async {
    final index = groups.indexWhere((g) => g.groupId == groupId);
    if (index < 0) {
      return PlazaJoinResult.failed;
    }
    if (groups[index].joined) {
      joinMessage = '你已加入该群'.tr;
      return PlazaJoinResult.alreadyJoined;
    }
    if (pendingIds.contains(groupId)) {
      joinMessage = '已提交申请，等待群主确认'.tr;
      return PlazaJoinResult.pendingDuplicate;
    }
    final result = await _service.join(groupId, message: message);
    if (result.success) {
      pendingIds.add(groupId);
      joinMessage = '申请已发送，等待群主确认'.tr;
      return PlazaJoinResult.success;
    }
    final msg = result.message ?? '加入失败，请稍后重试'.tr;
    joinMessage = msg;
    switch (classifyJoinError(msg)) {
      case PlazaJoinErrorKind.alreadyJoined:
        groups[index] = groups[index].copyWith(joined: true);
        return PlazaJoinResult.alreadyJoined;
      case PlazaJoinErrorKind.duplicatePending:
        pendingIds.add(groupId);
        return PlazaJoinResult.pendingDuplicate;
      case PlazaJoinErrorKind.failed:
        return PlazaJoinResult.failed;
    }
  }
}
