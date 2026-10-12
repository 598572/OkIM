import 'dart:convert';

import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/enum/message_enum.dart';

/// 服务端收藏记录（feat-message-favorite 契约）→ 客户端 ChatMessage。
///
/// 服务端 `GET /api/msg/favorite/list` 的 list 元素字段：
/// msgId / fromUserId / toUserId / chatId / msgType / msgContent / groupId / createTime。
ChatMessage favoriteServerRecordToChatMessage(Map<String, dynamic> record) {
  // review P1-3：timestamp 必须用服务端 createTime——收藏跳转的锚点副本靠
  // timestamp 排序定位，用 now() 会把老消息排到列表底，高亮落点错位。
  // 服务端 createTime 形如 "2026-08-25T05:17:24"（无时区，东八区业务时间）。
  DateTime ts = DateTime.now();
  final raw = record['createTime']?.toString();
  if (raw != null && raw.isNotEmpty) {
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) ts = parsed;
  }
  return ChatMessage(
    clientMsgId: '',
    msgId: record['msgId']?.toString() ?? '',
    content: record['msgContent']?.toString() ?? '',
    fromUserId: record['fromUserId']?.toString() ?? '',
    toUserId: record['toUserId']?.toString() ?? '',
    type: (record['msgType'] as num?)?.toInt() ?? MessageType.text.code,
    status: MessageStatus.serverReceived,
    timestamp: ts,
    chatId: record['chatId']?.toString() ?? '',
  );
}

/// 从 chatId 解析群 ID：群 chatId 格式 `100-2-{groupId}`（ChatIdUtils 契约）。
/// C2C（`100-1-a-b`）或解析失败返回 null。
String? groupIdFromChatId(String chatId) {
  if (chatId.isEmpty) return null;
  final parts = chatId.split('-');
  if (parts.length < 3) return null;
  if (parts[0] != '100' || parts[1] != '2') return null;
  final groupId = parts.sublist(2).join('-');
  return groupId.isEmpty ? null : groupId;
}

/// 收藏列表合并：以服务端顺序为基准按 msgId 去重，服务端没有的本地项追加在末尾。
/// 服务端不可用时调用方直接展示本地列表，无需走本函数。
List<ChatMessage> mergeFavoriteMessages({
  required List<ChatMessage> local,
  required List<ChatMessage> server,
}) {
  final seen = <String>{};
  final result = <ChatMessage>[];
  for (final m in server) {
    if (m.msgId.isNotEmpty && seen.add(m.msgId)) {
      result.add(m);
    }
  }
  for (final m in local) {
    if (m.msgId.isNotEmpty && seen.add(m.msgId)) {
      result.add(m);
    }
  }
  return result;
}

/// 收藏列表摘要文案：按消息类型显示，文本类显示原文（UI 侧 maxLines 截 2 行），
/// 非文本类给占位文案，不再把 contentJson 里的 URL 串直接铺出来。
/// 类型码对齐 MessageType 枚举（1 文本/2 语音/3 位置/4 图片/5 视频/6 文件…）。
/// 占位文案为用户可见 UI 文案，走 .tr（无翻译环境回落 key 本身）。
String favoriteDisplayText(int? msgType, String content) {
  // 按 int 类型码派发（非按文案派发），展示文案走 .tr
  switch (msgType) {
    case 1: // 文本
      return content.trim();
    case 2: // 语音：content = {filePath, duration}，展示时长
      final duration = _contentJsonField(content, 'duration');
      final secs = int.tryParse(duration ?? '') ?? 0;
      return secs > 0 ? '[语音] @secs"'.trParams({'secs': '$secs'}) : '[语音]'.tr;
    case 3: // 位置：content = {lat, lng, address}
      final address = _contentJsonField(content, 'address');
      return (address != null && address.isNotEmpty)
          ? '[位置] @address'.trParams({'address': address})
          : '[位置]'.tr;
    case 4:
      return '[图片]'.tr;
    case 5:
      return '[视频]'.tr;
    case 6: // 文件：新链路 content 带 fileName 的 JSON；旧链路是裸 filePath
      final name = _contentJsonField(content, 'fileName') ??
          _contentJsonField(content, 'filePath') ??
          content;
      final base = name.split('/').last.trim();
      return base.isEmpty ? '[文件]'.tr : '[文件] @name'.trParams({'name': base});
    case 7:
      return '[表情]'.tr;
    case 8:
      return '[链接]'.tr;
    default:
      return '[消息]'.tr;
  }
}

String? _contentJsonField(String content, String key) {
  if (content.isEmpty) return null;
  try {
    final data = jsonDecode(content);
    if (data is Map<String, dynamic>) {
      final v = data[key]?.toString();
      return (v == null || v.isEmpty) ? null : v;
    }
  } catch (_) {}
  return null;
}

/// 从 chatId 解析 c2c 双方 userId：c2c chatId 格式 `100-1-{a}-{b}`。
/// 群聊或解析失败返回 null。
List<String>? c2cUserIdsFromChatId(String chatId) {
  if (chatId.isEmpty) return null;
  final parts = chatId.split('-');
  if (parts.length < 4) return null;
  if (parts[0] != '100' || parts[1] != '1') return null;
  final a = parts[2], b = parts.sublist(3).join('-');
  if (a.isEmpty || b.isEmpty) return null;
  return [a, b];
}

/// 收藏「来自 xxx」的来源键：群聊收藏取 groupId，c2c 取对端 userId。
///
/// 判定顺序（任一环节字段缺失/`me` 不一致都不至于算错对象）：
/// 1. `me` 与 from/to 能对出对端 → 对端 userId；
/// 2. chatId 双侧能对出（一侧等于 from/to 中「自己侧」时取另一侧）；
/// 3. 退化兜底 from → to → chatId 第二侧。
/// 键为空表示来源缺失（UI 显示「未知来源」）。
String favoriteSourceKey(ChatMessage message, String currentUserId) {
  if (message.chatId.isNotEmpty) {
    final groupId = groupIdFromChatId(message.chatId);
    if (groupId != null) return groupId;
  }
  final from = message.fromUserId;
  final to = message.toUserId;
  if (currentUserId.isNotEmpty) {
    if (from == currentUserId && to.isNotEmpty) return to;
    if (to == currentUserId && from.isNotEmpty) return from;
  }
  // me 缺失或与 from/to 都不一致：用 chatId 双侧剔除已知一侧，
  // 剩下的既不等于 from 也不等于 to 的侧即对端（from=自己、to=对端
  // 或反向都覆盖；双侧均为第三方的脏数据退回 from）。
  if (from.isNotEmpty || to.isNotEmpty) {
    final sides = c2cUserIdsFromChatId(message.chatId);
    if (sides != null) {
      final peer = sides.firstWhere(
        (s) => s != from && s != to,
        orElse: () => '',
      );
      if (peer.isNotEmpty) return peer;
    }
    if (from.isNotEmpty) return from;
    if (to.isNotEmpty) return to;
  }
  final sides = c2cUserIdsFromChatId(message.chatId);
  return sides == null ? '' : sides.last;
}

/// 本地会话列表 → 收藏来源名候选（key → 名）。
///
/// 真机实锤（走查7轮）：conversation_service 构造群会话时
/// `name: targetUserId ?? '未知用户'`（群聊 targetUserId 恒 null）→ c.name
/// 是「未知用户」；c2c 的 c.name 也可能是裸 userId。直接取 c.name 会把
/// 「未知用户」/裸 ID 写进来源名。这里群取 groupName、c2c 取 targetUserName，
/// 并过滤兜底值（'未知用户'/等于 key 本身），让后续批量接口有机会补齐真名。
Map<String, String> favoriteLocalConversationNames(
  Iterable<Conversation> conversations,
) {
  final names = <String, String>{};
  for (final c in conversations) {
    final key = c.groupId ?? c.targetUserId;
    if (key == null || key.isEmpty) continue;
    final raw = (c.groupId != null || c.chatType == 2)
        ? (c.groupName ?? '')
        : (c.targetUserName ?? '');
    final name = raw.trim();
    if (name.isEmpty || name == '未知用户' || name == key) continue;
    names[key] = name;
  }
  return names;
}

/// 收藏来源名解析结果：`resolved` 为 key → 显示名，
/// `unresolved` 为尝试补齐后仍拿不到名字的 key（UI 走兜底显示）。
typedef FavoriteSourceResolution =
    ({Map<String, String> resolved, Set<String> unresolved});

/// 收藏来源名解析核心（纯流程函数，fetcher 全部注入便于单测）：
/// 1. 本地会话列表命中（群名/对端昵称）；
/// 2. 群 key（长 ID）→ 群列表批量补齐 → 仍缺的逐群单查补齐；
/// 3. 用户 key（12 位业务 userId）→ 批量用户接口补齐（fullName 优先）。
/// 任一 fetcher 抛错只记 [onError] 日志、不中断其余环节（确定性：每次调用
/// 都完整跑一遍，结果整体返回由调用方一次性写入状态）。
Future<FavoriteSourceResolution> resolveFavoriteSourceNames({
  required Iterable<ChatMessage> messages,
  required String currentUserId,
  required Map<String, String> localNames,
  required Future<Map<String, String>> Function(List<String> userIds)
  fetchUserNames,
  required Future<Map<String, String>> Function() fetchGroupListNames,
  required Future<Map<String, String>> Function(String groupId)
  fetchGroupInfoNames,
  void Function(String message)? onError,
}) async {
  final keys = messages
      .map((m) => favoriteSourceKey(m, currentUserId))
      .where((k) => k.isNotEmpty)
      .toSet();
  final resolved = <String, String>{};
  final missing = <String>{};
  for (final key in keys) {
    final name = favoriteSourceDisplayName(key, localNames);
    if (name != null) {
      resolved[key] = name;
    } else {
      missing.add(key);
    }
  }
  // 群名兜底：群 ID（19 位雪花）不在会话列表时，从群列表补 groupName
  final groupIds = missing.where((k) => k.length > 13).toSet();
  if (groupIds.isNotEmpty) {
    try {
      resolved.addAll(await fetchGroupListNames());
    } catch (e) {
      onError?.call('收藏来源群列表补齐失败: $e');
    }
    final stillMissing = groupIds.where(
      (gid) => !resolved.containsKey(gid),
    );
    for (final gid in stillMissing) {
      try {
        resolved.addAll(await fetchGroupInfoNames(gid));
      } catch (e) {
        onError?.call('收藏来源群信息单查失败 groupId=$gid: $e');
      }
    }
  }
  // 12 位业务 userId 批量补昵称（fullName 优先，登录名兜底）
  final userIds =
      missing.where((k) => k.length <= 13 && !k.contains('-')).toList();
  if (userIds.isNotEmpty) {
    try {
      resolved.addAll(await fetchUserNames(userIds));
    } catch (e) {
      onError?.call('收藏来源批量用户信息补齐失败 userIds=$userIds: $e');
    }
  }
  final unresolved = missing
      .where((k) => !resolved.containsKey(k))
      .toSet();
  return (resolved: resolved, unresolved: unresolved);
}

/// 收藏来源显示名：本地昵称映射命中返回昵称，未命中返回 null
/// （调用方再走批量用户信息接口，仍拿不到则兜底 userId 前 6 位）。
String? favoriteSourceDisplayName(String sourceKey, Map<String, String> localNames) {
  if (sourceKey.isEmpty) return null;
  final name = localNames[sourceKey];
  return (name != null && name.isNotEmpty) ? name : null;
}

/// 昵称兜底：userId/群ID 过长时截前 6 位，短 ID 原样。
String favoriteSourceFallback(String sourceKey) {
  if (sourceKey.isEmpty) return '未知来源'.tr;
  return sourceKey.length > 6 ? sourceKey.substring(0, 6) : sourceKey;
}
