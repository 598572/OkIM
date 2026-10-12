import 'dart:async';

import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/config/api_config.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_message_mapper.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// 搜索结果中的消息条目。
///
/// 服务端 `GET /api/message/search` 的 message 元素字段（MessageSearchService
/// convertToMap/convertGroupToMap）：
/// msgId / chatId / fromUserId / toUserId(单聊) / groupId(群聊) /
/// msgFormat(与客户端 MessageType 对齐) / msgStatus /
/// msgCreateTime(Long 毫秒) / msgContent(服务端已脱敏：文本=原文，
/// 图片/语音/视频/文件=[类型] 文件名，其余=[非文本消息])。
class SearchMessageItem {
  final String msgId;
  final String content;
  final String fromUserId;
  final String toUserId; // 群消息服务端不返回 → 空
  final String chatId;
  final String? groupId; // 群消息才有
  final int type; // msgFormat
  final int timestamp; // msgCreateTime 毫秒
  final int status; // msgStatus
  final String? groupName; // 群消息服务端直带（走查8轮：群名不再依赖本地会话）
  final String? fromNickname; // 群消息发送者昵称（服务端直带）
  final String? mediaThumbUrl; // 图片/视频缩略图 URL（走查9轮：非文本消息展示缩略图）
  final String? mediaDuration; // 语音时长秒（走查9轮：搜索结果显示时长）

  SearchMessageItem({
    required this.msgId,
    required this.content,
    required this.fromUserId,
    required this.toUserId,
    required this.chatId,
    this.groupId,
    required this.type,
    required this.timestamp,
    required this.status,
    this.groupName,
    this.fromNickname,
    this.mediaThumbUrl,
    this.mediaDuration,
  });

  factory SearchMessageItem.fromJson(Map<String, dynamic> json) {
    return SearchMessageItem(
      msgId: json['msgId']?.toString() ?? '',
      content: json['msgContent']?.toString() ?? '',
      fromUserId: json['fromUserId']?.toString() ?? '',
      toUserId: json['toUserId']?.toString() ?? '',
      chatId: json['chatId']?.toString() ?? '',
      groupId: json['groupId']?.toString(),
      type: (json['msgFormat'] as num?)?.toInt() ?? MessageType.text.code,
      timestamp: (json['msgCreateTime'] as num?)?.toInt() ?? 0,
      status: (json['msgStatus'] as num?)?.toInt() ?? 0,
      groupName: json['groupName']?.toString(),
      fromNickname: json['fromNickname']?.toString(),
      mediaThumbUrl: json['mediaThumbUrl']?.toString(),
      mediaDuration: json['mediaDuration']?.toString(),
    );
  }

  /// 转换为ChatMessage用于在聊天页定位（timestamp 已对齐毫秒）
  ChatMessage toChatMessage() {
    return ChatMessage(
      clientMsgId: '',
      msgId: msgId,
      content: content,
      fromUserId: fromUserId,
      toUserId: toUserId,
      type: type,
      status: MessageStatus.fromCode(status),
      timestamp: DateTime.fromMillisecondsSinceEpoch(timestamp),
      chatId: chatId,
    );
  }
}

/// 按会话分组的搜索结果
class SearchGroupByChat {
  final String chatId;
  final List<SearchMessageItem> messages;
  final int totalCount;

  SearchGroupByChat({
    required this.chatId,
    required this.messages,
    required this.totalCount,
  });
}

/// 搜索结果会话元数据：会话名/头像（chatId 维度）+
/// 群聊发送者昵称/头像（userId 维度）。
/// 群头像从本地会话缓存取（服务端群列表/群信息接口无头像字段）。
typedef SearchMeta = ({
  Map<String, String> chatNames,
  Map<String, String> chatAvatars,
  Map<String, String> senderNames,
  Map<String, String> senderAvatars,
});

/// 搜索结果会话名/发送者名解析（纯流程函数，fetcher 全部注入便于单测）：
/// 1. 本地会话列表命中（按 chatId 精确匹配，含群名/对端昵称/头像）；
/// 2. 群缺失 → fetchGroupNames 批量补齐（群列表 → 群信息单查由调用方兜底）；
/// 3. 用户缺失（c2c 对端 + 群消息发送者）→ fetchUserMeta 批量补齐
///    （fullName 优先，昵称+头像一次返回）。
/// 任一 fetcher 抛错只记 [onError]、不中断其余环节。
Future<SearchMeta> resolveSearchMeta({
  required Iterable<SearchMessageItem> items,
  required String currentUserId,
  required Map<String, Conversation> localChats, // chatId → 本地会话
  required Future<Map<String, String>> Function(List<String> groupIds)
  fetchGroupNames,
  required Future<({Map<String, String> names, Map<String, String> avatars})>
  Function(List<String> userIds) fetchUserMeta,
  void Function(String message)? onError,
}) async {
  final chatIds = items.map((m) => m.chatId).where((c) => c.isNotEmpty).toSet();
  final chatNames = <String, String>{};
  final chatAvatars = <String, String>{};

  // 0) 服务端直带的群名优先（走查8轮：群搜索结果的群名不再依赖本地会话/二次接口）
  for (final m in items) {
    final gname = m.groupName?.trim();
    if (gname != null && gname.isNotEmpty && m.chatId.isNotEmpty) {
      chatNames[m.chatId] = gname;
    }
  }

  // 1) 本地会话命中（群/单聊都有）
  for (final chatId in chatIds) {
    final local = localChats[chatId];
    if (local != null) {
      // 走查8轮：群会话 conversation.name 是兜底值「未知用户」（群聊无
      // targetUserId）——群取 groupName；c2c 的 name 是裸 userId（构造时
      // 兜底），必须取 enrich 后的 targetUserName，兜底值过滤交给批量接口
      final isGroup = local.groupId != null || local.chatType == 2;
      final raw = isGroup
          ? (local.groupName ?? '')
          : (local.targetUserName ?? local.name);
      final name = raw.trim();
      if (name.isNotEmpty && name != '未知用户' && name != chatId) {
        chatNames[chatId] = name;
      }
      if (local.headImage.isNotEmpty) chatAvatars[chatId] = local.headImage;
    }
  }

  final missingGroups = <String>{};
  final missingUsers = <String>{};
  for (final chatId in chatIds) {
    if (chatNames.containsKey(chatId)) continue;
    final groupId = groupIdFromChatId(chatId);
    if (groupId != null) {
      missingGroups.add(groupId);
    } else {
      // c2c：chatId 双侧排除自己 → 对端
      final sides = c2cUserIdsFromChatId(chatId);
      final peer = sides?.firstWhere(
        (s) => s != currentUserId,
        orElse: () => '',
      );
      if (peer != null && peer.isNotEmpty) missingUsers.add(peer);
    }
  }

  // 2) 群名批量补齐
  if (missingGroups.isNotEmpty) {
    try {
      final names = await fetchGroupNames(missingGroups.toList());
      for (final entry in names.entries) {
        // groupId → chatId（`100-2-{groupId}`）
        final chatId = '100-2-${entry.key}';
        if (!chatNames.containsKey(chatId) && entry.value.isNotEmpty) {
          chatNames[chatId] = entry.value;
        }
      }
    } catch (e) {
      onError?.call('搜索会话群名补齐失败: $e');
    }
  }

  // 3) 用户补齐：c2c 对端 + 群聊发送者
  final senders = items.map((m) => m.fromUserId).where((u) => u.isNotEmpty);
  missingUsers.addAll(senders);

  final senderNames = <String, String>{};
  final senderAvatars = <String, String>{};
  if (missingUsers.isNotEmpty) {
    try {
      final meta = await fetchUserMeta(missingUsers.toList());
      senderNames.addAll(meta.names);
      senderAvatars.addAll(meta.avatars);
    } catch (e) {
      onError?.call('搜索会话用户信息补齐失败: $e');
    }
    // c2c 对端名字即会话名（chatId → 对端 userId 映射）
    for (final chatId in chatIds) {
      if (chatNames.containsKey(chatId)) continue;
      final groupId = groupIdFromChatId(chatId);
      if (groupId != null) continue;
      final sides = c2cUserIdsFromChatId(chatId);
      final peer = sides?.firstWhere(
        (s) => s != currentUserId,
        orElse: () => '',
      );
      if (peer == null || peer.isEmpty) continue;
      final name = senderNames[peer];
      if (name != null && name.isNotEmpty) chatNames[chatId] = name;
      final avatar = senderAvatars[peer];
      if (avatar != null && avatar.isNotEmpty) chatAvatars[chatId] = avatar;
    }
  }

  return (
    chatNames: chatNames,
    chatAvatars: chatAvatars,
    senderNames: senderNames,
    senderAvatars: senderAvatars,
  );
}

class GlobalSearchLogic extends GetxController {
  /// 搜索请求执行器。默认走 [UserApi.searchMessages]（静态方法无注入点）；
  /// 单测注入 fake 编排成功/失败/挂起，不触碰真实网络。
  final Future<Map<String, dynamic>?> Function({
    required String keyword,
    required int page,
    required int size,
  }) _searchMessages;

  GlobalSearchLogic({
    Future<Map<String, dynamic>?> Function({
      required String keyword,
      required int page,
      required int size,
    })? searchMessages,
  }) : _searchMessages = searchMessages ?? UserApi.searchMessages;

  /// 搜索关键词
  final keyword = ''.obs;

  /// 是否正在搜索
  final isSearching = false.obs;

  /// 搜索失败标志（走查9轮：网络异常 ≠ 未找到）
  final RxBool searchFailed = false.obs;

  /// 搜索结果（按会话分组）
  final RxList<SearchGroupByChat> searchGroups = <SearchGroupByChat>[].obs;

  /// 会话名（chatId → 名称，本地会话缓存/群列表/批量用户解析）
  final RxMap<String, String> chatNames = <String, String>{}.obs;

  /// 会话头像（chatId → 头像 URL）
  final RxMap<String, String> chatAvatars = <String, String>{}.obs;

  /// 群聊发送者昵称（userId → 名称）
  final RxMap<String, String> senderNames = <String, String>{}.obs;

  /// 群聊发送者头像（userId → 头像 URL）
  final RxMap<String, String> senderAvatars = <String, String>{}.obs;

  /// 当前页码
  int _currentPage = 1;

  /// 搜索代次（PP-087）：**换词**时自增，在途的旧词请求据此作废。
  int _generation = 0;

  /// 当前在跑的请求属于哪一代（-1 = 无）。
  int _searchingGeneration = -1;

  /// 是否还有更多数据
  final hasMore = false.obs;

  /// 总匹配数
  final totalResults = 0.obs;

  /// 当前登录 12 位 userId：AppData 优先，缺失时退 ApiConfig
  String _currentUserId() {
    final id = Get.find<AppData>().user.value.id;
    if (id.isNotEmpty) return id;
    return ApiConfig.currentUserId ?? '';
  }

  /// 执行全局搜索
  Future<void> search(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      clearSearch();
      return;
    }

    // PP-087：**换词**才作废在途的旧词请求（同一个词重入仍走 isSearching 去重）。
    // 搜索框边输边搜，慢请求返回前改词再搜时，新请求原先会被 isSearching 守卫
    // 整个吞掉（一次都不发），旧词响应却在之后 assignAll → 输入框新词、列表旧结果。
    if (this.keyword.value != trimmed) _generation++;
    this.keyword.value = trimmed;
    _currentPage = 1;

    // CH7W-007：新搜索立即清空旧结果与旧失败态——断网搜新词时，
    // 不再残留上一词的旧列表，失败态可正常呈现
    searchGroups.clear();
    searchFailed.value = false;

    await _doSearch(isLoadMore: false);
  }

  /// 加载更多
  Future<void> loadMore() async {
    if (isSearching.value || !hasMore.value) return;
    _currentPage++;
    await _doSearch(isLoadMore: true);
  }

  /// 实际执行搜索请求
  Future<void> _doSearch({required bool isLoadMore}) async {
    final generation = _generation;
    // 只有**同一代次内**的重入才拦（loadMore 重复触发 / 同词重复搜索）；
    // 换过词的新代次必须放行，否则新词一个请求都发不出去（PP-087）。
    if (isSearching.value && _searchingGeneration == generation) return;
    _searchingGeneration = generation;
    isSearching.value = true;

    try {
      final result = await _searchMessages(
        keyword: keyword.value,
        page: _currentPage,
        size: 20,
      );

      // PP-087：换词后这批响应属于旧关键词，整体丢弃
      // （不落盘、不动失败态/计数/高亮）
      if (generation != _generation) return;

      // NP-01（真机复现后定位的真根因）：null = **请求失败**，不是空结果。
      // `UserApi.searchMessages` 把所有异常吞掉返回 null（user_api.dart:1070），
      // 永远不会走到下面的 catch —— 那段 catch 是死代码。若不在此处置失败标记，
      // 断网时既不显示失败态、又会被下一行把 searchFailed 清成 false，
      // UI 落到「未找到相关消息」（device/08、09 实锤）。
      if (result == null) {
        searchFailed.value = true;
        return;
      }

      // CH7W-008：请求成功（含空结果）即清除失败标志——
      // 断网失败后恢复网络搜新词，不再残留「搜索失败」，正确显示「未找到」
      searchFailed.value = false;

      if (result != null) {
        final total = result['total'] ?? 0;
        final messagesList = result['messages'] as List<dynamic>? ?? [];

        totalResults.value = total;
        hasMore.value = result['hasMore'] ?? false;

        // 解析消息列表
        final items = messagesList
            .map((m) => SearchMessageItem.fromJson(m as Map<String, dynamic>))
            .toList();

        if (!isLoadMore) {
          // 按chatId分组
          final grouped = _groupByChatId(items);
          searchGroups.assignAll(grouped);
          chatNames.clear();
          chatAvatars.clear();
          senderNames.clear();
          senderAvatars.clear();
          _resolveChatMeta(items);
        } else {
          // 追加到现有分组
          final newGroups = _groupByChatId(items);
          for (final newGroup in newGroups) {
            final existingIndex = searchGroups.indexWhere(
              (g) => g.chatId == newGroup.chatId,
            );
            if (existingIndex >= 0) {
              searchGroups[existingIndex] = SearchGroupByChat(
                chatId: newGroup.chatId,
                messages: [
                  ...searchGroups[existingIndex].messages,
                  ...newGroup.messages,
                ],
                totalCount:
                    searchGroups[existingIndex].totalCount +
                    newGroup.totalCount,
              );
            } else {
              searchGroups.add(newGroup);
              _resolveChatMeta(newGroup.messages);
            }
          }
        }

        info('✅ 搜索完成: ${items.length}条消息, ${searchGroups.length}个会话分组');
      }
    } catch (e, s) {
      if (generation != _generation) return;
      error('❌ 搜索异常: $e', s);
      // 走查9轮：网络异常 ≠ 未找到——置错误标志，UI 区分失败态
      searchFailed.value = true;
    } finally {
      // 过期请求不得关掉新代次的 searching 态
      if (generation == _generation) isSearching.value = false;
    }
  }

  /// 解析会话名/头像/发送者昵称（异步补全，UI 用 Obx 订阅）
  Future<void> _resolveChatMeta(List<SearchMessageItem> items) async {
    try {
      final local = <String, Conversation>{};
      if (Get.isRegistered<ConversationLogic>()) {
        for (final c in Get.find<ConversationLogic>().conversationList) {
          if (c.chatId != null && c.chatId!.isNotEmpty) {
            local[c.chatId!] = c;
          }
        }
      }
      final result = await resolveSearchMeta(
        items: items,
        currentUserId: _currentUserId(),
        localChats: local,
        fetchGroupNames: (groupIds) async {
          final names = <String, String>{};
          final groups = await UserApi.getGroupList();
          final byId = {
            for (final g in groups) g['groupId']?.toString(): g['groupName']?.toString(),
          };
          for (final gid in groupIds) {
            final name = byId[gid];
            if (name != null && name.isNotEmpty) {
              names[gid] = name;
            } else {
              // 群列表未命中再单查（进过但已退的群不在列表）
              final g = await UserApi.getGroupInfo(groupId: gid);
              final gname = g?['groupName']?.toString();
              if (gname != null && gname.isNotEmpty) names[gid] = gname;
            }
          }
          return names;
        },
        fetchUserMeta: (userIds) async {
          final users = await UserApi.batchGetUserInfo(userIds);
          return (
            names: {
              for (final u in users)
                if ((u.userFullName ?? u.userName).isNotEmpty)
                  u.userId: u.userFullName ?? u.userName,
            },
            avatars: {
              for (final u in users)
                if (u.headImage != null && u.headImage!.isNotEmpty)
                  u.userId: u.headImage!,
            },
          );
        },
        onError: (msg) => error('搜索会话元数据: $msg'),
      );
      chatNames.addAll(result.chatNames);
      chatAvatars.addAll(result.chatAvatars);
      senderNames.addAll(result.senderNames);
      senderAvatars.addAll(result.senderAvatars);
    } catch (e, s) {
      error('❌ 搜索会话元数据解析异常: $e', s);
    }
  }

  /// 会话显示名（chatId 维度）：解析值 → 本地兜底 → ID 前 8 位
  String chatDisplayName(SearchGroupByChat group) {
    final name = chatNames[group.chatId];
    if (name != null && name.isNotEmpty) return name;
    return '会话 ${_shortChatId(group.chatId)}';
  }

  /// 消息行发送者显示名：群聊=发送者昵称；c2c=自己/对端
  String senderDisplayName(SearchMessageItem item) {
    final me = _currentUserId();
    if (item.fromUserId == me) return '我';
    // 服务端直带的发送者昵称优先（群消息）
    final serverNick = item.fromNickname?.trim();
    if (serverNick != null && serverNick.isNotEmpty) return serverNick;
    final name = senderNames[item.fromUserId];
    if (name != null && name.isNotEmpty) return name;
    final chatName = chatNames[item.chatId];
    if (chatName != null && chatName.isNotEmpty) return chatName;
    return item.fromUserId.isEmpty ? '群成员' : item.fromUserId;
  }

  /// 行首来源标签（走查8轮：群聊=「群名 · 发送者」双信息，c2c=发送者）
  String sourceLabel(SearchMessageItem item) {
    final sender = senderDisplayName(item);
    final isGroup = item.groupId != null ||
        groupIdFromChatId(item.chatId) != null;
    if (!isGroup) return sender;
    final chatName = chatNames[item.chatId];
    if (chatName == null || chatName.isEmpty) return sender;
    return '$chatName · $sender';
  }

  /// 消息行头像：群聊=发送者头像；c2c=对端（会话）头像；空则字母兜底
  String? senderAvatar(SearchMessageItem item) {
    final me = _currentUserId();
    if (item.fromUserId != me) {
      final avatar = senderAvatars[item.fromUserId];
      if (avatar != null && avatar.isNotEmpty) return avatar;
    }
    return chatAvatars[item.chatId];
  }

  static String _shortChatId(String chatId) {
    return chatId.length > 8 ? chatId.substring(0, 8) : chatId;
  }

  /// 跳到搜索结果所在聊天：群聊按群构造（chatType 2 + groupId），
  /// c2c 用对端 userId；均带 jumpToMsgId + jumpToMessageRecord 供
  /// 聊天页定位高亮（收藏跳转同款范式，见 favorite_list_view）
  void goToChat(SearchGroupByChat group, SearchMessageItem item) {
    final me = _currentUserId();
    final chatName = chatNames[group.chatId] ?? '';
    final chatAvatar = chatAvatars[group.chatId] ?? '';
    final groupId = groupIdFromChatId(group.chatId);
    if (groupId != null) {
      Get.toNamed(
        RouterName.chat,
        // 跳转契约必须传 Conversation 对象：ChatLogic.onInit 强转
        // Get.arguments as Conversation，传 Map 必崩
        arguments: Conversation(
          name: chatName.isNotEmpty ? chatName : '群聊',
          headImage: chatAvatar,
          lastMessage: '',
          timestamp: '',
          userId: me,
          unreadCount: 0,
          chatType: 2,
          groupId: groupId,
          groupName: chatName.isNotEmpty ? chatName : groupId,
        )
          ..jumpToMsgId = item.msgId
          ..jumpToMessageRecord = item.toChatMessage(),
      );
      return;
    }
    final peer = item.fromUserId == me ? item.toUserId : item.fromUserId;
    if (peer.isEmpty) {
      OkToast.showToast('找不到会话'.tr, err: true);
      return;
    }
    Get.toNamed(
      RouterName.chat,
      arguments: Conversation(
        name: chatName.isNotEmpty ? chatName : peer,
        headImage: chatAvatar,
        lastMessage: '',
        timestamp: '',
        userId: me,
        unreadCount: 0,
        chatType: 1,
        targetUserId: peer,
        targetUserName: chatName.isNotEmpty ? chatName : peer,
        targetUserAvatar: chatAvatar,
      )
        ..jumpToMsgId = item.msgId
        ..jumpToMessageRecord = item.toChatMessage(),
    );
  }

  /// 按chatId分组消息
  List<SearchGroupByChat> _groupByChatId(List<SearchMessageItem> items) {
    final Map<String, List<SearchMessageItem>> groupMap = {};
    for (final item in items) {
      groupMap.putIfAbsent(item.chatId, () => []).add(item);
    }

    return groupMap.entries.map((entry) {
      return SearchGroupByChat(
        chatId: entry.key,
        messages: entry.value,
        totalCount: entry.value.length,
      );
    }).toList();
  }

  /// 清空搜索
  void clearSearch() {
    keyword.value = '';
    searchFailed.value = false;
    searchGroups.clear();
    chatNames.clear();
    chatAvatars.clear();
    senderNames.clear();
    senderAvatars.clear();
    totalResults.value = 0;
    hasMore.value = false;
    _currentPage = 1;
  }

  /// 防抖搜索（延迟500ms执行）
  /// 走查9轮：原每次输入新开 Future.delayed 且不取消，连续输入累积定时器——
  /// 改为可取消 Timer
  Timer? _debounce;
  void debounceSearch(String input) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      search(input.trim());
    });
  }

  /// 复核1-P1：页面销毁必须取消防抖 Timer——否则 pop 后 500ms 回调访问
  /// 已销毁 controller（对齐 chat_logic onClose 先例）
  @override
  void onClose() {
    _debounce?.cancel();
    _debounce = null;
    super.onClose();
  }
}
