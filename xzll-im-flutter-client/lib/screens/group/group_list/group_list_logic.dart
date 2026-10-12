import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_service.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import '../utils/group_list_policy.dart';

/// 群列表页逻辑（分片 4：搜索过滤 / 置顶标记 / 失败态+重试 +
/// 群广场审核制：待审申请入口）。
class GroupListLogic extends GetxController {
  GroupListLogic({PlazaService? plazaService})
      : _plazaService = plazaService ?? PlazaService();

  final PlazaService _plazaService;

  final RxList<Map<String, dynamic>> groups = <Map<String, dynamic>>[].obs;
  final RxBool isLoading = true.obs;

  /// 加载失败态（失败展示重试入口）
  final RxBool loadFailed = false.obs;

  /// 搜索关键词（群名过滤）
  final RxString searchKeyword = ''.obs;

  /// 我是群主的群待审申请总数（顶部「N 条入群申请」入口）
  final RxInt joinPendingCount = 0.obs;

  final TextEditingController searchController = TextEditingController();

  /// 展示列表：搜索过滤 + 置顶排前
  List<Map<String, dynamic>> get filteredGroups {
    final filtered = GroupListPolicy.filterGroupsByKeyword(
      groups,
      searchKeyword.value,
    );
    return GroupListPolicy.sortPinnedFirst(filtered);
  }

  @override
  void onInit() {
    super.onInit();
    loadGroups();
    refreshJoinPendingCount();
  }

  @override
  void onClose() {
    searchController.dispose();
    super.onClose();
  }

  Future<void> loadGroups() async {
    isLoading.value = true;
    loadFailed.value = false;
    try {
      final result = await UserApi.getGroupList();
      groups.value = GroupListPolicy.mergePinnedFlag(
        result,
        _pinnedGroupChatIds(),
      );
    } catch (e, s) {
      error('加载群列表失败: $e', s);
      groups.value = [];
      loadFailed.value = true;
    } finally {
      isLoading.value = false;
    }
  }

  /// 群广场审核制：刷新我是群主的群待审申请总数（静默失败，不阻塞列表）
  Future<void> refreshJoinPendingCount() async {
    try {
      final result = await _plazaService.pendingCount();
      if (result.success && result.data != null) {
        joinPendingCount.value = result.data!;
      }
    } catch (_) {}
  }

  /// 顶部「N 条入群申请」入口：
  /// 我名下只有 1 个群 → 直达该群审批页；多个群 → 弹选择面板；
  /// 不是任何群的群主 → 不动作（badge 理论上为 0，防御兜底）。
  Future<void> openJoinRequests(BuildContext context) async {
    final owned = GroupListPolicy.managedGroupsOf(groups, _currentUserId());
    if (owned.isEmpty) return;
    String groupId;
    if (owned.length == 1) {
      groupId = owned.first['groupId']?.toString() ?? '';
    } else {
      final index = await OkSheet.show(
        context,
        title: '选择要查看申请的群聊'.tr,
        actions: owned
            .map((g) => OkSheetAction(
                label: g['groupName']?.toString() ?? '未命名群聊'.tr,
                icon: Icons.group_outlined))
            .toList(),
      );
      if (index == null) return;
      groupId = owned[index]['groupId']?.toString() ?? '';
    }
    if (groupId.isEmpty) return;
    await Get.toNamed(RouterName.groupJoinRequests, arguments: groupId);
    refreshJoinPendingCount();
  }

  String _currentUserId() {
    try {
      return Get.find<AppData>().user.value.id;
    } catch (_) {
      return '';
    }
  }

  /// 从会话列表取已置顶的群会话 chatId（会话列表未注册时降级为空集合）
  Set<String> _pinnedGroupChatIds() {
    try {
      return Get.find<ConversationLogic>().conversationList
          .where((c) => c.isPinned && c.chatType == 2 && c.chatId != null)
          .map((c) => c.chatId!)
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }
}
