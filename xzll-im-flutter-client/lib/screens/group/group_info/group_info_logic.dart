import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_service.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart' show AssistantApiException;
import 'package:xzll_im_flutter_client/network/assistant_group_api.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/services/user_service.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/widgets/group/add_member_picker.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';

class GroupInfoLogic extends GetxController {
  /// CH7W-033：添加群成员接口可注入（widget test mock 服务端失败文案；
  /// 生产默认走 UserApi.addGroupMembers）
  final Future<({int count, String message})> Function({
    required String groupId,
    required List<String> memberIds,
  }) _addGroupMembersApi;

  GroupInfoLogic({
    Future<({int count, String message})> Function({
      required String groupId,
      required List<String> memberIds,
    })? addGroupMembersApi,
    // 第12章 D 批：群助手开关接口可注入（widget test 手写 Fake，不发真实请求）
    AssistantGroupApi? assistantGroupApi,
  })  : _addGroupMembersApi = addGroupMembersApi ?? UserApi.addGroupMembers,
        _assistantGroupApi = assistantGroupApi ?? AssistantGroupApi();

  /// 第12章 D 批：群助手开关接口（enable/disable/status）
  final AssistantGroupApi _assistantGroupApi;

  /// 群组ID
  late String groupId;

  /// 会话信息
  late Conversation conversation;

  /// 群信息
  final Rx<Map<String, dynamic>?> groupInfo = Rx<Map<String, dynamic>?>(null);

  /// 群成员列表
  final RxList<Map<String, dynamic>> memberList = <Map<String, dynamic>>[].obs;

  /// 加载状态
  final RxBool isLoading = false.obs;

  /// 当前用户是否是群主
  final RxBool isOwner = false.obs;

  /// 当前用户是否是管理员
  final RxBool isAdmin = false.obs;

  /// 当前用户ID
  String currentUserId = '';

  /// 是否免打扰（本地状态，用于Switch绑定）
  final RxBool isMuted = false.obs;

  /// 待审入群申请数（审批页处理后联动刷新；走 im-business pending-count）
  final RxInt joinPendingCount = 0.obs;

  Future<void> refreshJoinPendingCount() async {
    try {
      final resp = await PlazaService().pendingCount();
      joinPendingCount.value = resp.success ? (resp.data ?? 0) : 0;
    } catch (_) {
      // 静默：badge 刷新失败不影响页面
    }
  }

  /// 是否置顶（本地状态，用于Switch绑定）
  final RxBool isPinned = false.obs;

  /// feat-group-permissions：是否全员禁言（群主/管理员可切换，loadGroupInfo 回填）
  final RxBool isAllMuted = false.obs;

  /// 第12章 D 批：群助手开关（群主/管理员可切换，进入页面时 status 回显）
  final RxBool isAssistantEnabled = false.obs;

  /// 第12章 D 批：群助手状态是否已回显过（owner/admin 身份分两处异步落定，只拉一次）
  bool _assistantStatusLoaded = false;

  final IMSDKManager _imSdkManager = Get.find<IMSDKManager>();

  @override
  void onInit() {
    super.onInit();
    // 获取路由参数
    conversation = Get.arguments as Conversation;
    groupId = conversation.groupId!;
    isMuted.value = conversation.isMuted;
    isPinned.value = conversation.isPinned;

    // 获取当前用户ID
    try {
      final appData = Get.find<AppData>();
      currentUserId = appData.user.value.id;
    } catch (e, s) {
      info('⚠️ 无法获取当前用户ID: $e');
      currentUserId = '';
    }

    loadGroupInfo();
    loadGroupMembers();
  }

  /// 加载群信息
  Future<void> loadGroupInfo() async {
    try {
      isLoading.value = true;
      info('📥 开始加载群信息: $groupId');

      final groupInfoData = await UserApi.getGroupInfo(groupId: groupId);
      if (groupInfoData != null) {
        groupInfo.value = groupInfoData;
        // 检查当前用户角色
        final ownerId = groupInfoData['ownerId']?.toString();
        isOwner.value = ownerId == currentUserId;
        // feat-group-permissions：回填全员禁言开关（字段缺失时降级为 false）
        isAllMuted.value = groupInfoData['allMuted'] == 1;
        // 第12章 D 批：群主身份落定后回显群助手开关（管理员身份在 loadGroupMembers 落定）
        loadAssistantStatus();
        info(
          '✅ 群信息加载成功, 群主: $ownerId, 当前用户: $currentUserId, 是否群主: ${isOwner.value}, 全员禁言: ${isAllMuted.value}',
        );
      } else {
        error('❌ 群信息加载失败（可能已退出/被移除）');
        // 退出/被移除后不允许继续操作群资料（服务端已拒绝，这里兜底返回）
        Get.snackbar('提示'.tr, '您已不在该群中，无法查看群资料'.tr);
        Get.back();
      }
    } catch (e, s) {
      error('❌ 加载群信息异常: $e', s);
      Get.snackbar('提示'.tr, '群信息加载失败'.tr);
      Get.back();
    } finally {
      isLoading.value = false;
    }
  }

  /// 加载群成员列表
  Future<void> loadGroupMembers() async {
    try {
      info('📥 开始加载群成员: $groupId');

      final members = await UserApi.getGroupMembers(groupId: groupId);
      memberList.assignAll(members);

      // 检查当前用户角色
      final currentMember = members.firstWhere(
        (m) => m['userId']?.toString() == currentUserId,
        orElse: () => {},
      );
      if (currentMember.isNotEmpty) {
        final role = currentMember['memberRole'];
        isAdmin.value = role == 2; // 2=管理员
        isOwner.value = role == 1; // 1=群主
        // 第12章 D 批：管理员身份落定后也尝试回显群助手开关（幂等只拉一次）
        loadAssistantStatus();
      }

      info('✅ 群成员加载成功, 共${members.length}人');
    } catch (e, s) {
      error('❌ 加载群成员异常: $e', s);
    }
  }

  /// 刷新数据
  Future<void> refreshData() async {
    await loadGroupInfo();
    await loadGroupMembers();
  }

  /// 跳转到成员管理页面
  void goToMemberManager() {
    Get.toNamed(
      RouterName.groupMembers,
      arguments: {
        'groupId': groupId,
        'conversation': conversation,
        'isOwner': isOwner.value,
        'isAdmin': isAdmin.value,
      },
    )?.then((_) {
      // 返回后刷新成员列表
      loadGroupMembers();
    });
  }

  /// 群信息页顶部“+”直接弹出好友选择器（对齐微信：加人入口列操作人好友）
  Future<void> goToAddMembers() async {
    final selectedIds = await showAddMemberPicker(
      isOwner: isOwner.value,
      isAdmin: isAdmin.value,
      memberList: memberList,
    );
    if (selectedIds.isEmpty) return;
    await addMembers(selectedIds);
  }

  /// 添加群成员（选择器返回后执行；独立方法便于测试注入 API，CH7W-033）
  Future<void> addMembers(List<String> selectedIds) async {
    try {
      info('🚀 正在添加群成员: ${selectedIds.length}人');
      final result = await _addGroupMembersApi(
        groupId: groupId,
        memberIds: selectedIds,
      );
      if (result.count > 0) {
        Get.snackbar('成功'.tr, '已添加 @x 人'.trParams({'x': '${result.count}'}));
        loadGroupMembers();
      } else {
        // CH7W-033：透传服务端文案；含上限/limit/已满 映射「群成员已达上限」
        Get.snackbar('提示'.tr, groupMemberAddErrorText(result.message));
      }
    } catch (e, s) {
      error('❌ 添加群成员异常: $e', s);
      Get.snackbar('错误'.tr, '添加群成员异常'.tr);
    }
  }

  /// 清空本群聊天记录（CH7W-032：复用聊天页真清空的独立实现，不依赖
  /// ChatLogic 实例；返回服务端水位是否写入成功，由视图按结果给反馈）
  Future<bool> clearChatRecords() async {
    final chatId = conversation.chatId;
    if (chatId == null || chatId.isEmpty) return false;
    return clearChatRecordsStandalone(chatId);
  }

  /// 跳转到聊天页面
  void goToChat() {
    Get.toNamed(RouterName.chat, arguments: conversation);
  }

  /// 退出群组
  Future<void> quitGroup() async {
    if (isOwner.value) {
      Get.snackbar('提示'.tr, '群主不能退出群组，请先转让群主或解散群组'.tr);
      return;
    }

    final confirm = await Get.dialog<bool>(
      AlertDialog(
        title: Text('退出群组'.tr),
        content: Text('确定要退出该群组吗？'.tr),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: Text('取消'.tr),
          ),
          TextButton(
            onPressed: () => Get.back(result: true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: Text('退出'.tr),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      info('🚀 正在退出群组: $groupId');
      final success = await UserApi.quitGroup(groupId: groupId);

      if (success) {
        info('✅ 退出群组成功');
        Get.snackbar('成功'.tr, '已退出群组'.tr);
        // 返回并刷新会话列表
        Get.offAllNamed(RouterName.home);
      } else {
        error('❌ 退出群组失败');
        Get.snackbar('错误'.tr, '退出群组失败'.tr);
      }
    } catch (e, s) {
      error('❌ 退出群组异常: $e', s);
      Get.snackbar('错误'.tr, '退出群组异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 解散群组
  Future<void> dissolveGroup() async {
    if (!isOwner.value) {
      Get.snackbar('提示'.tr, '只有群主可以解散群组'.tr);
      return;
    }

    final confirm = await Get.dialog<bool>(
      AlertDialog(
        title: Text('解散群组'.tr),
        content: Text('确定要解散该群组吗？此操作不可恢复！'.tr),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: Text('取消'.tr),
          ),
          TextButton(
            onPressed: () => Get.back(result: true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: Text('解散'.tr),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      info('🚀 正在解散群组: $groupId');
      final success = await UserApi.dissolveGroup(groupId: groupId);

      if (success) {
        info('✅ 解散群组成功');
        Get.snackbar('成功'.tr, '群组已解散'.tr);
        // 返回首页
        Get.offAllNamed(RouterName.home);
      } else {
        error('❌ 解散群组失败');
        Get.snackbar('错误'.tr, '解散群组失败'.tr);
      }
    } catch (e, s) {
      error('❌ 解散群组异常: $e', s);
      Get.snackbar('错误'.tr, '解散群组异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 修改群名称
  /// [preset] 非空时跳过弹窗直接改名（s-groupinfo 照稿：OkSheet.showInput 已收输入）
  Future<void> editGroupName({String? preset}) async {
    if (!isOwner.value && !isAdmin.value) {
      Get.snackbar('提示'.tr, '只有群主或管理员可以修改群名称'.tr);
      return;
    }

    String? newName = preset?.trim();
    if (newName == null) {
      final TextEditingController controller = TextEditingController(
        text: groupInfo.value?['groupName'] ?? '',
      );

      newName = await Get.dialog<String>(
        AlertDialog(
          title: Text('修改群名称'.tr),
          content: TextField(
            controller: controller,
            decoration: InputDecoration(
              hintText: '请输入新的群名称'.tr,
              border: OutlineInputBorder(),
            ),
            autofocus: true,
          ),
          actions: [
            TextButton(onPressed: () => Get.back(), child: Text('取消'.tr)),
            TextButton(
              onPressed: () => Get.back(result: controller.text.trim()),
              child: Text('确定'.tr),
            ),
          ],
        ),
      );
    }

    if (newName == null || newName.isEmpty) return;
    final String finalName = newName;

    try {
      info('🚀 正在修改群名称: $finalName');
      final success = await UserApi.updateGroupInfo(
        groupId: groupId,
        groupName: finalName,
      );

      if (success) {
        info('✅ 修改群名称成功');
        await loadGroupInfo();
        // 会话列表展示的群名立即刷新（服务端 lastChatList 实时查库已返回新名，
        // 这里主动刷新避免用户返回列表页时看到旧缓存）
        try {
          Get.find<ConversationLogic>().refreshConversations();
        } catch (_) {
          // 会话列表页未注册时跳过，下次进列表/下拉会自然刷新
        }
        Get.snackbar('成功'.tr, '群名称已修改'.tr);
      } else {
        error('❌ 修改群名称失败');
        Get.snackbar('错误'.tr, '修改群名称失败'.tr);
      }
    } catch (e, s) {
      error('❌ 修改群名称异常: $e', s);
      Get.snackbar('错误'.tr, '修改群名称异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 修改群公告
  Future<void> editGroupNotice() async {
    if (!isOwner.value && !isAdmin.value) {
      Get.snackbar('提示'.tr, '只有群主或管理员可以修改群公告'.tr);
      return;
    }

    final TextEditingController controller = TextEditingController(
      text: groupInfo.value?['notice'] ?? '',
    );

    final newNotice = await Get.dialog<String>(
      AlertDialog(
        title: Text('修改群公告'.tr),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: '请输入群公告'.tr,
            border: OutlineInputBorder(),
          ),
          maxLines: 5,
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('取消')),
          TextButton(
            onPressed: () => Get.back(result: controller.text.trim()),
            child: Text('确定'.tr),
          ),
        ],
      ),
    );

    if (newNotice == null) return;

    try {
      info('🚀 正在修改群公告');
      final success = await UserApi.updateGroupInfo(
        groupId: groupId,
        notice: newNotice,
      );

      if (success) {
        info('✅ 修改群公告成功');
        await loadGroupInfo();
        Get.snackbar('成功'.tr, '群公告已修改'.tr);
      } else {
        error('❌ 修改群公告失败');
        Get.snackbar('错误'.tr, '修改群公告失败'.tr);
      }
    } catch (e, s) {
      error('❌ 修改群公告异常: $e', s);
      Get.snackbar('错误'.tr, '修改群公告异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 跳转群公告独立展示页（公告全文 + 时间 + 编辑入口）
  void goToNotice() {
    Get.toNamed(
      RouterName.groupNotice,
      arguments: {
        'groupId': groupId,
        'conversation': conversation,
        'notice': groupInfo.value?['notice'],
        'updateTime': groupInfo.value?['updateTime'],
        'isOwner': isOwner.value,
        'isAdmin': isAdmin.value,
      },
    );
  }

  /// 修改群描述（分片 4：groupDesc 接线，群主/管理员）
  Future<void> editGroupDesc() async {
    if (!isOwner.value && !isAdmin.value) {
      Get.snackbar('提示'.tr, '只有群主或管理员可以修改群描述'.tr);
      return;
    }

    final TextEditingController controller = TextEditingController(
      text: groupInfo.value?['groupDesc'] ?? '',
    );

    final newDesc = await Get.dialog<String>(
      AlertDialog(
        title: Text('修改群描述'.tr),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: '请输入群描述'.tr,
            border: OutlineInputBorder(),
          ),
          maxLines: 3,
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('取消')),
          TextButton(
            onPressed: () => Get.back(result: controller.text.trim()),
            child: Text('确定'.tr),
          ),
        ],
      ),
    );

    if (newDesc == null) return;

    try {
      info('🚀 正在修改群描述: $groupId');
      final success = await UserApi.updateGroupInfo(
        groupId: groupId,
        groupDesc: newDesc,
      );

      if (success) {
        info('✅ 修改群描述成功');
        await loadGroupInfo();
        Get.snackbar('成功'.tr, '群描述已修改'.tr);
      } else {
        error('❌ 修改群描述失败');
        Get.snackbar('错误'.tr, '修改群描述失败'.tr);
      }
    } catch (e, s) {
      error('❌ 修改群描述异常: $e', s);
      Get.snackbar('错误'.tr, '修改群描述异常: @x'.trParams({'x': '$e'}));
    }
  }

  /// 切换免打扰
  Future<void> toggleMute(bool value) async {
    try {
      await _imSdkManager.muteConversation(conversation.chatId!, value);
      isMuted.value = value;
      conversation = conversation.copyWith(isMuted: value);
      // 同步会话列表，弹窗判定/刷新不丢（群信息页开关与列表长按行为一致）
      try {
        Get.find<ConversationLogic>().applyLocalConversationSettings(
          conversation.chatId!,
          isMuted: value,
        );
      } catch (_) {}
      // 同步打开中的聊天页镜像（更多 sheet 开关态与本次切换一致，防返回后旧态误操作）
      try {
        final chat = Get.find<ChatLogic>();
        if (chat.conversation.chatId == conversation.chatId) {
          chat.isChatMuted.value = value;
        }
      } catch (_) {}
      info('✅ 免打扰设置: $value');
    } catch (e, s) {
      error('❌ 设置免打扰失败: $e', s);
      Get.snackbar('错误'.tr, '设置免打扰失败'.tr);
    }
  }

  /// 切换置顶
  Future<void> togglePin(bool value) async {
    try {
      await _imSdkManager.pinConversation(conversation.chatId!, value);
      isPinned.value = value;
      conversation = conversation.copyWith(isPinned: value);
      // 同步会话列表并重排置顶（群信息页开关与列表长按行为一致）
      try {
        Get.find<ConversationLogic>().applyLocalConversationSettings(
          conversation.chatId!,
          isPinned: value,
        );
      } catch (_) {}
      // 同步打开中的聊天页镜像（更多 sheet 开关态与本次切换一致）
      try {
        final chat = Get.find<ChatLogic>();
        if (chat.conversation.chatId == conversation.chatId) {
          chat.isChatPinned.value = value;
        }
      } catch (_) {}
      info('✅ 置顶设置: $value');
    } catch (e, s) {
      error('❌ 设置置顶失败: $e', s);
      Get.snackbar('错误'.tr, '设置置顶失败'.tr);
    }
  }

  /// feat-group-permissions：切换全员禁言（群主/管理员可调，调 REST API）
  ///
  /// [value] true=开启全员禁言, false=关闭
  Future<void> toggleAllMute(bool value) async {
    // 角色守卫（view 已隐藏开关，这里防御性二次校验）
    if (!isOwner.value && !isAdmin.value) {
      Get.snackbar('提示'.tr, '只有群主或管理员可以设置全员禁言'.tr);
      return;
    }
    try {
      info('🚀 正在设置全员禁言: $value');
      final success = await UserApi.muteAll(
        groupId: groupId,
        allMuted: value ? 1 : 0,
      );
      if (success) {
        isAllMuted.value = value;
        info('✅ 全员禁言设置成功: $value');
        Get.snackbar(
          '成功'.tr,
          value ? '已开启全员禁言'.tr : '已关闭全员禁言'.tr,
          duration: const Duration(seconds: 1),
        );
      } else {
        error('❌ 全员禁言设置失败');
        Get.snackbar('错误'.tr, '操作失败'.tr);
      }
    } catch (e, s) {
      error('❌ 设置全员禁言失败: $e', s);
      Get.snackbar('错误'.tr, '设置全员禁言失败'.tr);
    }
  }

  /// 第12章 D 批：群助手开关状态回显（仅群主/管理员可见时拉取一次）
  ///
  /// 失败静默：status 拉取失败不影响页面其余渲染，开关保持默认关
  Future<void> loadAssistantStatus() async {
    if (_assistantStatusLoaded || (!isOwner.value && !isAdmin.value)) return;
    _assistantStatusLoaded = true;
    try {
      isAssistantEnabled.value = await _assistantGroupApi.status(groupId);
      info('✅ 群助手状态回显: $groupId -> ${isAssistantEnabled.value}');
    } catch (e) {
      // 静默：回显失败不影响页面
      error('❌ 群助手状态回显失败: $e');
    }
  }

  /// 第12章 D 批：切换群助手开关（群主/管理员；开→enable，关→disable）
  ///
  /// 失败用 OkToast 透传服务端 msg，开关状态不翻转（与线上一致）
  Future<void> toggleAssistant(bool value) async {
    // 角色守卫（view 已隐藏开关，这里防御性二次校验）
    if (!isOwner.value && !isAdmin.value) return;
    try {
      info('🚀 正在设置群助手: $groupId -> $value');
      if (value) {
        await _assistantGroupApi.enable(groupId);
      } else {
        await _assistantGroupApi.disable(groupId);
      }
      isAssistantEnabled.value = value;
      info('✅ 群助手设置成功: $value');
    } on AssistantApiException catch (e) {
      error('❌ 群助手设置失败: ${e.message}');
      OkToast.showToast(e.message, err: true);
    } catch (e, s) {
      error('❌ 设置群助手异常: $e', s);
      OkToast.showToast('设置失败，请稍后重试'.tr, err: true);
    }
  }

  /// 更换群头像
  Future<void> changeGroupAvatar() async {
    // feat-group-permissions：角色守卫（view 层已隐藏入口，方法内防御性二次校验，
    // 与 editGroupName/editGroupNotice 一致）
    if (!isOwner.value && !isAdmin.value) {
      Get.snackbar('提示'.tr, '只有群主或管理员可以更换群头像'.tr);
      return;
    }
    try {
      final picker = ImagePicker();
      final XFile? image = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 80,
      );
      if (image == null) return;

      info('🚀 正在上传群头像...');
      // 必须用通用图片上传：uploadAvatar 会同时更新当前用户头像，
      // 导致群头像与群主头像变成同一张图（复测实锤）。
      final avatarUrl = await UserApi.uploadChatImage(image.path);
      if (avatarUrl == null || avatarUrl.isEmpty) {
        error('❌ 上传群头像失败');
        Get.snackbar('错误'.tr, '头像上传失败'.tr);
        return;
      }

      final success = await UserApi.updateGroupInfo(
        groupId: groupId,
        groupAvatar: avatarUrl,
      );

      if (success) {
        info('✅ 群头像更换成功');
        await loadGroupInfo();
        Get.snackbar('成功'.tr, '群头像已更换'.tr);
      } else {
        error('❌ 群头像更换失败');
        Get.snackbar('错误'.tr, '更换群头像失败'.tr);
      }
    } catch (e, s) {
      error('❌ 更换群头像异常: $e', s);
      Get.snackbar('错误'.tr, '更换群头像异常'.tr);
    }
  }
}

/// 群成员添加失败文案（CH7W-033）：优先透传服务端 message；
/// 含「上限/limit/已满」时映射为明确的「群成员已达上限」；无文案兜底。
String groupMemberAddErrorText(String? serverMessage) {
  final msg = serverMessage ?? '';
  if (msg.contains('上限') || msg.contains('limit') || msg.contains('已满')) {
    return '群成员已达上限'.tr;
  }
  return msg.isEmpty ? '添加群成员失败'.tr : msg;
}
