/// 群列表页纯函数策略（分片 4：搜索过滤 / 置顶合并 / 置顶排序）。
///
/// 零 GetX / IO 依赖，全部输入由调用方注入，便于单测钉住行为。
/// 置顶数据源：会话列表（Conversation.isPinned），按群会话 chatId
/// 「100-2-{groupId}」命中（与跳转群信息页构造的会话 chatId 一致）。
class GroupListPolicy {
  GroupListPolicy._();

  /// 群会话 chatId 拼接规则：100-2-{groupId}
  static String buildGroupChatId(String groupId) => '100-2-$groupId';

  /// 按群名关键词过滤（包含匹配，忽略大小写；空关键词不过滤）。
  static List<Map<String, dynamic>> filterGroupsByKeyword(
    List<Map<String, dynamic>> groups,
    String keyword,
  ) {
    final k = keyword.trim().toLowerCase();
    if (k.isEmpty) return List.of(groups);
    return groups.where((g) {
      final name = g['groupName']?.toString() ?? '';
      return name.toLowerCase().contains(k);
    }).toList();
  }

  /// 合并置顶标记：按 chatId 命中 [pinnedChatIds] 的群打 isPinned=true，
  /// 其余 false；原字段全部保留。
  static List<Map<String, dynamic>> mergePinnedFlag(
    List<Map<String, dynamic>> groups,
    Set<String> pinnedChatIds,
  ) {
    return groups.map((g) {
      final groupId = g['groupId']?.toString() ?? '';
      final pinned = pinnedChatIds.contains(buildGroupChatId(groupId));
      return <String, dynamic>{...g, 'isPinned': pinned};
    }).toList();
  }

  /// 置顶群排前（稳定分区：非置顶保持原相对顺序）。
  static List<Map<String, dynamic>> sortPinnedFirst(
    List<Map<String, dynamic>> groups,
  ) {
    final pinned = <Map<String, dynamic>>[];
    final normal = <Map<String, dynamic>>[];
    for (final g in groups) {
      (g['isPinned'] == true ? pinned : normal).add(g);
    }
    return [...pinned, ...normal];
  }

  /// 我名下的群（群主身份）：按 ownerId == userId 过滤，
  /// 供「入群申请」入口判定可进入审批的群。
  static List<Map<String, dynamic>> ownedGroupsOf(
    List<Map<String, dynamic>> groups,
    String userId,
  ) {
    if (userId.isEmpty) return const [];
    return groups
        .where((g) => g['ownerId']?.toString() == userId)
        .toList();
  }

  /// 我可审批申请的群：群主 ∪ 管理员（myRole 1/2，服务端 GroupDTO 字段，
  /// 与 PlazaService 审批/badge 口径一致——review P1-1 双端对齐）。
  static List<Map<String, dynamic>> managedGroupsOf(
    List<Map<String, dynamic>> groups,
    String userId,
  ) {
    if (userId.isEmpty) return const [];
    return groups.where((g) {
      if (g['ownerId']?.toString() == userId) return true;
      final role = (g['myRole'] as num?)?.toInt();
      return role == 1 || role == 2;
    }).toList();
  }
}
