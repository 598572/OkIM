import 'package:get/get.dart';

/// 群消息已读人数展示文案（feat-group-read-count，钉钉模式）。
///
/// 纯函数：从已读人数 [readCount] 与「除发送者外的成员数」[memberCount]
/// 生成气泡展示文案。分母必须排除发送者本人（服务端已读计数同样排除
/// 发送者），避免「2/3 已读」里那个未读的其实是自己。
/// N 取 min 防漂移（成员退群后水位线可能使已读人数 > 当前成员数）。
String groupReadCountText(int readCount, int memberCount) {
  final displayRead = (memberCount > 0 && readCount > memberCount)
      ? memberCount
      : readCount;
  return memberCount > 0 ? '$displayRead/$memberCount ${'已读'.tr}' : '$readCount ${'已读'.tr}';
}
