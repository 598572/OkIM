import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/config/api_config.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_message_mapper.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

/// 取消收藏后的本地分页偏移修正（PP-089，纯函数便于钉测）。
///
/// 收藏分页是 offset 分页（SDK `getFavoriteMessages`：
/// `WHERE isFavorite = 1 ORDER BY timestamp DESC LIMIT ? OFFSET ?`）。
/// [offset] 已按「上一页实际取到几条」累加；用户在**已加载窗口内**取消一条收藏后，
/// 该行离开结果集 → 其后所有行整体前移一位 → 不回退就会让下一页的 OFFSET
/// 正好跳过一条收藏（静默漏数据，要重进收藏页才恢复）。
int offsetAfterUnfavorite(int offset) => offset > 0 ? offset - 1 : 0;

/// 收藏列表控制器
class FavoriteListController extends GetxController {
  /// CH7W-025：取消收藏接口可注入（widget/unit test 模拟服务端失败，
  /// 生产默认走 UserApi.removeFavorite）
  final Future<bool> Function({required String msgId}) _removeFavoriteApi;

  FavoriteListController({
    Future<bool> Function({required String msgId})? removeFavoriteApi,
  }) : _removeFavoriteApi = removeFavoriteApi ?? UserApi.removeFavorite;

  final IMSDKManager _imSdkManager = Get.find<IMSDKManager>();

  /// 收藏的消息列表
  final RxList<ChatMessage> favoriteMessages = <ChatMessage>[].obs;

  /// 是否正在加载
  final RxBool isLoading = false.obs;

  /// 加载失败标志（走查9轮：失败 ≠ 空列表）
  final RxBool failed = false.obs;

  /// 是否还有更多数据
  final RxBool hasMore = true.obs;

  /// 服务端分页游标（上一页最后一条记录ID）
  int? _lastId;

  /// 收藏来源显示名（sourceKey → 昵称）：本地会话列表命中或批量用户接口补齐
  final RxMap<String, String> sourceNames = <String, String>{}.obs;

  /// 当前偏移量（本地数据库分页）
  int _offset = 0;
  static const int _pageSize = 50;

  @override
  void onInit() {
    super.onInit();
    // 首次加载由页面 initState 显式触发（controller 可能被 GetX 复用，
    // onInit 不保证进页必跑；进页/下拉刷新都走 loadFavorites）
  }

  /// 加载收藏列表（首次加载或刷新）
  /// 优先从本地数据库加载，同时尝试从服务端同步
  Future<void> loadFavorites() async {
    try {
      isLoading.value = true;
      failed.value = false;
      _offset = 0;
      _lastId = null;

      // 从本地数据库加载
      final messages = await _imSdkManager.getFavoriteMessages(
        limit: _pageSize,
        offset: 0,
      );
      favoriteMessages.assignAll(messages);
      hasMore.value = messages.length >= _pageSize;
      _offset = messages.length;

      // 服务端同步（await：同步完合并出最终列表后统一解析来源名，
      // 消除原先本地/服务端两次 fire-and-forget 解析的竞态）
      await _syncFromServer();
      await _resolveSourceNames();
    } catch (e, s) {
      error('加载收藏列表失败: $e', s);
      failed.value = true;
      Get.snackbar('错误'.tr, '加载收藏列表失败'.tr, snackPosition: SnackPosition.TOP);
    } finally {
      isLoading.value = false;
    }
  }

  /// 从服务端同步收藏列表
  Future<void> _syncFromServer() async {
    try {
      final result = await UserApi.getFavorites(pageSize: _pageSize);
      if (result != null) {
        final serverMessages =
            (result['list'] as List<dynamic>? ?? [])
                .whereType<Map<String, dynamic>>()
                .map(favoriteServerRecordToChatMessage)
                .toList();
        // 本地 + 服务端按 msgId 去重合并（服务端优先且顺序在前）
        favoriteMessages.assignAll(
          mergeFavoriteMessages(
            local: favoriteMessages.toList(),
            server: serverMessages,
          ),
        );
        hasMore.value = result['hasMore'] == true;
        if (result['lastId'] != null) {
          _lastId = result['lastId'] as int?;
        }
      }
    } catch (e, s) {
      // 服务端同步失败不影响本地展示，但留 error 日志（release 可见）
      error('收藏列表服务端同步失败: $e', s);
    }
  }

  /// 来源名解析中（true 时 UI 对未命中 key 显示「…」占位而非 ID 截断）
  final RxBool isResolvingSources = false.obs;

  /// 当前登录 12 位 userId：AppData 优先，缺失时退 ApiConfig（登录态
  /// 恢复时序下 AppData 尚未回填的场景），避免 me 为空把 key 算成自己。
  String _currentUserId() {
    final id = Get.find<AppData>().user.value.id;
    if (id.isNotEmpty) return id;
    return ApiConfig.currentUserId ?? '';
  }

  /// 收藏「来自 xxx」显示名：优先 sourceNames（本地会话列表 + 批量用户接口
  /// 解析出的会话对端昵称/群名——「来自」语义是来源会话，不是发送者）；
  /// 解析进行中且尚未命中的 key 显示「…」占位（不闪 ID 截断）；
  /// 解析结束后未命中再退 fromNickname（群历史携带的发送者昵称）；
  /// 仍缺则 ID 前 6 位兜底（12 位业务 ID 不友好，review 实锤）。
  String displayNameOf(ChatMessage message) {
    final key = favoriteSourceKey(message, _currentUserId());
    final resolved = sourceNames[key];
    if (resolved != null && resolved.isNotEmpty) return resolved;
    if (isResolvingSources.value && key.isNotEmpty) return '…';
    final nickname = message.fromNickname;
    if (nickname != null && nickname.isNotEmpty) return nickname;
    return favoriteSourceFallback(key);
  }

  /// 解析收藏来源昵称：本地会话列表（群名/对端昵称）→ 群列表 → 群信息
  /// 单查 → 批量用户接口。整体 try/catch + error 日志（release 可见），
  /// 不再静默吞噬；每次调用完整重跑一遍（确定性，进页/刷新都会触发）。
  Future<void> _resolveSourceNames() async {
    if (favoriteMessages.isEmpty) return;
    // 诊断日志：逐条打收藏来源字段（真机定位「来自未知用户」根因用）
    for (final m in favoriteMessages) {
      info('[Fav] 收藏行: msgId=${m.msgId}, chatId=${m.chatId}, '
          'from=${m.fromUserId}, to=${m.toUserId}, '
          'fromNickname=${m.fromNickname}, key=${favoriteSourceKey(m, _currentUserId())}');
    }
    isResolvingSources.value = true;
    try {
      final local = <String, String>{};
      if (Get.isRegistered<ConversationLogic>()) {
        local.addAll(
          favoriteLocalConversationNames(
            Get.find<ConversationLogic>().conversationList,
          ),
        );
      }
      final result = await resolveFavoriteSourceNames(
        messages: favoriteMessages.toList(),
        currentUserId: _currentUserId(),
        localNames: local,
        fetchUserNames: (userIds) async {
          final names = <String, String>{};
          final users = await UserApi.batchGetUserInfo(userIds);
          for (final u in users) {
            final name = u.userFullName ?? u.userName;
            if (name.isNotEmpty) names[u.userId] = name;
          }
          return names;
        },
        fetchGroupListNames: () async {
          final names = <String, String>{};
          for (final g in await UserApi.getGroupList()) {
            final gid = g['groupId']?.toString();
            final gname = g['groupName']?.toString();
            if (gid != null && gname != null && gname.isNotEmpty) {
              names[gid] = gname;
            }
          }
          return names;
        },
        fetchGroupInfoNames: (groupId) async {
          final names = <String, String>{};
          final g = await UserApi.getGroupInfo(groupId: groupId);
          final gname = g?['groupName']?.toString();
          if (gname != null && gname.isNotEmpty) names[groupId] = gname;
          return names;
        },
        onError: (msg) => error('收藏来源名解析: $msg'),
      );
      sourceNames.assignAll(result.resolved);
      info('[Fav] 来源名解析完成: resolved=${result.resolved}, '
          'unresolved=${result.unresolved.toList()}');
      if (result.unresolved.isNotEmpty) {
        error('收藏来源名解析未命中 keys=${result.unresolved.toList()}');
      }
    } catch (e, s) {
      error('收藏来源名解析异常: $e', s);
    } finally {
      isResolvingSources.value = false;
    }
  }

  /// 加载更多
  Future<void> loadMore() async {
    if (isLoading.value || !hasMore.value) return;
    try {
      isLoading.value = true;
      final messages = await _imSdkManager.getFavoriteMessages(
        limit: _pageSize,
        offset: _offset,
      );
      if (messages.isNotEmpty) {
        favoriteMessages.addAll(messages);
        _offset = _offset + messages.length;
      }
      // 本地已到底 → 用服务端游标翻页（服务端契约字段见 favorite_message_mapper）
      if (messages.length < _pageSize && _lastId != null) {
        final result = await UserApi.getFavorites(
          lastId: _lastId,
          pageSize: _pageSize,
        );
        if (result != null) {
          final serverMessages =
              (result['list'] as List<dynamic>? ?? [])
                  .whereType<Map<String, dynamic>>()
                  .map(favoriteServerRecordToChatMessage)
                  .toList();
          favoriteMessages.assignAll(
            mergeFavoriteMessages(
              local: favoriteMessages.toList(),
              server: serverMessages,
            ),
          );
          hasMore.value = result['hasMore'] == true;
          if (result['lastId'] != null) {
            _lastId = result['lastId'] as int?;
          }
          _resolveSourceNames();
        }
      } else {
        hasMore.value = messages.length >= _pageSize || _lastId != null;
      }
    } catch (e, s) {
      Get.snackbar('错误'.tr, '加载更多失败'.tr, snackPosition: SnackPosition.TOP);
    } finally {
      isLoading.value = false;
    }
  }

  /// 取消收藏（CH7W-025：原实现先本地 setMessageFavorite(false) 再调服务端，
  /// 服务端失败 return false 但本地已删 = 假失败；改为先调服务端，
  /// 成功后才落本地——失败时列表与本地库保持原状可重试）
  Future<bool> removeFavorite(String msgId) async {
    try {
      // 服务端同步（先成败判定，再动本地）
      final ok = await _removeFavoriteApi(msgId: msgId);
      if (!ok) return false;
      // 本地数据库
      await _imSdkManager.setMessageFavorite(msgId, false);
      // 从列表中移除
      favoriteMessages.removeWhere((m) => m.msgId == msgId);
      // PP-089：本地结果集少了一行，其后各条前移一位——分页 offset 必须跟着回退，
      // 否则下一页会跳过一条收藏
      _offset = offsetAfterUnfavorite(_offset);
      return true;
    } catch (_) {
      return false;
    }
  }
}
