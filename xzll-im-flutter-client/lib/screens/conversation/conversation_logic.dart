import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/constant/app_event.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/call_badge_service.dart';
import 'package:xzll_im_flutter_client/services/conversation_service.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_diff.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_settings_merge.dart';
import 'package:xzll_im_flutter_client/screens/conversation/utils/conversation_target_guard.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// 会话列表每页条数（PP-067）。与服务端 default 一致，避免两处各写一个数。
const int kConversationPageSize = 20;

/// 判断服务端这一页之后是否还有下一页（PP-067，纯函数便于钉测）。
///
/// 只有「返回条数达到整页」才可能还有下一页；不足整页即到底。
bool hasMoreFromPage(int returnedCount, int pageSize) {
  if (pageSize <= 0) return false;
  return returnedCount >= pageSize;
}

/// 离线消息同步完成后是否需要重载会话列表（PP-141，纯函数便于钉测）。
///
/// 背景：`imsdk_manager._onOfflineSyncComplete` 原先**无条件**调用
/// `loadConversations()`。真机实测一次冷启动内该接口被请求两次
/// （onInit 一次 + 同步完成一次，相隔约 8 秒）——成功时是多余的一轮请求，
/// 服务端不可用时则把失败又重试一遍。
///
/// 规则：在途不叠加；刚成功加载过（默认 5 秒窗口内）不重载；其余照常。
bool shouldReloadAfterOfflineSync({
  required DateTime? lastLoadedAt,
  required DateTime now,
  required bool isLoading,
  Duration window = const Duration(seconds: 5),
}) {
  if (isLoading) return false;
  if (lastLoadedAt == null) return true;
  return now.difference(lastLoadedAt) >= window;
}

class ConversationLogic extends GetxController {
  /// PP-067：允许注入以便钉测分页行为；生产走默认实现。
  ConversationLogic({ConversationListSource? conversationService})
    : _conversationService = conversationService ?? ConversationService();

  // WebSocket已由SDK管理，这里不再需要直接引用
  final ConversationListSource _conversationService;
  final IMSDKManager _imSdkManager = Get.find<IMSDKManager>();

  ///会话列表
  final RxList<Conversation> conversationList = <Conversation>[].obs;

  /// 群成员头像缓存 {groupId: [avatarUrl1, avatarUrl2, ...]}
  final RxMap<String, List<String>> groupMemberAvatars =
      <String, List<String>>{}.obs;

  /// 加载状态
  final RxBool isLoading = false.obs;

  /// 错误信息
  final RxString errorMessage = ''.obs;

  /// PP-067：分页状态。此前只取服务端第 1 页 20 条且无触底加载，
  /// 会话数 >20 的用户冷启动后看不到也打不开更早的会话。
  final RxInt currentPage = 1.obs;
  final RxBool hasMore = true.obs;
  final RxBool isLoadingMore = false.obs;

  /// 上次成功加载完成的时间（PP-141：用于抑制离线同步完成后的冗余重载）
  DateTime? _lastLoadedAt;

  /// 事件订阅（onClose时需要cancel防止内存泄漏）
  StreamSubscription<List<Conversation>>? _conversationsSub;
  StreamSubscription<Conversation>? _conversationSub;
  StreamSubscription<void>? _groupSystemSub;
  StreamSubscription<Map<String, dynamic>>? _withdrawSub;

  @override
  void onInit() {
    super.onInit();
    _conversationsSub = AppEvent.onConversationsUpdated.listen(
      onConversationsUpdate,
    );
    _conversationSub = AppEvent.onConversationUpdated.listen(
      onConversationUpdate,
    );
    _groupSystemSub = AppEvent.onGroupSystemMessage.listen((_) {
      info('🔔 收到群系统消息，刷新会话列表（群名/公告等变更）');
      refreshConversations();
    });
    _withdrawSub = AppEvent.onMessageWithdrawn.listen(_onMessageWithdrawn);
    // 加载会话列表
    loadConversations();
    // 刷新通话历史未接红点（feat-call-c2c-experience 5.2）
    CallBadgeService.to.refresh();
  }

  @override
  void onClose() {
    _conversationsSub?.cancel();
    _conversationSub?.cancel();
    _groupSystemSub?.cancel();
    _withdrawSub?.cancel();
    super.onClose();
  }

  /// 单聊撤回：若撤回的正是某会话最后一条，实时把该会话 lastMessage 改为撤回文案
  void _onMessageWithdrawn(Map<String, dynamic> event) {
    final chatId = event['chatId'] as String?;
    final msgId = event['msgId'] as String?;
    if (chatId == null || msgId == null) return;
    final idx = conversationList.indexWhere((c) => c.chatId == chatId);
    if (idx == -1) return;
    final conv = conversationList[idx];
    if (conv.lastMsgId == msgId) {
      conversationList[idx] = conv.copyWith(
        lastMessage: '对方撤回了一条消息',
        lastMsgFormat: 1,
      );
    }
  }

  /// 加载会话列表
  Future<void> loadConversations() async {
    try {
      isLoading.value = true;
      errorMessage.value = '';
      info('📥 开始加载会话列表...');

      // PP-139：先用本地会话库渲染首屏。接口不可用（后端重启/弱网）时
      // 用户仍能看到会话列表，而不是白屏或失败页。
      await _renderLocalConversationsFirst();

      final response = await _conversationService.getConversationList();

      if (response.success && response.data != null) {
        // ✅ 去重处理：如果服务端返回了重复的会话，只保留一个
        List<Conversation> serverList = _deduplicateConversations(
          response.data!,
        );

        // ✅ 智能合并：保留本地和服务器数据中时间戳更新的那个
        List<Conversation> mergedList = _mergeConversations(
          conversationList,
          serverList,
        );

        // PP-143：**先用服务端返回的会话渲染**，再补昵称/头像。
        // 原实现把 assignAll 排在 `await enrich...` 之后 —— 即使 lastChatList 秒回，
        // 列表也要等第二轮网络（批量用户信息）返回才显示。
        // 走查反馈（微信式体验）：两次 assignAll 会让整列表头像/昵称/顺序肉眼
        // 可见地跳一遍。改为静默 diff 合并——内容没变的行保持同一实例不重绘，
        // 只动真变化的行；排序在合并后统一做一次。
        _applyConversationDiff(mergedList);

        // ✅ 补充用户信息（头像和昵称）：网络往返不再阻塞首屏
        info('🔍 开始补充会话用户信息，会话数量: ${mergedList.length}');
        final enrichedConversations =
            await UserInfoService.enrichConversationsWithUserInfo(mergedList);
        // CH7W-069：从 SDK DB 对齐 [有人@我] 标记（服务端会话接口不下发该
        // 状态；SDK 收群消息按 proto atUserIds/atAll 置位，标已读清零）
        await _applyAtMeFlags(enrichedConversations);
        // 补全完成后再 diff 一次（昵称/头像/atMe 到此才齐；只动变化的行）
        _applyConversationDiff(enrichedConversations);
        // 走查反馈：展示信息落盘——下次冷启动首帧即完整昵称/头像（不再
        // 裸 userId + 占位头像跳变）。异步执行不阻塞列表。
        _persistConversationDisplayInfo(enrichedConversations);
        // 走查12项#11：全量刷新完成广播事件，HomeLogic 角标随之重算
        AppEvent.onConversationListChanged.add(null);
        // 异步同步历史消息，不阻塞会话列表展示
        _imSdkManager.syncCrossDeviceHistory();

        // 异步加载群成员头像（不阻塞会话列表显示）
        _loadGroupMemberAvatars(enrichedConversations);

        // 打印补充后的信息
        for (int i = 0; i < conversationList.length; i++) {
          final conv = conversationList[i];
          info(
            '补充后会话$i - targetUserId: ${conv.targetUserId}, targetUserName: ${conv.targetUserName}, targetUserAvatar: ${conv.targetUserAvatar}',
          );
        }

        info(
          '✅ 成功加载 ${conversationList.length} 个会话（服务器: ${response.data!.length}，已补充用户信息）',
        );

        // PP-141：记录成功时刻，供离线同步完成后的重载判定
        _lastLoadedAt = DateTime.now();

        // PP-067：首屏是第 1 页，是否还有下一页由本页条数决定
        currentPage.value = 1;
        hasMore.value = hasMoreFromPage(
          serverList.length,
          kConversationPageSize,
        );
      } else {
        errorMessage.value = response.message ?? '加载失败';
        info('❌ 加载会话列表失败: ${errorMessage.value}');
      }
    } catch (e, s) {
      errorMessage.value = '加载异常: $e';
      info('❌ 加载会话列表异常: $e');
    } finally {
      isLoading.value = false;
    }
  }

  /// 首屏本地兜底渲染（PP-139）。
  ///
  /// 仅在列表为空时填充——已有数据（push 更新/上次渲染结果）不被本地旧数据覆盖。
  /// 本地数据没有昵称/头像，随后由服务端回源的 enrich 链路补齐。
  Future<void> _renderLocalConversationsFirst() async {
    if (conversationList.isNotEmpty) return;
    try {
      final local = await _imSdkManager.getLocalConversations();
      if (local.isEmpty || conversationList.isNotEmpty) return;
      conversationList.assignAll(local);
      _sortConversations();
      // 走查反馈：首帧群头像直接读本地成员缓存（群成员表 head_image 落盘）
      // 拼九宫格，不再紫色占位等人回来
      await _prefillGroupAvatarsFromCache(local);
      // 首帧头像预解码：splash 窗口期把昵称/头像图喂进图片缓存，列表首绘
      // 即有真图（普通 Map 变更不触发 Obx，refresh 重绘吃本地数据）
      _precacheConversationAvatars(local);
      conversationList.refresh();
      info('💾 首屏已用本地会话渲染 ${local.length} 条（等服务端回源合并）');
    } catch (e) {
      // 本地读取失败不阻断网络路径
      info('⚠️ 本地会话首屏渲染失败，继续走网络: $e');
    }
  }

  /// 头像 URL 预解码（fire-and-forget）：本地渲染完成后立刻开始下载/解码，
  /// splash→首绘的时间窗正好被利用，行绘制时图片已在缓存。
  void _precacheConversationAvatars(List<Conversation> conversations) {
    final ctx = Get.context;
    if (ctx == null) return;
    for (final c in conversations) {
      final avatar = c.targetUserAvatar;
      if (avatar != null && avatar.isNotEmpty) {
        precacheImage(NetworkImage(avatar), ctx, onError: (_, __) {});
      }
      if (c.chatType == 2 && c.groupId != null) {
        for (final url in (groupMemberAvatars[c.groupId] ?? const <String>[])) {
          precacheImage(NetworkImage(url), ctx, onError: (_, __) {});
        }
      }
    }
  }

  /// 从 SDK 群成员缓存预填群头像九宫格（仅填缺失项，服务端链路可再覆盖）。
  Future<void> _prefillGroupAvatarsFromCache(
    List<Conversation> conversations,
  ) async {
    for (final conv in conversations) {
      if (conv.chatType != 2 ||
          conv.groupId == null ||
          conv.groupId!.isEmpty ||
          groupMemberAvatars.containsKey(conv.groupId)) {
        continue;
      }
      try {
        final cached = await _imSdkManager.getCachedGroupMembers(conv.groupId!);
        final avatars = cached
            .map((m) => m['headImage']?.toString() ?? '')
            .where((url) => url.isNotEmpty)
            .take(9)
            .toList();
        if (avatars.isNotEmpty) {
          groupMemberAvatars[conv.groupId!] = avatars;
        }
      } catch (e) {
        debug('预填群头像缓存失败: $e');
      }
    }
  }

  /// 离线消息同步完成后由 IMSDKManager 调用（PP-141）。
  ///
  /// 不再无条件全量重载：在途不叠加、刚加载过（5 秒窗口内）不重载。
  void onOfflineSyncComplete() {
    final should = shouldReloadAfterOfflineSync(
      lastLoadedAt: _lastLoadedAt,
      now: DateTime.now(),
      isLoading: isLoading.value,
    );
    if (!should) {
      info('⏭️ 离线同步完成，但刚加载过会话列表——跳过冗余重载（PP-141）');
      return;
    }
    loadConversations();
  }

  /// 触底加载下一页会话（PP-067）。
  ///
  /// 此前只有首屏 20 条且列表无触底监听，会话数 >20 的用户看不到更早的会话；
  /// 同仓 SDK 的 `_fetchAllConversations` 已证明该接口支持分页。
  Future<void> loadMoreConversations() async {
    if (isLoadingMore.value || isLoading.value) return;
    if (!hasMore.value) return;

    final nextPage = currentPage.value + 1;
    isLoadingMore.value = true;
    try {
      final response = await _conversationService.getConversationList(
        currentPage: nextPage,
        pageSize: kConversationPageSize,
      );

      if (!response.success || response.data == null) {
        info('❌ 加载更多会话失败，保持当前列表');
        return;
      }

      final pageList = _deduplicateConversations(response.data!);
      if (pageList.isEmpty) {
        // 空页即到底，避免无限触底请求
        hasMore.value = false;
        currentPage.value = nextPage;
        return;
      }

      // 复用首屏同一套合并/补全链路，保证与首屏一致（不另造一份）
      final merged = _mergeConversations(conversationList, pageList);
      final enriched = await UserInfoService.enrichConversationsWithUserInfo(
        merged,
      );
      await _applyAtMeFlags(enriched);
      _applyConversationDiff(enriched);
      _persistConversationDisplayInfo(enriched);
      _loadGroupMemberAvatars(enriched);

      currentPage.value = nextPage;
      hasMore.value = hasMoreFromPage(pageList.length, kConversationPageSize);
      info('✅ 加载第 $nextPage 页会话，共 ${conversationList.length} 个');
    } catch (e, s) {
      info('❌ 加载更多会话异常: $e $s');
    } finally {
      isLoadingMore.value = false;
    }
  }

  /// 新入列表会话的背景补全（走查8轮：push 构造的会话缺昵称/群名/头像，
  /// 此前必须下拉刷新才有）。c2c 走批量用户信息；群走 groupInfo 补群名 +
  /// 群成员头像拼合。失败静默（下次 loadConversations 仍会补）。
  Future<void> _enrichConversationInBackground(Conversation data) async {
    final chatId = data.chatId;
    if (chatId == null || chatId.isEmpty) return;
    try {
      Conversation? updated;
      if (data.groupId != null && data.groupId!.isNotEmpty) {
        final group = await UserApi.getGroupInfo(groupId: data.groupId!);
        final gname = group?['groupName']?.toString();
        final gavatar = group?['groupAvatar']?.toString();
        if (gname != null && gname.isNotEmpty && gname != '未知用户') {
          updated = data.copyWith(groupName: gname, groupAvatar: gavatar);
        }
        await _loadGroupMemberAvatars([data]);
      } else if (data.targetUserId != null && data.targetUserId!.isNotEmpty) {
        final enriched = await UserInfoService.enrichConversationsWithUserInfo([
          data,
        ]);
        updated = enriched.first;
      }
      if (updated == null || isClosed) return;
      final i = conversationList.indexWhere((c) => c.chatId == chatId);
      if (i != -1) {
        conversationList[i] = updated;
        _sortConversations();
      }
    } catch (e) {
      debug('新会话信息补全失败: $e');
    }
  }

  /// 异步加载群成员头像URL（用于群头像拼接）
  /// 静默 diff 合并（走查反馈·微信式体验）：内容没变的行保持同一实例
  /// 不重绘，只原位替换真变化的行，新行追加，排序统一做一次。
  void _applyConversationDiff(List<Conversation> incoming) {
    final incomingByChatId = <String, Conversation>{
      for (final c in incoming)
        if (c.chatId != null && c.chatId!.isNotEmpty) c.chatId!: c,
    };
    for (int i = 0; i < conversationList.length; i++) {
      final id = conversationList[i].chatId;
      final next = (id == null) ? null : incomingByChatId[id];
      if (next != null &&
          !conversationDisplayEquals(conversationList[i], next)) {
        conversationList[i] = next;
      }
    }
    final known = <String>{
      for (final c in conversationList)
        if (c.chatId != null) c.chatId!,
    };
    for (final n in incoming) {
      final id = n.chatId;
      if (id == null || id.isEmpty) continue;
      if (!known.contains(id)) {
        conversationList.add(n);
        known.add(id);
      }
    }
    _sortConversations();
    conversationList.refresh();
  }

  /// 展示信息（昵称/头像）落盘（v12 列）——冷启动首帧完整形态的数据来源。
  void _persistConversationDisplayInfo(List<Conversation> conversations) {
    final items = <Map<String, String>>[];
    for (final c in conversations) {
      final chatId = c.chatId;
      if (chatId == null || chatId.isEmpty) continue;
      // 群聊展示名走 groupName 列（建表即有），这里只落单聊昵称/头像
      items.add({
        'chatId': chatId,
        'targetUserName': c.chatType == 2 ? '' : (c.targetUserName ?? ''),
        'targetUserAvatar': c.targetUserAvatar ?? '',
      });
    }
    _imSdkManager.updateConversationDisplayInfo(items);
  }

  Future<void> _loadGroupMemberAvatars(List<Conversation> conversations) async {
    final groupConvs = conversations.where(
      (c) => c.chatType == 2 && c.groupId != null,
    );
    for (final conv in groupConvs) {
      if (groupMemberAvatars.containsKey(conv.groupId)) continue;
      // 冷启动先读本地成员缓存（群成员表 head_image 落盘），首帧即真九宫格，
      // 不再显示紫色占位；缓存缺失才走服务端
      try {
        final cached = await _imSdkManager.getCachedGroupMembers(conv.groupId!);
        final cachedAvatars = cached
            .map((m) => m['headImage']?.toString() ?? '')
            .where((url) => url.isNotEmpty)
            .take(9)
            .toList();
        if (cachedAvatars.isNotEmpty) {
          groupMemberAvatars[conv.groupId!] = cachedAvatars;
          continue;
        }
      } catch (e) {
        debug('读取群成员缓存失败: $e');
      }
      try {
        final members = await UserApi.getGroupMembers(groupId: conv.groupId!);
        final avatars = members
            .map((m) => m['headImage']?.toString() ?? '')
            .where((url) => url.isNotEmpty)
            .take(9)
            .toList();
        if (avatars.isNotEmpty) {
          groupMemberAvatars[conv.groupId!] = avatars;
        }
      } catch (e, s) {
        debug('加载群成员头像失败: $e');
      }
    }
  }

  /// 去重会话列表（使用 chatId 作为唯一标识）
  List<Conversation> _deduplicateConversations(
    List<Conversation> conversations,
  ) {
    Map<String, Conversation> uniqueMap = {};

    for (var conversation in conversations) {
      // ✅ 只使用 chatId 作为唯一标识
      if (conversation.chatId == null || conversation.chatId!.isEmpty) {
        warning(
          '⚠️ 会话缺少 chatId，跳过: ${conversation.targetUserName ?? conversation.userId}',
        );
        continue;
      }

      String chatId = conversation.chatId!;

      // 如果已经存在相同 chatId，选择最新的会话（根据时间戳）
      if (uniqueMap.containsKey(chatId)) {
        var existing = uniqueMap[chatId]!;
        // 比较时间戳，保留最新的
        if (conversation.lastMsgTime != null && existing.lastMsgTime != null) {
          if (conversation.lastMsgTime! > existing.lastMsgTime!) {
            uniqueMap[chatId] = conversation;
            info('🔄 替换旧会话: $chatId (时间更新)');
          }
        }
      } else {
        uniqueMap[chatId] = conversation;
      }
    }

    return uniqueMap.values.toList();
  }

  /// 智能合并本地和服务器的会话列表
  /// 注意：服务器返回的lastMessage只包含接收的消息，不包含用户发送的消息
  /// 因此需要智能合并，保留最新的消息显示
  List<Conversation> _mergeConversations(
    List<Conversation> localList,
    List<Conversation> serverList,
  ) {
    Map<String, Conversation> mergedMap = {};

    // 先将服务器列表加入Map（服务器数据是接收消息的权威来源）
    for (var conversation in serverList) {
      if (conversation.chatId != null && conversation.chatId!.isNotEmpty) {
        mergedMap[conversation.chatId!] = conversation;
      }
    }

    // 再处理本地列表（本地可能包含用户刚发送的消息）
    for (var local in localList) {
      if (local.chatId == null || local.chatId!.isEmpty) {
        continue;
      }

      String chatId = local.chatId!;

      // 如果服务器也有该会话
      if (mergedMap.containsKey(chatId)) {
        var server = mergedMap[chatId]!;

        // 比较本地和服务器的最后消息时间
        if (local.lastMsgTime != null && server.lastMsgTime != null) {
          // ✅ 关键逻辑：本地的消息比服务器新，说明是用户刚发送的消息
          // 服务器只返回接收的消息，所以本地更新时应该保留本地数据
          if (local.lastMsgTime! > server.lastMsgTime!) {
            // PP-146：消息体取本地，身份字段（targetUserId/昵称/头像/群名）保留服务端。
            // 原实现整体替换 local，冲掉服务端下发的 targetUserId，
            // 使补全函数 userIds 为空而整体跳过 → 单聊昵称头像空白。
            mergedMap[chatId] = mergeLocalNewerConversation(
              server: server,
              local: local,
            );
            info(
              '💾 保留本地会话（用户刚发送）: $chatId, 本地时间=${local.lastMsgTime}, 服务器时间=${server.lastMsgTime}',
            );
          } else if (local.lastMsgTime! < server.lastMsgTime!) {
            // 服务器有更新的接收消息，使用服务器数据
            // 但如果用户已在本地清零了未读数（刚读了消息），保留本地清零
            if (local.unreadCount == 0 && server.unreadCount > 0) {
              mergedMap[chatId] = mergeConversationWithLocalSettings(
                server: server.copyWith(unreadCount: 0),
                local: local,
              );
              info(
                '📥 服务器有新消息，但保留本地清零: $chatId, 服务器未读=${server.unreadCount}→0',
              );
            } else {
              mergedMap[chatId] = mergeConversationWithLocalSettings(
                server: server,
                local: local,
              );
              info(
                '📥 使用服务器会话（有新接收消息）: $chatId, 服务器时间=${server.lastMsgTime}, 本地时间=${local.lastMsgTime}',
              );
            }
          } else {
            // 时间戳相同，优先使用服务器数据（服务器是权威数据源）
            // 但如果用户已在本地清零了未读数（进入聊天页阅读了消息），
            // 服务端可能因ACK未及时处理而返回过期的未读数，此时应保留本地清零
            if (local.unreadCount == 0 && server.unreadCount > 0) {
              mergedMap[chatId] = mergeConversationWithLocalSettings(
                server: server.copyWith(unreadCount: 0),
                local: local,
              );
              info('📥 时间戳相同，保留本地清零: $chatId, 服务器未读=${server.unreadCount}→0');
            } else {
              mergedMap[chatId] = mergeConversationWithLocalSettings(
                server: server,
                local: local,
              );
              info('📥 时间戳相同，使用服务器会话: $chatId');
            }
          }
        } else {
          // 如果没有时间戳，默认使用服务器的
          mergedMap[chatId] = mergeConversationWithLocalSettings(
            server: server,
            local: local,
          );
        }
      } else {
        // 服务器没有该会话，但本地有（可能是刚发起的新会话）
        mergedMap[chatId] = local;
        info('💾 保留本地新会话: $chatId');
      }
    }

    // 走查反馈：服务端行昵称是「暂时用ID」占位（批量昵称接口偶发失败时
    // 直通），用本地落盘的真名/头像补位——不让真名被裸 ID 打回
    final localNamed = <String, Conversation>{
      for (final l in localList)
        if (l.chatId != null && !isBareConversationName(l)) l.chatId!: l,
    };
    for (final entry in mergedMap.entries) {
      final local = localNamed[entry.key];
      if (local != null && isBareConversationName(entry.value)) {
        mergedMap[entry.key] = entry.value.copyWith(
          targetUserName: local.targetUserName,
          targetUserAvatar: local.targetUserAvatar,
        );
      }
    }

    // 按最后消息时间倒序排序（单位归一：本地秒 vs 服务端毫秒）
    var result = mergedMap.values.toList();
    result.sort((a, b) {
      final at = normalizedLastMsgMillis(a.lastMsgTime);
      final bt = normalizedLastMsgMillis(b.lastMsgTime);
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return bt.compareTo(at);
    });

    return result;
  }

  /// 刷新会话列表
  Future<void> refreshConversations() async {
    await loadConversations();
  }

  void onConversationsUpdate(List<Conversation> data) {
    conversationList.assignAll(data);
  }

  void onConversationUpdate(Conversation data) {
    // ✅ 修复重复会话问题：只使用 chatId 匹配
    if (data.chatId == null || data.chatId!.isEmpty) {
      warning('⚠️ 会话更新缺少 chatId，忽略更新');
      return;
    }

    int index = conversationList.indexWhere(
      (element) => element.chatId == data.chatId,
    );

    if (index != -1) {
      // ✅ 更新现有会话，累加未读数并保留已有的用户信息（避免覆盖缓存的头像和昵称）
      Conversation existingConversation = conversationList[index];
      conversationList[index] = existingConversation.copyWith(
        lastMessage: data.lastMessage,
        timestamp: data.timestamp,
        unreadCount: existingConversation.unreadCount + data.unreadCount,
        lastMsgFormat: data.lastMsgFormat,
        lastMsgId: data.lastMsgId,
        lastMsgTime: data.lastMsgTime,
        lastMessageSenderName: data.lastMessageSenderName,
        // CH7W-069：置位只增不减（清除只走真读点），push 携带 atMe 即时亮红
        atMeFlag: existingConversation.atMeFlag || data.atMeFlag,
      );
      info(
        '✅ 更新会话: ${existingConversation.targetUserName ?? existingConversation.targetUserId} (chatId: ${data.chatId}), 未读数: ${existingConversation.unreadCount} + ${data.unreadCount} = ${conversationList[index].unreadCount}',
      );
      // ✅ 同步未读数到SDK数据库，确保导航栏badge数据源一致
      _syncUnreadCountToDb(data.chatId!, conversationList[index].unreadCount);
    } else {
      // 幽灵会话拦截：历史增量同步可能产生 fromUserId 为空的消息，
      // 构造出无目标的会话（显示「未知用户」且点开报缺少目标信息），不入列表
      if (!hasOpenableTarget(data)) {
        warning('⚠️ 忽略无目标的幽灵会话: chatId=${data.chatId}');
        return;
      }
      // 添加新会话
      conversationList.add(data);
      info(
        '➕ 添加新会话: ${data.targetUserName ?? data.targetUserId} (chatId: ${data.chatId})',
      );
      // 走查8轮：push 构造的会话缺昵称/群名/头像（要下拉刷新才有）——
      // 入列表后异步补全（c2c 批量用户信息；群 getGroupInfo + 成员头像）
      _enrichConversationInBackground(data);
      // ✅ 新会话也同步未读数到SDK数据库
      if (data.unreadCount > 0) {
        _syncUnreadCountToDb(data.chatId!, data.unreadCount);
      }
    }

    // ✅ 收到新消息后重新排序，确保最新消息的会话排在前面
    _sortConversations();
    conversationList.refresh();

    // ✅ 通知 HomeLogic 重新计算底部导航未读数（确保在列表更新之后）
    AppEvent.onConversationListChanged.add(null);
  }

  /// 同步未读数到SDK数据库（确保导航栏badge计算数据源一致）
  void _syncUnreadCountToDb(String chatId, int unreadCount) {
    _imSdkManager.updateConversationUnreadCount(chatId, unreadCount);
  }

  /// CH7W-069：把 SDK DB 里的 atMe 标记映射到内存会话（[有人@我] 数据源；
  /// 失败静默——标记缺失只影响提示显隐，不影响列表功能）
  Future<void> _applyAtMeFlags(List<Conversation> list) async {
    try {
      final rows = await _imSdkManager.getConversations();
      final atMeByChatId = <String, bool>{
        for (final r in rows)
          if (r['chatId'] is String)
            r['chatId'] as String: (r['atMe'] as int? ?? 0) == 1,
      };
      for (var i = 0; i < list.length; i++) {
        final flag = atMeByChatId[list[i].chatId];
        if (flag != null && flag != list[i].atMeFlag) {
          list[i] = list[i].copyWith(atMeFlag: flag);
        }
      }
    } catch (e) {
      info('⚠️ 对齐 [有人@我] 标记失败: $e');
    }
  }

  /// 清零指定会话的未读数（进入聊天框时调用）
  void clearUnreadCount(String chatId) {
    if (chatId.isEmpty) return;

    int index = conversationList.indexWhere(
      (element) => element.chatId == chatId,
    );

    if (index != -1) {
      conversationList[index] = conversationList[index].copyWith(
        unreadCount: 0,
        atMeFlag: false, // CH7W-069：进入会话/标已读同时清 [有人@我]
      );
      conversationList.refresh();
      info('🔄 清零会话未读数: $chatId');
    }
  }

  /// 标为已读（长按菜单，CH7W-031）：清零列表未读数 + SDK 本地 DB 同步 +
  /// 通知 HomeLogic 重算导航 badge；行为与进入聊天页清零一致
  void markAsRead(Conversation conversation) {
    final chatId = conversation.chatId;
    if (chatId == null || chatId.isEmpty) return;
    clearUnreadCount(chatId);
    // 调用SDK持久化未读数（本地DB，导航badge数据源一致）
    _imSdkManager.updateConversationUnreadCount(chatId, 0);
    // CH7W-069：长按标已读 = 真读掉，[有人@我] 一并清除
    _imSdkManager.clearAtMeFlag(chatId);
    // 通知 HomeLogic 重算底部导航未读总数
    AppEvent.onConversationListChanged.add(null);
    OkToast.showToast('已标为已读', showIcon: false);
  }

  /// 跳转到搜索用户页面（添加好友）
  void goToAddFriend() {
    Get.toNamed(RouterName.userSearch);
  }

  /// 打开群聊信息页面
  void openGroupInfo(Conversation conversation) {
    if (conversation.chatType != 2 || conversation.groupId == null) {
      Get.snackbar('错误', '不是有效的群聊');
      return;
    }
    Get.toNamed(RouterName.groupInfo, arguments: conversation);
  }

  /// 创建群聊
  void createGroupChat() {
    Get.toNamed(RouterName.groupCreate);
  }

  /// 扫一扫
  void scanQRCode() {
    Get.toNamed(RouterName.scan);
  }

  /// 打开聊天界面
  void openChat(Conversation conversation) {
    info('🚀 准备打开聊天界面: ${conversation.targetUserName}');

    // 检查必要参数
    if (conversation.targetUserId == null && conversation.groupId == null) {
      Get.snackbar('错误', '无法打开聊天，缺少目标信息');
      return;
    }
    if (conversation.targetUserId != null &&
        conversation.targetUserId!.isEmpty) {
      Get.snackbar('错误', '无法打开聊天，缺少目标用户信息');
      return;
    }

    // 跳转到聊天界面，并传递会话参数
    Get.toNamed(RouterName.chat, arguments: conversation);
  }

  // ==================== 置顶/免打扰 ====================

  /// 切换置顶状态
  void togglePin(Conversation conversation) {
    if (conversation.chatId == null) return;

    final index = conversationList.indexWhere(
      (c) => c.chatId == conversation.chatId,
    );
    if (index == -1) return;

    final isPinned = !conversation.isPinned;
    conversationList[index] = conversationList[index].copyWith(
      isPinned: isPinned,
    );

    // 重新排序：置顶的排前面
    _sortConversations();
    conversationList.refresh();

    info('${isPinned ? '📌 置顶' : '📌 取消置顶'}会话: ${conversation.targetUserName}');
    // 照稿：操作结果 toast（全局黑底轻反馈）
    OkToast.showToast(isPinned ? '已置顶' : '已取消置顶', showIcon: false);

    // 调用SDK持久化置顶状态（本地DB + 服务端同步）
    _imSdkManager.pinConversation(conversation.chatId!, isPinned);
  }

  /// 切换免打扰状态
  void toggleMute(Conversation conversation) {
    if (conversation.chatId == null) return;

    final index = conversationList.indexWhere(
      (c) => c.chatId == conversation.chatId,
    );
    if (index == -1) return;

    final isMuted = !conversation.isMuted;
    conversationList[index] = conversationList[index].copyWith(
      isMuted: isMuted,
    );
    conversationList.refresh();

    info(
      '${isMuted ? '🔇 免打扰' : '🔔 关闭免打扰'}会话: ${conversation.targetUserName}',
    );
    OkToast.showToast(isMuted ? '已开启免打扰' : '已关闭免打扰', showIcon: false);

    // 调用SDK持久化免打扰状态（本地DB + 服务端同步）
    _imSdkManager.muteConversation(conversation.chatId!, isMuted);
  }

  /// 删除会话（服务端持久化 + 本地移除），返回是否成功。
  ///
  /// 先调服务端 POST /api/chat/delete 清空 Redis 会话列表元数据，
  /// 成功后才本地移除；失败则保留会话并提示，避免“本地删了重进又出现”。
  /// 撤销语义（Snackbar 撤销）由视图配合 [restoreConversation] 实现。
  Future<bool> deleteConversation(Conversation conversation) async {
    final chatId = conversation.chatId;
    if (chatId == null) return false;

    info('🗑️ 删除会话: ${conversation.targetUserName}');

    final ok = await UserApi.deleteConversation(chatId: chatId);
    if (!ok) {
      Get.snackbar(
        '提示',
        '删除失败，请稍后重试',
        snackPosition: SnackPosition.TOP,
        duration: const Duration(seconds: 1),
      );
      return false;
    }

    conversationList.removeWhere((c) => c.chatId == chatId);
    conversationList.refresh();
    return true;
  }

  /// 撤销删除：按原下标把会话插回列表（视图 Snackbar「撤销」调用）。
  /// 幂等：若同 chatId 已存在（如撤销后服务端删除失败再回滚），跳过避免重复插入。
  void restoreConversation(Conversation conversation, int index) {
    if (conversationList.any((c) => c.chatId == conversation.chatId)) {
      info('↩️ 撤销删除会话跳过（已存在）: ${conversation.targetUserName}');
      return;
    }
    final insertAt = index.clamp(0, conversationList.length).toInt();
    conversationList.insert(insertAt, conversation);
    conversationList.refresh();
    info('↩️ 撤销删除会话: ${conversation.targetUserName}');
  }

  /// 供群信息页等外部页面同步本会话的免打扰/置顶状态（本地即时生效）。
  ///
  /// 背景：群信息页的开关直接调 SDK 落库，但会话列表的 isMuted/isPinned
  /// 不同步的话，弹窗判定/置顶排序仍读旧值（“开了没生效”）。这里统一
  /// 更新列表并重排，保证两个入口（列表长按 / 群信息页开关）行为一致。
  void applyLocalConversationSettings(
    String chatId, {
    bool? isMuted,
    bool? isPinned,
  }) {
    final index = conversationList.indexWhere((c) => c.chatId == chatId);
    if (index == -1) return;
    final current = conversationList[index];
    conversationList[index] = current.copyWith(
      isMuted: isMuted ?? current.isMuted,
      isPinned: isPinned ?? current.isPinned,
    );
    _sortConversations();
    conversationList.refresh();
    info(
      '✅ 会话设置已同步到列表: chatId=$chatId, muted=${isMuted ?? current.isMuted}, pinned=${isPinned ?? current.isPinned}',
    );
  }

  /// 排序会话列表（置顶在前，然后按时间倒序）
  void _sortConversations() {
    conversationList.sort((a, b) {
      // 置顶优先
      if (a.isPinned && !b.isPinned) return -1;
      if (!a.isPinned && b.isPinned) return 1;
      // 然后按时间排序
      if (a.lastMsgTime == null && b.lastMsgTime == null) return 0;
      if (a.lastMsgTime == null) return 1;
      if (b.lastMsgTime == null) return -1;
      return b.lastMsgTime!.compareTo(a.lastMsgTime!);
    });
  }
}
