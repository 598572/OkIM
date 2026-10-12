import 'package:flutter/scheduler.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/call_session.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/services/call_badge_service.dart';
import 'package:xzll_im_flutter_client/services/call_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/services/user_cache_service.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/utils/call_history_merge.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

class CallHistoryController extends GetxController {
  final RxList<CallSession> callList = <CallSession>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool hasMore = true.obs;

  /// 首屏加载失败（列表为空且请求失败）：驱动失败态 + 重试（PP-079）
  final RxBool loadFailed = false.obs;
  final RxInt _page = 1.obs;
  final RxMap<String, UserInfo> _userCache = <String, UserInfo>{}.obs;

  /// REST /history 分页累计（c2c 为主，群通话只回主叫）
  List<CallSession> _restSessions = [];

  /// 本地群通话 CALL_MSG 补齐记录（被邀成员的群通话，feat-call-group 8.2）
  List<CallSession> _groupMsgSessions = [];

  /// 群 chatId → 群名（本地会话表带groupName，取不到兜底「群通话」）
  Map<String, String> _groupNameByChatId = {};

  static const int _pageSize = 20;

  @override
  void onInit() {
    super.onInit();
    // 进入通话历史页即清除未接红点（feat-call-c2c-experience 5.2）
    CallBadgeService.to.clear();
    loadHistory();
  }

  /// 加载通话历史
  ///
  /// feat-call-group 8.2：REST 结果 + 本地群通话 CALL_MSG 补齐记录按 callId
  /// 去重合并（被邀成员的群通话 calleeId=null 不在 REST 返回内）。
  Future<void> loadHistory({bool refresh = false}) async {
    if (isLoading.value) return;
    if (!refresh && !hasMore.value) return;

    isLoading.value = true;
    loadFailed.value = false;
    try {
      if (refresh) {
        _page.value = 1;
        hasMore.value = true;
      }

      final list = await CallService.getCallHistory(
        page: _page.value,
        pageSize: _pageSize,
      );

      if (refresh) {
        _restSessions = list;
      } else {
        _restSessions.addAll(list);
      }

      hasMore.value = list.length >= _pageSize;
      _page.value++;

      // 群通话消息补齐（每次加载都刷，DB 查询有索引，开销小）
      await _reloadGroupMsgSessions();
      callList.value = mergeCallHistory(_restSessions, _groupMsgSessions);

      // 预加载用户信息（群通话无单一对方，跳过）
      final c2cSessions = _restSessions.where((s) => !s.isGroupScene).toList();
      await _preloadUserInfo(c2cSessions);
    } catch (e, s) {
      error('[CallHistory] 加载通话历史失败: $e', s);
      // PP-079：首屏失败要有失败态——原先 catch 只记日志、列表保持空，
      // 视图按 `callList.isEmpty` 渲染空态「还没有通话记录」，
      // 用户以为本来就没记录，且页内没有任何重试入口。
      if (callList.value.isEmpty) {
        loadFailed.value = true;
      }
    } finally {
      isLoading.value = false;
    }
  }

  /// 本地群通话 CALL_MSG → CallSession（feat-call-group 8.2）
  /// 同时取本地会话表 chatId→群名映射，供群条目展示群标识。
  Future<void> _reloadGroupMsgSessions() async {
    try {
      final msgs = await IMSDKManager.to.getGroupCallMessages();
      _groupMsgSessions = msgs
          .map(CallSession.fromGroupCallMessage)
          .whereType<CallSession>()
          .toList();

      _groupNameByChatId = {};
      try {
        final conversations = await IMSDKManager.to.getConversations();
        for (final conv in conversations) {
          final chatId = conv['chatId']?.toString() ?? '';
          final groupName = conv['groupName']?.toString() ?? '';
          if (chatId.isNotEmpty && groupName.isNotEmpty) {
            _groupNameByChatId[chatId] = groupName;
          }
        }
      } catch (e, s) {
        warning('[CallHistory] 加载群名映射失败（群条目兜底「群通话」标签）: $e $s');
      }
      info('[CallHistory] 群通话消息补齐: ${_groupMsgSessions.length} 条');
    } catch (e, s) {
      error('[CallHistory] 加载群通话消息失败: $e', s);
      _groupMsgSessions = [];
    }
  }

  /// 预加载通话对方的用户信息
  Future<void> _preloadUserInfo(List<CallSession> sessions) async {
    final currentUserId = _currentUserId;
    for (final session in sessions) {
      final targetId = _getTargetUserId(session);
      if (!_userCache.containsKey(targetId)) {
        try {
          final userInfo = await UserCacheService.instance.getUserInfo(
            targetId,
          );
          if (userInfo != null) {
            _userCache[targetId] = userInfo;
          }
        } catch (_) {
          warning('预加载通话用户信息失败: $targetId');
        }
      }
    }
  }

  /// 获取通话对方的用户ID
  String _getTargetUserId(CallSession session) {
    final currentUserId = _currentUserId;
    return session.callerId == currentUserId
        ? session.calleeId
        : session.callerId;
  }

  /// 获取对方用户信息
  UserInfo? getTargetUser(CallSession session) {
    return _userCache[_getTargetUserId(session)];
  }

  /// 获取对方用户名（群通话返回群名/「群通话」标签，feat-call-group 8.2）
  String getTargetUserName(CallSession session) {
    if (session.isGroupScene) {
      return _groupNameOf(session) ?? '群通话'.tr;
    }
    final user = getTargetUser(session);
    // NP-03：userName 是登录账号（真机 device/72 实锤显示裸手机号），
    // 展示优先昵称 userFullName；只剩数字账号时兜底「用户+尾号」不泄漏裸号
    return callEntryDisplayName(
      userFullName: user?.userFullName,
      userName: user?.userName,
      userId: _getTargetUserId(session),
    );
  }

  /// 获取对方头像（群通话返回空串，视图侧用群图标占位）
  String getTargetAvatar(CallSession session) {
    if (session.isGroupScene) return '';
    final user = getTargetUser(session);
    return user?.headImage ?? '';
  }

  /// 从本地会话表解析群名（chatId=100-2-groupId 体系）
  String? _groupNameOf(CallSession session) {
    final groupId = session.groupId;
    if (groupId == null || groupId.isEmpty) return null;
    final chatId = ChatIdUtils.generateGroupChatId(groupId);
    return _groupNameByChatId[chatId];
  }

  /// 是否为呼出通话（群通话：发起人=呼出）
  bool isOutgoing(CallSession session) {
    return session.callerId == _currentUserId;
  }

  /// 获取通话状态文字
  String getStatusText(CallSession session) {
    if (session.isEnded && (session.duration ?? 0) > 0) {
      return _formatDuration(session.duration!);
    }
    switch (session.status) {
      case 0:
        return isOutgoing(session) ? '呼叫中'.tr : '来电'.tr;
      case 1:
        return '通话中'.tr;
      case 2:
        return (session.duration ?? 0) > 0
            ? _formatDuration(session.duration!)
            : '已结束'.tr;
      case 3:
        return isOutgoing(session) ? '无人接听'.tr : '未接听'.tr;
      case 4:
        return '已拒绝'.tr;
      default:
        return '';
    }
  }

  /// 通话状态颜色（未接听为红色）
  int get statusColorIndex => 0;

  /// 是否为未接听（需要红色显示）
  bool isMissed(CallSession session) {
    return session.status == 3;
  }

  /// 跳转到与对方的聊天页面（群通话跳群聊，feat-call-group 8.2）
  void navigateToChat(CallSession session) {
    if (session.isGroupScene) {
      final groupId = session.groupId;
      if (groupId == null || groupId.isEmpty) return;
      final groupName = _groupNameOf(session) ?? '群通话'.tr;
      Get.toNamed(
        RouterName.chat,
        arguments: Conversation(
          name: groupName,
          headImage: '',
          lastMessage: null,
          timestamp: '',
          userId: _currentUserId,
          unreadCount: 0,
          chatType: 2,
          groupId: groupId,
          groupName: groupName,
          chatId: ChatIdUtils.generateGroupChatId(groupId),
        ),
      );
      return;
    }
    final targetId = _getTargetUserId(session);
    final userName = getTargetUserName(session);
    final avatar = getTargetAvatar(session);
    Get.toNamed(
      RouterName.chat,
      // 与 redial 同契约：ChatLogic.onInit 强转 Conversation，传 Map 必崩
      arguments: Conversation(
        name: userName,
        headImage: avatar,
        lastMessage: '',
        timestamp: '',
        userId: _currentUserId,
        unreadCount: 0,
        chatType: 1,
        targetUserId: targetId,
        targetUserName: userName,
        targetUserAvatar: avatar,
      ),
    );
  }

  /// 回拨（照稿 s-calllog .cl-call 绿色按钮）：定位会话 + 复用 ChatLogic 发起通话。
  /// 群通话只定位会话（发起入口在群聊页）。
  void redial(CallSession session) {
    if (session.isGroupScene) {
      navigateToChat(session);
      return;
    }
    final targetId = _getTargetUserId(session);
    final userName = getTargetUserName(session);
    final avatar = getTargetAvatar(session);
    Get.toNamed(
      RouterName.chat,
      arguments: Conversation(
        name: userName,
        headImage: avatar,
        lastMessage: '',
        timestamp: '',
        userId: _currentUserId,
        unreadCount: 0,
        chatType: 1,
        targetUserId: targetId,
      ),
    );
    // 路由构建后控制器已注册（ChatBinding 路由期创建），下一帧发起通话
    SchedulerBinding.instance.addPostFrameCallback((_) {
      try {
        final chatLogic = Get.find<ChatLogic>();
        // 媒体类型约定与聊天页一致：1=视频，2=语音
        chatLogic.initiateCall(mediaType: session.isVideo ? 1 : 2);
      } catch (e, s) {
        warning('[CallHistory] 回拨发起失败: $e $s');
      }
    });
  }

  /// 格式化时长
  String _formatDuration(int seconds) {
    if (seconds < 60) return '@n秒'.trParams({'n': '$seconds'});
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '@m分@s秒'.trParams({'m': '$m', 's': '$s'});
  }

  /// 格式化时间显示（今天/昨天/更早）
  String formatTime(DateTime time) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(Duration(days: 1));
    final date = DateTime(time.year, time.month, time.day);

    final timeStr =
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

    if (date == today) return '@t 今天'.trParams({'t': timeStr});
    if (date == yesterday) return '@t 昨天'.trParams({'t': timeStr});
    return '${time.month}/${time.day} $timeStr';
  }

  /// 判断是否需要显示日期分隔
  bool shouldShowDateSeparator(int index) {
    if (index == 0) return true;
    final current = callList[index].createTime;
    final previous = callList[index - 1].createTime;
    return DateTime(current.year, current.month, current.day) !=
        DateTime(previous.year, previous.month, previous.day);
  }

  /// 获取日期分隔文字
  String getDateHeaderText(DateTime time) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(Duration(days: 1));
    final date = DateTime(time.year, time.month, time.day);

    if (date == today) return '今天'.tr;
    if (date == yesterday) return '昨天'.tr;
    return '@y年@m月@d日'.trParams({
      'y': '${time.year}',
      'm': '${time.month}',
      'd': '${time.day}',
    });
  }

  String get _currentUserId => Get.find<AppData>().user.value.id;
}

/// 通话记录条目的展示名（NP-03，纯函数便于钉测）。
///
/// 真机 device/72 实锤显示裸手机号——`userName` 是登录账号（手机号形态），
/// 不是昵称。展示口径：昵称 userFullName 优先；只剩数字账号时兜底
/// 「用户+尾号4位」（与 greeting 的 displayName 兜底同口径），不泄漏裸号。
String callEntryDisplayName({
  String? userFullName,
  String? userName,
  required String userId,
}) {
  final nick = (userFullName ?? '').trim();
  if (nick.isNotEmpty) return nick;
  final account = (userName ?? '').trim();
  // 纯数字账号（手机号/裸 id 形态）不作为展示名
  if (account.isNotEmpty && !RegExp(r'^\d+$').hasMatch(account)) return account;
  final tail = userId.length > 4 ? userId.substring(userId.length - 4) : userId;
  return '用户@tail'.trParams({'tail': tail});
}
