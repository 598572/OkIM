import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request_push_message.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/screens/home/home_logic.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import '../services/friend_service.dart';

/// 新的朋友页（照稿 s-newfriends：nf-item 行 + 状态按钮组 + 底部「没有更多新的朋友」）。
/// 保留收到的/发出的双 Tab 与接受/拒绝接口、通讯录 badge 联动逻辑。
class FriendRequestScreen extends StatefulWidget {
  const FriendRequestScreen({super.key});

  @override
  State<FriendRequestScreen> createState() => _FriendRequestScreenState();
}

class _FriendRequestScreenState extends State<FriendRequestScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final FriendService _friendService = FriendService();
  final AppData _authService = Get.find();

  List<FriendRequest> _receivedRequests = [];
  List<FriendRequest> _sentRequests = [];

  /// 申请对端用户信息缓存（userId → 昵称/头像，补服务端不带的字段）
  final Map<String, UserInfo> _userCache = {};
  bool _isLoadingReceived = true;
  bool _isLoadingSent = true;
  String _errorMessageReceived = '';
  String _errorMessageSent = '';
  bool _hasChanges = false; // 标记是否有操作变化

  /// 好友申请推送事件订阅
  StreamSubscription? _friendRequestSubscription;

  /// CH7W-029：进入页面是否已执行过一次 badge 清零（原 initState 里
  /// Future.delayed(500ms) 无条件清零与推送监听竞态，500ms 窗口内
  /// 新推送的 badge 被吞；改为列表首次加载完成后清零，之后新推送 badge 保持亮）
  bool _badgeClearedOnEnter = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadReceivedRequests();
    _loadSentRequests();
    _setupFriendRequestListener();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _friendRequestSubscription?.cancel();
    super.dispose();
  }

  /// 加载收到的好友申请
  Future<void> _loadReceivedRequests() async {
    final currentUser = _authService.user.value;

    try {
      final response = await _friendService.getReceivedRequests(currentUser.id);

      setState(() {
        _isLoadingReceived = false;
        if (response.success && response.data != null) {
          _receivedRequests = response.data!;
          _errorMessageReceived = '';
        } else {
          _receivedRequests = [];
          _errorMessageReceived = response.message ?? '加载收到的申请失败'.tr;
        }
      });
      _enrichRequestUsers();
    } catch (e) {
      setState(() {
        _isLoadingReceived = false;
        _receivedRequests = [];
        _errorMessageReceived = '网络异常，请检查网络连接'.tr;
      });
    } finally {
      // 首次加载完成（无论成败）才清零进入前的 badge；推送触发的刷新不清，
      // 保证进入页面后新推送的 badge 仍亮（CH7W-029）
      if (!_badgeClearedOnEnter) {
        _badgeClearedOnEnter = true;
        _clearUnreadCountInContacts();
      }
    }
  }

  /// 走查 8 轮：申请列表服务端不带昵称/头像（显示裸 12 位 ID）——
  /// 批量查用户信息补齐（fullName 优先，登录名兜底）
  Future<void> _enrichRequestUsers() async {
    final ids = <String>{
      ..._receivedRequests.map((r) => r.fromUserId),
      ..._sentRequests.map((r) => r.toUserId),
    }.where((id) => id.isNotEmpty).toList();
    if (ids.isEmpty) return;
    try {
      final users = await UserInfoService.batchGetUserInfo(ids);
      if (!mounted || users.isEmpty) return;
      setState(() => _userCache.addAll(users));
    } catch (_) {
      // 补全失败保持原样（ID 兜底显示）
    }
  }

  /// 加载发出的好友申请
  Future<void> _loadSentRequests() async {
    final currentUser = _authService.user.value;

    try {
      final response = await _friendService.getSentRequests(currentUser.id);

      setState(() {
        _isLoadingSent = false;
        if (response.success && response.data != null) {
          _sentRequests = response.data!;
          _errorMessageSent = '';
        } else {
          _sentRequests = [];
          _errorMessageSent = response.message ?? '加载发出的申请失败'.tr;
        }
      });
      _enrichRequestUsers();
    } catch (e) {
      setState(() {
        _isLoadingSent = false;
        _sentRequests = [];
        _errorMessageSent = '网络异常，请检查网络连接'.tr;
      });
    }
  }

  /// 接受好友申请（接受后联动刷新通讯录与 badge）
  Future<void> _acceptRequest(FriendRequest request) async {
    final currentUser = _authService.user.value;

    try {
      final response = await _friendService.acceptFriendRequest(
        request.requestId,
        currentUser.id,
      );

      if (response.success) {
        _toast('已添加好友，快去打招呼吧'.tr);
        _hasChanges = true;
        _loadReceivedRequests(); // 刷新列表
        _refreshContactsAndBadge();

        // 刷新会话列表（服务端已创建系统消息会话）
        try {
          final conversationLogic = Get.find<ConversationLogic>();
          conversationLogic.loadConversations();
        } catch (e) {
          info('⚠️ 触发会话列表刷新失败: $e');
        }
      } else {
        _toast(
          '操作失败: @message'.trParams({'message': response.message ?? ''}),
          err: true,
        );
      }
    } catch (e) {
      _toast('操作出错'.tr, err: true);
    }
  }

  /// 拒绝好友申请
  Future<void> _rejectRequest(FriendRequest request) async {
    final currentUser = _authService.user.value;

    try {
      final response = await _friendService.rejectFriendRequest(
        request.requestId,
        currentUser.id,
      );

      if (response.success) {
        _toast('已忽略'.tr);
        _hasChanges = true;
        _loadReceivedRequests(); // 刷新列表
        _refreshContactsAndBadge();
      } else {
        _toast(
          '操作失败: @message'.trParams({'message': response.message ?? ''}),
          err: true,
        );
      }
    } catch (e) {
      _toast('操作出错'.tr, err: true);
    }
  }

  /// 接受/忽略后联动：刷新通讯录列表与未读 badge（照稿 renderContacts + nfPending 联动）
  void _refreshContactsAndBadge() {
    try {
      final contactsLogic = Get.find<ContactsLogic>();
      contactsLogic.refreshFriendList();
      contactsLogic.refreshUnreadCount();
    } catch (e) {
      info('⚠️ 刷新通讯录失败: $e');
    }
  }

  void _toast(String msg, {bool err = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    // 顶层 OkToast 需要根 Navigator；本页直接用轻量 SnackBar 兜底同语义
    messenger?.showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: OkColors.textInverse)),
        backgroundColor: err ? OkColors.danger : OkColors.toastBg,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        // 返回是否有变化，用于刷新上级页面
        Navigator.of(context).pop(_hasChanges);
        return false;
      },
      child: Scaffold(
        backgroundColor: OkColors.bgPage,
        appBar: AppBar(
          title: Text('新的朋友'.tr, style: OkTextStyles.title),
          centerTitle: true,
          backgroundColor: OkColors.bgNav,
          bottom: TabBar(
            controller: _tabController,
            indicatorColor: OkColors.primary,
            labelColor: OkColors.primary,
            unselectedLabelColor: OkColors.textSecondary,
            tabs: [
              Tab(text: '收到的申请'.tr),
              Tab(text: '发出的申请'.tr),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            RefreshIndicator(
              onRefresh: _loadReceivedRequests,
              child: _buildReceivedRequestsTab(),
            ),
            RefreshIndicator(
              onRefresh: _loadSentRequests,
              child: _buildSentRequestsTab(),
            ),
          ],
        ),
      ),
    );
  }

  /// 构建收到的申请标签页
  Widget _buildReceivedRequestsTab() {
    return OkPageStates(
      state: _isLoadingReceived
          ? OkPageState.loading
          : _errorMessageReceived.isNotEmpty
              ? OkPageState.failed
              : _receivedRequests.isEmpty
                  ? OkPageState.empty
                  : OkPageState.normal,
      skeletonRows: 5,
      empty: OkEmptyData(
        title: '暂无收到的好友申请'.tr,
        icon: Icons.inbox_outlined,
      ),
      onRetry: _loadReceivedRequests,
      child: ListView.builder(
        itemCount: _receivedRequests.length + 1,
        itemBuilder: (context, index) {
          if (index == _receivedRequests.length) {
            // 底部提示（照稿 .ok-more）
            return Padding(
              padding: const EdgeInsets.all(OkSpacing.s16),
              child: Center(
                child: Text('没有更多新的朋友'.tr,
                    style: const TextStyle(
                        fontSize: 12, color: OkColors.textTertiary)),
              ),
            );
          }
          final r = _receivedRequests[index];
          return NewFriendItem.received(
            request: r,
            userInfo: _userCache[r.fromUserId],
            onAccept: r.isPending ? () => _acceptRequest(r) : null,
            onIgnore: r.isPending ? () => _rejectRequest(r) : null,
          );
        },
      ),
    );
  }

  /// 构建发出的申请标签页（右端灰字状态，无操作按钮）
  Widget _buildSentRequestsTab() {
    return OkPageStates(
      state: _isLoadingSent
          ? OkPageState.loading
          : _errorMessageSent.isNotEmpty
              ? OkPageState.failed
              : _sentRequests.isEmpty
                  ? OkPageState.empty
                  : OkPageState.normal,
      skeletonRows: 5,
      empty: OkEmptyData(
        title: '暂无发出的好友申请'.tr,
        icon: Icons.outbox_outlined,
      ),
      onRetry: _loadSentRequests,
      child: ListView.builder(
        itemCount: _sentRequests.length,
        itemBuilder: (context, index) {
          final r = _sentRequests[index];
          return NewFriendItem.sent(
            request: r,
            userInfo: _userCache[r.toUserId],
          );
        },
      ),
    );
  }

  /// 设置好友申请推送监听
  void _setupFriendRequestListener() {
    _friendRequestSubscription = AppEvent.onFriendRequestPush.stream.listen((
      FriendRequestPushMessage pushMessage,
    ) {
      info("🔔 好友申请页面收到推送: ${pushMessage.pushContent}");

      if (pushMessage.isNewRequest) {
        _loadReceivedRequests();
      } else {
        _loadSentRequests();
      }
    });
  }

  /// 清除通讯录中的未读数量（CH7W-029：由首次列表加载完成触发，不再用定时器）
  void _clearUnreadCountInContacts() {
    try {
      final contactsLogic = Get.find<ContactsLogic>();
      contactsLogic.unreadFriendRequestCount.value = 0;
      info("✅ 已清除通讯录未读好友申请数量");
    } catch (e) {
      info("⚠️ 清除通讯录未读数量失败: $e");
    }

    try {
      final homeLogic = Get.find<HomeLogic>();
      homeLogic.clearFriendTabBadge();
    } catch (e) {
      info("⚠️ 清除朋友Tab红点失败: $e");
    }
  }
}

/// 新的朋友行（照稿 .nf-item：44 圆头像 + 名字/来源 + 状态按钮组）。
///
/// 按钮组（照稿 renderPushed）：
/// - 待处理：忽略 outline + 接受 primary
/// - 已同意 → 灰「已添加」；已拒绝 → 灰「已忽略」；已过期 → 灰「等待验证」
/// - 发出的申请：右端灰字状态（无按钮）
class NewFriendItem extends StatelessWidget {
  const NewFriendItem.received({
    super.key,
    required this.request,
    this.userInfo,
    this.onAccept,
    this.onIgnore,
  }) : isSent = false;

  const NewFriendItem.sent({
    super.key,
    required this.request,
    this.userInfo,
  })  : onAccept = null,
        onIgnore = null,
        isSent = true;

  final FriendRequest request;

  /// 对端用户信息（走查 8 轮：服务端列表不带回昵称/头像——页面批量补全后传入）
  final UserInfo? userInfo;
  final VoidCallback? onAccept;
  final VoidCallback? onIgnore;
  final bool isSent;

  @override
  Widget build(BuildContext context) {
    final enriched = userInfo;
    final fallbackName = isSent
        ? (request.toUserName ?? request.toUserId)
        : (request.fromUserName ?? request.fromUserId);
    final name = enriched == null
        ? fallbackName
        : (enriched.userFullName?.isNotEmpty == true
            ? enriched.userFullName!
            : (enriched.userName.isNotEmpty ? enriched.userName : fallbackName));
    final sub = isSent
        ? (request.isAccepted
            ? '对方已同意，快去打招呼吧'.tr
            : request.isPending
                ? '等待对方验证'.tr
                : request.isRejected
                    ? '对方已忽略'.tr
                    : '已过期'.tr)
        : request.isPending
            ? (request.requestMessage?.isNotEmpty == true
                ? request.requestMessage!
                : '请求添加你为好友'.tr)
            : request.isAccepted
                ? '已添加，快去打招呼吧'.tr
                : request.statusText;
    return Container(
      constraints: const BoxConstraints(minHeight: 66),
      padding: const EdgeInsets.symmetric(
          horizontal: OkSpacing.s16, vertical: OkSpacing.s12),
      decoration: const BoxDecoration(
        color: OkColors.surface,
        border: Border(top: BorderSide(color: OkColors.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          OkAvatar(
            name: name,
            imageUrl: userInfo?.headImage,
            size: OkAvatarSize.l,
          ),
          const SizedBox(width: OkSpacing.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: OkTextStyles.title),
                const SizedBox(height: 2),
                Text(sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: OkTextStyles.caption),
              ],
            ),
          ),
          _buildRight(),
        ],
      ),
    );
  }

  /// 右端状态按钮组（照稿 nf-item right）
  Widget _buildRight() {
    if (!isSent && request.isPending) {
      return Row(
        children: [
          _NfButton(label: '忽略'.tr, primary: false, onTap: onIgnore),
          const SizedBox(width: OkSpacing.s8),
          _NfButton(label: '接受'.tr, primary: true, onTap: onAccept),
        ],
      );
    }
    final label = isSent
        ? request.statusText
        : request.isAccepted
            ? '已添加'.tr
            : request.isRejected
                ? '已忽略'.tr
                : '等待验证'.tr;
    // 灰 disabled（照稿 .ok-add.gray：bgChat 底二级灰字）
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 13),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: OkColors.bgChat,
        borderRadius: BorderRadius.circular(OkRadius.r6),
      ),
      child: Text(label,
          style: OkTextStyles.secondary
              .copyWith(fontSize: 13, color: OkColors.textSecondary)),
    );
  }
}

/// m 号按钮（照稿 .ok-btn.m：36 高 r8；outline 变体描边）
class _NfButton extends StatelessWidget {
  const _NfButton({
    required this.label,
    required this.primary,
    this.onTap,
  });

  final String label;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (primary) {
      return Material(
        color: OkColors.primary,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(OkRadius.r8),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: OkSpacing.s16),
            alignment: Alignment.center,
            child: Text(label,
                style: OkTextStyles.secondary.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: OkColors.textInverse)),
          ),
        ),
      );
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: OkSpacing.s16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(OkRadius.r8),
          border: Border.all(color: OkColors.dividerStrong, width: 1),
        ),
        child: Text(label,
            style: OkTextStyles.secondary.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: OkColors.textPrimary)),
      ),
    );
  }
}
