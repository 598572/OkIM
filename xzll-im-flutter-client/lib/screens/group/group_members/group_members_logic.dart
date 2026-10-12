import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/screens/group/utils/group_permission_policy.dart';
import 'package:xzll_im_flutter_client/widgets/group/add_member_picker.dart';

class GroupMembersLogic extends GetxController {
  /// 群组ID
  late String groupId;

  /// 会话信息
  late Conversation conversation;

  /// 是否群主
  late bool isOwner;

  /// 是否管理员
  late bool isAdmin;

  /// 群成员列表
  final RxList<Map<String, dynamic>> memberList = <Map<String, dynamic>>[].obs;

  /// 加载状态
  final RxBool isLoading = false.obs;

  /// 当前用户ID
  String currentUserId = '';

  /// 搜索关键词
  final RxString searchKeyword = ''.obs;

  /// 筛选后的成员列表
  List<Map<String, dynamic>> get filteredMemberList {
    if (searchKeyword.isEmpty) return memberList;
    return memberList.where((member) {
      final nickname =
          (member['nickname']?.toString() ?? member['userId']?.toString() ?? '')
              .toLowerCase();
      return nickname.contains(searchKeyword.value.toLowerCase());
    }).toList();
  }

  @override
  void onInit() {
    super.onInit();
    // 获取路由参数
    final args = Get.arguments as Map<String, dynamic>;
    groupId = args['groupId'] as String;
    conversation = args['conversation'] as Conversation;
    isOwner = args['isOwner'] as bool;
    isAdmin = args['isAdmin'] as bool;

    // 获取当前用户ID
    try {
      final appData = Get.find<AppData>();
      currentUserId = appData.user.value.id;
    } catch (e, s) {
      info('⚠️ 无法获取当前用户ID: $e');
      currentUserId = '';
    }

    loadGroupMembers();
  }

  /// 加载群成员列表
  Future<void> loadGroupMembers() async {
    try {
      isLoading.value = true;
      info('📥 开始加载群成员: $groupId');

      final members = await UserApi.getGroupMembers(groupId: groupId);
      // 按角色排序：群主 > 管理员 > 普通成员
      members.sort((a, b) {
        final roleA = a['memberRole'] as int? ?? 3;
        final roleB = b['memberRole'] as int? ?? 3;
        return roleA.compareTo(roleB);
      });
      memberList.assignAll(members);

      info('✅ 群成员加载成功, 共${members.length}人');
    } catch (e, s) {
      error('❌ 加载群成员异常: $e', s);
      Get.snackbar('错误'.tr, '加载群成员失败'.tr);
    } finally {
      isLoading.value = false;
    }
  }

  /// 更新搜索关键词
  void updateSearchKeyword(String value) {
    searchKeyword.value = value;
  }

  /// 显示成员操作菜单
  void showMemberActionMenu(Map<String, dynamic> member) {
    final memberId = member['userId']?.toString() ?? '';
    final memberRole = member['memberRole'] as int? ?? 3;
    final nickname = member['nickname']?.toString() ?? memberId;
    // feat-group-permissions：单人禁言态，决定菜单文案（禁言/解除禁言）
    final muteFlag = member['muteFlag'] as int? ?? 0;

    // 不能操作自己
    if (memberId == currentUserId) return;

    // 不能操作群主
    if (memberRole == 1) return;

    final List<Widget> actions = [];

    // 群主可以设置/取消管理员
    if (isOwner) {
      if (memberRole == 2) {
        // 取消管理员
        actions.add(
          ListTile(
            leading: const Icon(Icons.person_remove, color: Colors.orange),
            title: Text('取消管理员'.tr),
            onTap: () {
              Get.back();
              _updateMemberRole(memberId, 'member', nickname);
            },
          ),
        );
      } else {
        // 设为管理员
        actions.add(
          ListTile(
            leading: const Icon(
              Icons.admin_panel_settings,
              color: Colors.purple,
            ),
            title: Text('设为管理员'.tr),
            onTap: () {
              Get.back();
              _updateMemberRole(memberId, 'admin', nickname);
            },
          ),
        );
      }
    }

    // 群主可以踢人，管理员可以踢普通成员
    if (isOwner || (isAdmin && memberRole == 3)) {
      actions.add(
        ListTile(
          leading: const Icon(Icons.remove_circle, color: Colors.red),
          title: Text('移除出群'.tr),
          onTap: () {
            Get.back();
            _removeMember(memberId, nickname);
          },
        ),
      );
    }

    // feat-group-permissions：单人禁言/解禁
    // 矩阵：群主(除自己/群主) ✓、管理员(仅普通成员) ✓、普通 ✗
    // 注：isSelf/memberRole==1 已在入口 early return 拦截，这里再传一次纯函数防御。
    if (GroupPermissionPolicy.canMuteMember(
      isOwner: isOwner,
      isAdmin: isAdmin,
      memberRole: memberRole,
      isSelf: memberId == currentUserId,
    )) {
      actions.add(
        ListTile(
          leading: Icon(
            muteFlag == 1 ? Icons.mic : Icons.mic_off,
            color: Colors.deepOrange,
          ),
          title: Text(GroupPermissionPolicy.muteActionLabel(muteFlag: muteFlag)),
          onTap: () {
            Get.back();
            _muteMember(memberId, nickname, muteFlag);
          },
        ),
      );
    }

    // feat-group-permissions：转让群主（仅群主可对非自己、非群主成员发起）
    if (GroupPermissionPolicy.canTransferOwner(
      isOwner: isOwner,
      memberRole: memberRole,
      isSelf: memberId == currentUserId,
    )) {
      actions.add(
        ListTile(
          leading: const Icon(Icons.swap_horiz, color: Colors.blue),
          title: Text('转让群主'.tr),
          onTap: () {
            Get.back();
            _transferOwner(memberId, nickname);
          },
        ),
      );
    }

    if (actions.isEmpty) return;

    showModalBottomSheet(
      context: Get.context!,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              child: Text(
                nickname,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const Divider(height: 1),
            ...actions,
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.cancel, color: Colors.grey),
              title: Text('取消'.tr),
              onTap: () => Get.back(),
            ),
          ],
        ),
      ),
    );
  }

  /// 更新成员角色
  Future<void> _updateMemberRole(
    String memberId,
    String role,
    String nickname,
  ) async {
    try {
      info('🚀 正在更新成员角色: $memberId -> $role');
      final success = await UserApi.updateMemberRole(
        groupId: groupId,
        userId: memberId,
        role: role,
      );

      if (success) {
        info('✅ 角色更新成功');
        Get.snackbar('成功'.tr, role == 'admin' ? '已设为管理员'.tr : '已取消管理员权限'.tr);
        await loadGroupMembers();
      } else {
        error('❌ 角色更新失败');
        Get.snackbar('错误'.tr, '操作失败'.tr);
      }
    } catch (e, s) {
      error('❌ 更新角色异常: $e', s);
      Get.snackbar('错误'.tr, '操作异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 移除成员
  Future<void> _removeMember(String memberId, String nickname) async {
    final confirm = await Get.dialog<bool>(
      AlertDialog(
        title: Text('移除成员'.tr),
        content: Text('确定要将 @x 移出群聊吗？'.trParams({'x': nickname})),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: Text('取消'.tr),
          ),
          TextButton(
            onPressed: () => Get.back(result: true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: Text('移除'.tr),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      info('🚀 正在移除成员: $memberId');
      final count = await UserApi.removeGroupMembers(
        groupId: groupId,
        memberIds: [memberId],
      );

      if (count > 0) {
        info('✅ 成员移除成功');
        Get.snackbar('成功'.tr, '已将 @x 移出群聊'.trParams({'x': nickname}));
        await loadGroupMembers();
      } else {
        error('❌ 成员移除失败');
        Get.snackbar('错误'.tr, '操作失败'.tr);
      }
    } catch (e, s) {
      error('❌ 移除成员异常: $e', s);
      Get.snackbar('错误'.tr, '操作异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 单人禁言/解禁（feat-group-permissions）
  ///
  /// [currentMuteFlag] 目标成员当前禁言态：1=已禁言(将解禁)，0=正常(将禁言)
  Future<void> _muteMember(
    String memberId,
    String nickname,
    int currentMuteFlag,
  ) async {
    // 翻转：已禁言→解禁(0)，正常→禁言(1)
    final nextMuteFlag = currentMuteFlag == 1 ? 0 : 1;
    final label = GroupPermissionPolicy.muteActionLabel(muteFlag: nextMuteFlag);
    try {
      info('🚀 正在$label: $memberId (current=$currentMuteFlag, next=$nextMuteFlag)');
      final success = await UserApi.muteMember(
        groupId: groupId,
        userId: memberId,
        muteFlag: nextMuteFlag,
      );

      if (success) {
        info('✅ $label成功');
        Get.snackbar('成功'.tr,
            nextMuteFlag == 1 ? '已解除禁言 @x'.trParams({'x': nickname}) : '已禁言 @x'.trParams({'x': nickname}));
        await loadGroupMembers();
      } else {
        error('❌ $label失败');
        Get.snackbar('错误'.tr, '操作失败'.tr);
      }
    } catch (e, s) {
      error('❌ $label异常: $e', s);
      Get.snackbar('错误'.tr, '操作异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 转让群主（feat-group-permissions，二次确认防误操作）
  ///
  /// 成功后当前用户不再是群主：本地 isOwner=false，并 Get.back() 返回群信息页，
  /// 由群信息页的 loadGroupMembers 回填 Rx 角色态（isOwner/isAdmin.value）。
  Future<void> _transferOwner(String memberId, String nickname) async {
    final confirm = await Get.dialog<bool>(
      AlertDialog(
        title: Text('转让群主'.tr),
        content: Text('确定要将群主转让给 @x 吗？转让后您将变为普通成员。'
            .trParams({'x': nickname})),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: Text('取消'.tr),
          ),
          TextButton(
            onPressed: () => Get.back(result: true),
            style: TextButton.styleFrom(foregroundColor: Colors.blue),
            child: Text('确定转让'.tr),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      info('🚀 正在转让群主给: $memberId');
      final success = await UserApi.transferOwner(
        groupId: groupId,
        targetUserId: memberId,
      );

      if (success) {
        info('✅ 群主转让成功');
        // 本地角色态即时回退（防御；返回群信息页时会由其 loadGroupMembers 回填 Rx 覆盖）
        isOwner = false;
        Get.snackbar('成功'.tr, '已将群主转让给 @x'.trParams({'x': nickname}));
        // 返回群信息页：其 goToMemberManager 的 .then 回调会 loadGroupMembers，
        // 回填 isOwner/isAdmin.value=false，菜单/按钮刷新。
        Get.back();
      } else {
        error('❌ 群主转让失败');
        Get.snackbar('错误'.tr, '操作失败'.tr);
      }
    } catch (e, s) {
      error('❌ 群主转让异常: $e', s);
      Get.snackbar('错误'.tr, '操作异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 跳转到添加成员页面（好友选择器弹窗）
  Future<void> goToAddMembers() async {
    final selectedIds = await showAddMemberPicker(
      isOwner: isOwner,
      isAdmin: isAdmin,
      memberList: memberList,
    );
    if (selectedIds.isEmpty) return;
    await _addMembers(selectedIds);
  }

  /// 执行添加成员
  Future<void> _addMembers(List<String> userIds) async {
    try {
      info('🚀 正在添加群成员: ${userIds.length}人');
      final result = await UserApi.addGroupMembers(
        groupId: groupId,
        memberIds: userIds,
      );

      if (result.count > 0) {
        info('✅ 添加群成员成功: ${result.count}人');
        Get.snackbar('成功'.tr, '已添加@x位成员'.trParams({'x': '${result.count}'}));
        await loadGroupMembers();
      } else {
        // CH7W-033：透传服务端文案（含上限/limit/已满 映射「群成员已达上限」）
        final msg = result.message.isEmpty ? '添加成员失败'.tr : result.message;
        error('❌ 添加群成员失败: $msg');
        Get.snackbar('错误', msg);
      }
    } catch (e, s) {
      error('❌ 添加群成员异常: $e', s);
      Get.snackbar('错误'.tr, '添加成员异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 获取角色标签
  String getRoleLabel(int? role) {
    switch (role) {
      case 1:
        return '群主'.tr;
      case 2:
        return '管理员'.tr;
      default:
        return '';
    }
  }

  /// 获取角色颜色
  Color getRoleColor(int? role) {
    switch (role) {
      case 1:
        return Colors.orange;
      case 2:
        return Colors.purple;
      default:
        return Colors.grey;
    }
  }
}
