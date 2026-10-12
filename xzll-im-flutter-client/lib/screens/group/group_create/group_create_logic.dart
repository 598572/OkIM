import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';

import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/models/request_model.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

/// 自动群名（照稿 renderNewGroup：前两个名字 + 「…」+「的群聊」）
String autoGroupName(List<String> names) {
  final ns = names.where((n) => n.isNotEmpty).toList();
  if (ns.isEmpty) return '群聊';
  final head = ns.take(2).join('、');
  return '$head${ns.length > 2 ? '…' : ''}的群聊';
}

class GroupCreateLogic extends GetxController {
  /// 好友列表
  final RxList<UserInfo> friendList = <UserInfo>[].obs;

  /// 选中的好友ID
  final RxSet<String> selectedFriendIds = <String>{}.obs;

  /// 加载状态
  final RxBool isLoading = false.obs;

  /// 创建中状态
  final RxBool isCreating = false.obs;

  /// 群名称输入控制器
  final TextEditingController groupNameController = TextEditingController();

  /// 搜索关键词
  final RxString searchKeyword = ''.obs;

  /// 筛选后的好友列表
  List<UserInfo> get filteredFriendList {
    if (searchKeyword.isEmpty) return friendList;
    return friendList.where((friend) {
      final name = (friend.userFullName ?? friend.userName).toLowerCase();
      return name.contains(searchKeyword.value.toLowerCase());
    }).toList();
  }

  /// 是否全选
  bool get isAllSelected {
    return selectedFriendIds.length == friendList.length &&
        friendList.isNotEmpty;
  }

  @override
  void onInit() {
    super.onInit();
    loadFriends();
  }

  @override
  void onClose() {
    groupNameController.dispose();
    super.onClose();
  }

  /// 加载好友列表（使用通讯录相同的 FriendService）
  Future<void> loadFriends() async {
    try {
      isLoading.value = true;
      info('📥 开始加载好友列表...');

      final friendService = FriendService();
      final appData = Get.find<AppData>();
      final request = FriendListRequest(
        userId: appData.user.value.id,
        currentPage: 1,
        pageSize: 100,
      );

      final response = await friendService.getFriendList(request);

      if (response.success && response.data != null) {
        // 补充用户信息（头像和昵称）
        final enrichedFriends = await UserInfoService.enrichFriendsWithUserInfo(
          response.data!,
        );

        // 转换为 UserInfo 列表
        final userInfoList = enrichedFriends
            .map(
              (friend) => UserInfo(
                userId: friend.friendId,
                userName: friend.friendName ?? friend.friendId,
                userFullName: friend.friendFullName,
                headImage: friend.friendAvatar,
                sex: friend.friendSex,
              ),
            )
            .toList();

        friendList.assignAll(userInfoList);
        info('✅ 成功加载 ${friendList.length} 个好友');
      } else {
        error('❌ 加载好友列表失败: ${response.message}');
        Get.snackbar('错误'.tr,
            '加载好友列表失败: @x'.trParams({'x': '${response.message}'}));
      }
    } catch (e, s) {
      error('❌ 加载好友列表失败: $e', s);
      Get.snackbar('错误'.tr, '加载好友列表失败'.tr);
    } finally {
      isLoading.value = false;
    }
  }

  /// 切换好友选择状态
  void toggleFriendSelection(String friendId) {
    if (selectedFriendIds.contains(friendId)) {
      selectedFriendIds.remove(friendId);
    } else {
      selectedFriendIds.add(friendId);
    }
  }

  /// 全选/取消全选
  void toggleSelectAll() {
    if (isAllSelected) {
      selectedFriendIds.clear();
    } else {
      selectedFriendIds.addAll(friendList.map((f) => f.userId));
    }
  }

  /// 更新搜索关键词
  void updateSearchKeyword(String value) {
    searchKeyword.value = value;
  }

  /// 创建群组
  Future<void> createGroup() async {
    // 照稿 s-newgroup：至少 2 位好友才能发起
    if (selectedFriendIds.length < 2) {
      Get.snackbar('提示'.tr, '请至少选择 2 位好友'.tr);
      return;
    }

    // 群名：优先手工输入，缺省按选中好友自动生成（照稿：A、B…的群聊）
    var groupName = groupNameController.text.trim();
    if (groupName.isEmpty) {
      groupName = autoGroupName(
        friendList
            .where((f) => selectedFriendIds.contains(f.userId))
            .map((f) => f.userFullName ?? f.userName)
            .toList(),
      );
      groupNameController.text = groupName;
    }

    try {
      isCreating.value = true;
      info('🚀 开始创建群组: $groupName, 成员数: ${selectedFriendIds.length}');

      final result = await UserApi.createGroup(
        groupName: groupName,
        memberIds: selectedFriendIds.toList(),
      );
      info('📦 创建群组返回结果: $result');

      if (result != null && result['groupId'] != null) {
        final groupId = result['groupId'] as String;
        info('✅ 群组创建成功: $groupId');

        // 生成群聊chatId
        final chatId = ChatIdUtils.generateGroupChatId(groupId);

        // 创建会话对象
        final appData = Get.find<AppData>();
        final conversation = Conversation(
          name: groupName,
          headImage: result['groupAvatar'] ?? '',
          lastMessage: '群聊已创建'.tr,
          timestamp: DateTime.now().toIso8601String(),
          userId: appData.user.value.id,
          unreadCount: 0,
          chatId: chatId,
          chatType: 2, // 群聊
          groupId: groupId,
          groupName: groupName,
          groupAvatar: result['groupAvatar'],
          memberCount: (selectedFriendIds.length + 1), // +1 包含创建者自己
        );

        // 触发会话更新事件（仅更新创建者本地会话列表）
        // 注意：其他群成员的会话更新依赖服务端推送建群系统消息
        AppEvent.onConversationUpdated.add(conversation);

        Get.snackbar('成功'.tr, '群组创建成功'.tr);

        // 跳转到群聊页面
        Get.offAndToNamed(RouterName.chat, arguments: conversation);
      } else {
        error('❌ 群组创建失败, result=$result');
        Get.snackbar('错误'.tr, '群组创建失败，请查看日志'.tr);
      }
    } catch (e, s) {
      error('❌ 创建群组异常: $e', s);
      Get.snackbar('错误'.tr, '创建群组异常: @x'.trParams({'x': '$e'}));
    } finally {
      isCreating.value = false;
    }
  }
}
