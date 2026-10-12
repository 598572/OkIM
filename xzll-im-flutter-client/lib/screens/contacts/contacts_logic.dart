import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request_push_message.dart';
import 'package:xzll_im_flutter_client/models/request/friend_list_request.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/utils/contact_grouping.dart';

class ContactsLogic extends GetxController with WidgetsBindingObserver {
  final FriendService _friendService;

  ContactsLogic({FriendService? service})
      : _friendService = service ?? FriendService();

  final AppData _appData = Get.find<AppData>();

  /// 暴露appData供视图使用
  AppData get appData => _appData;

  // 响应式变量
  final RxList<Friend> friendList = <Friend>[].obs;
  final RxBool isLoading = false.obs;
  final RxString errorMessage = ''.obs;
  final RxInt unreadFriendRequestCount = 0.obs;

  /// 搜索关键词（照稿 ctSearch 实时过滤）
  final RxString searchQuery = ''.obs;

  /// 搜索框控制器（视图持有以保持光标，逻辑负责回收）
  final TextEditingController searchController = TextEditingController();

  void onSearchChanged(String value) {
    searchQuery.value = value;
  }

  /// 好友申请推送事件订阅
  StreamSubscription? _friendRequestSubscription;

  /// 好友列表刷新事件订阅
  StreamSubscription? _friendListRefreshSubscription;

  /// 好友在线状态推送订阅（CH7W-057 实时推送）
  StreamSubscription? _presenceSubscription;

  @override
  void onInit() {
    super.onInit();
    // CH7W-057：注册生命周期监听——回前台刷新在线状态快照
    WidgetsBinding.instance.addObserver(this);
    loadFriendList();
    loadUnreadFriendRequestCount();
    _setupFriendRequestListener();
    _setupFriendListRefreshListener();
    setupPresenceListener();
  }

  /// CH7W-057：App 回前台重新拉好友列表。
  /// 在线状态是服务端快照（Redis userLogin:server:），仅进页面拉一次会让
  /// 好友上下线后状态永远停留在旧时刻（「有时候显示有时候不显示」主因）；
  /// 回前台刷新让快照贴近实时（实时推送为协议级改动，另行 OpenSpec 提案）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      info('🔄 App 回前台，刷新好友列表（在线状态快照）');
      loadFriendList();
    }
  }

  /// 加载好友列表
  Future<void> loadFriendList() async {
    if (isLoading.value) return;

    try {
      isLoading.value = true;
      errorMessage.value = '';

      final request = FriendListRequest(
        userId: _appData.user.value.id,
        currentPage: 1,
        pageSize: 100,
      );

      final response = await _friendService.getFriendList(request);

      if (response.success && response.data != null) {
        // ✅ 补充好友的用户信息（头像和昵称）
        final enrichedFriends = await UserInfoService.enrichFriendsWithUserInfo(
          response.data!,
        );
        friendList.value = enrichedFriends;
        info('加载好友列表成功: ${friendList.length}个好友（已补充用户信息）');
      } else {
        errorMessage.value = response.message ?? '加载好友列表失败'.tr;
        error('加载好友列表失败: ${response.message}');
      }
    } catch (e, s) {
      errorMessage.value = '网络异常，请检查网络连接'.tr;
      error('加载好友列表异常: $e', s);
    } finally {
      isLoading.value = false;
    }
  }

  /// 刷新好友列表
  Future<void> refreshFriendList() async {
    await loadFriendList();
  }

  /// 删除好友的本地撤销（review P1：原「撤销」只刷新列表，好友已在服务端
  /// 删除 = 假撤销）。本地插回列表，直到下次刷新与服务端同步；
  /// 后端暂无 undo 接口，第 8 章回归项。
  void restoreFriend(Friend friend) {
    if (friendList.any((f) => f.friendId == friend.friendId)) return;
    friendList.insert(0, friend);
  }

  /// 搜索好友（纯逻辑见 utils/contact_grouping.dart，可单测）
  List<Friend> searchFriends(String keyword) =>
      filterFriends(friendList, keyword);

  /// 搜索过滤 + 按首字母分组（照稿 renderContacts：先 filter 再按字母分组）
  Map<String, List<Friend>> get groupedFriends =>
      groupFriendsByLetter(filterFriends(friendList, searchQuery.value));

  /// 加载未读好友申请数量
  Future<void> loadUnreadFriendRequestCount() async {
    try {
      final response = await _friendService.getReceivedRequests(
        _appData.user.value.id,
      );

      if (response.success && response.data != null) {
        // 统计状态为0（待处理）的申请数量
        final pendingRequests = response.data!
            .where((request) => request.status == 0)
            .toList();
        unreadFriendRequestCount.value = pendingRequests.length;
        info('未读好友申请数量: ${unreadFriendRequestCount.value}');
      } else {
        error('加载未读好友申请数量失败: ${response.message}');
      }
    } catch (e, s) {
      error('加载未读好友申请数量异常: $e', s);
    }
  }

  /// 设置好友申请推送监听
  void _setupFriendRequestListener() {
    _friendRequestSubscription = AppEvent.onFriendRequestPush.stream.listen((
      FriendRequestPushMessage pushMessage,
    ) {
      info("🔔 通讯录收到好友申请推送: ${pushMessage.pushContent}");

      // 如果是新的好友申请，增加未读数量
      if (pushMessage.isNewRequest) {
        unreadFriendRequestCount.value++;
        info("🔄 未读好友申请数量更新为: ${unreadFriendRequestCount.value}");
      }
    });
  }

  /// 设置好友列表刷新监听
  void _setupFriendListRefreshListener() {
    _friendListRefreshSubscription = AppEvent.onFriendListRefresh.stream.listen(
      (bool shouldRefresh) {
        if (shouldRefresh) {
          info("🔄 收到好友列表刷新事件，重新加载好友列表");
          loadFriendList();
        }
      },
    );
  }

  /// 设置好友在线状态推送监听（CH7W-057 实时推送）：
  /// 收到 PRESENCE_PUSH 就地更新 friendList 对应项（RxList 响应式，view 零改动）。
  /// 公开供测试替身单独订阅。
  void setupPresenceListener() {
    _presenceSubscription = AppEvent.onFriendPresenceChanged.stream.listen((
      Map<String, dynamic> event,
    ) {
      final friendId = event['fromUserId']?.toString() ?? '';
      final online = event['online'] == true;
      if (friendId.isEmpty) return;
      final index = friendList.indexWhere((f) => f.friendId == friendId);
      if (index < 0) return;
      final f = friendList[index];
      if (f.online == online) return; // 状态未变不触发重建
      friendList[index] = Friend(
        friendId: f.friendId,
        friendName: f.friendName,
        friendFullName: f.friendFullName,
        remark: f.remark,
        friendAvatar: f.friendAvatar,
        friendSex: f.friendSex,
        blackFlag: f.blackFlag,
        createTime: f.createTime,
        personSign: f.personSign,
        online: online,
        userStatus: online ? 0 : 5,
      );
      info('🟢 好友在线状态实时更新: friendId=$friendId online=$online');
    });
  }

  /// 刷新未读数量（在用户查看好友申请后调用）
  void refreshUnreadCount() {
    loadUnreadFriendRequestCount();
  }

  @override
  void onClose() {
    // 清理订阅
    WidgetsBinding.instance.removeObserver(this);
    searchController.dispose();
    _friendRequestSubscription?.cancel();
    _friendListRefreshSubscription?.cancel();
    _presenceSubscription?.cancel();
    super.onClose();
  }
}
