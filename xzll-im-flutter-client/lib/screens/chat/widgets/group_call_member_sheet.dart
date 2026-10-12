import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/character_utils.dart';

/// 群通话成员选择弹层（feat-call-group）
///
/// 底部弹出的多选列表：默认全选传入的成员（调用方已过滤发起人自己），
/// 确认后 `Navigator.pop(context, List<String>)` 返回被选 userId 列表；
/// 取消/点遮罩 pop 回 null。纯 StatefulWidget，不依赖 GetX，便于 widget test。
class GroupCallMemberSheet extends StatefulWidget {
  /// 媒体类型：1=视频, 2=语音（决定人数上限提示文案）
  final int mediaType;

  /// 可邀请成员 {userId: 昵称}（不含发起人自己）
  final Map<String, String> memberNames;

  /// 成员头像 {userId: 头像URL}
  final Map<String, String> memberAvatars;

  const GroupCallMemberSheet({
    super.key,
    required this.mediaType,
    required this.memberNames,
    this.memberAvatars = const {},
  });

  @override
  State<GroupCallMemberSheet> createState() => _GroupCallMemberSheetState();
}

class _GroupCallMemberSheetState extends State<GroupCallMemberSheet> {
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    // 默认邀请全部其他成员
    _selected = widget.memberNames.keys.toSet();
  }

  void _toggle(String userId) {
    setState(() {
      if (!_selected.remove(userId)) {
        _selected.add(userId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.mediaType == 1;
    final maxMembers = isVideo ? 9 : 16;
    final entries = widget.memberNames.entries.toList();

    return SafeArea(
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isVideo ? '发起视频通话'.tr : '发起语音通话'.tr,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '@type通话最多支持 @n 人（含自己）'.trParams({
                      'type': (isVideo ? '视频' : '语音').tr,
                      'n': '$maxMembers',
                    }),
                    style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final avatar = widget.memberAvatars[entry.key];
                  return CheckboxListTile(
                    value: _selected.contains(entry.key),
                    onChanged: (_) => _toggle(entry.key),
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    secondary: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: ColoredBox(
                          color: Theme.of(context).colorScheme.primary,
                          child: (avatar != null && avatar.isNotEmpty)
                              ? Image(
                                  image: CachedNetworkImageProvider(avatar),
                                  fit: BoxFit.cover,
                                )
                              : Center(
                                  child: Text(
                                    firstChar(entry.value).toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onPrimary,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                    title: Text(
                      entry.value,
                      style: const TextStyle(fontSize: 15),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Text(
                    '已选 @n 人'.trParams({'n': '${_selected.length}'}),
                    style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('取消'.tr),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    // 全部取消后禁用，避免发起空邀请
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(_selected.toList()),
                    child: Text('开始通话'.tr),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
