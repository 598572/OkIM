import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_request.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_service.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_logic.dart';

/// 群主侧加入申请控制器（审核制）：
/// 待审列表加载 / 同意/拒绝审批 / 审批后联动群信息页 badge。
class GroupJoinRequestsLogic extends GetxController {
  GroupJoinRequestsLogic({
    required this.groupId,
    PlazaService? service,
  }) : _service = service ?? PlazaService();

  final String groupId;
  final PlazaService _service;

  final RxList<PlazaJoinRequest> requests = <PlazaJoinRequest>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool loadFailed = false.obs;

  /// 审批操作互斥（防连点重复提交）
  final RxString handlingId = ''.obs;

  @override
  void onInit() {
    super.onInit();
    loadRequests();
  }

  Future<void> loadRequests() async {
    isLoading(true);
    loadFailed(false);
    try {
      final result = await _service.joinRequests(groupId);
      if (result.success && result.data != null) {
        requests.value = List<PlazaJoinRequest>.of(result.data!);
      } else {
        loadFailed(true);
      }
    } catch (_) {
      loadFailed(true);
    } finally {
      isLoading(false);
    }
  }

  /// 审批：approve=true 同意 / false 拒绝。
  /// 返回值 = 是否成功（成功后 toast「已同意入群」/「已拒绝申请」并刷新列表与 badge）。
  Future<bool> handle(PlazaJoinRequest request, {required bool approve}) async {
    if (handlingId.value.isNotEmpty) return false;
    handlingId.value = request.requestId;
    try {
      final result =
          await _service.handleJoin(request.requestId, approve: approve);
      if (!result.success) {
        Get.snackbar('提示'.tr, result.message ?? '操作失败，请稍后重试'.tr);
        return false;
      }
      await loadRequests();
      _refreshGroupInfoBadge();
      return true;
    } catch (_) {
      return false;
    } finally {
      handlingId.value = '';
    }
  }

  /// 同步聊天页横条/群信息页的待审 badge（若在栈内）。
  /// review P1-2：GetX 按具体类型注册，接口类型 isRegistered 恒 false（原死代码）——
  /// 改为定向按具体类型刷新。
  void _refreshGroupInfoBadge() {
    if (Get.isRegistered<ChatLogic>()) {
      Get.find<ChatLogic>().refreshJoinPendingCount();
    }
    if (Get.isRegistered<GroupInfoLogic>()) {
      Get.find<GroupInfoLogic>().refreshJoinPendingCount();
    }
  }
}

/// 群信息页实现的 badge 刷新接口（解耦 GroupJoinRequestsLogic ↔ GroupInfoLogic）
abstract class GroupInfoBadgeRefresher {
  Future<void> refreshJoinPendingCount();
}
