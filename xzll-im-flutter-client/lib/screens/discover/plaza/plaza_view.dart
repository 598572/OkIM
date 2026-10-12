import 'package:characters/characters.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/screens/discover/ok_discover_toast.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_controller.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_group.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_join_logic.dart';
import 'package:xzll_im_flutter_client/screens/discover/widgets/ok_mini_avatar.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 群广场（D4 微信级）：同城群组/兴趣圈子分组 + 群卡（群头像/群名/成员数/在线/加入按钮）
/// 列表来自真接口（GET /api/plaza/groups），无种子兜底；加入走真写库接口。
class PlazaView extends GetView<PlazaController> {
  const PlazaView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('群广场'.tr), centerTitle: true),
      body: Obx(() {
        if (controller.isLoading.value && controller.groups.isEmpty) {
          return const OkPageStates(
            state: OkPageState.loading,
            child: SizedBox.shrink(),
          );
        }
        if (controller.loadFailed.value && controller.groups.isEmpty) {
          return OkPageStates(
            state: OkPageState.failed,
            failedTitle: '群广场加载失败'.tr,
            failedSubtitle: '请检查网络设置后重试'.tr,
            onRetry: controller.loadGroups,
            child: const SizedBox.shrink(),
          );
        }
        if (controller.groups.isEmpty) {
          return OkPageStates(
            state: OkPageState.empty,
            empty: OkEmptyData(
              icon: Icons.groups_outlined,
              title: '暂无群组'.tr,
              subtitle: '群广场内容建设中，敬请期待'.tr,
            ),
            child: const SizedBox.shrink(),
          );
        }
        return ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text(
                '按城市与兴趣找到你的搭子，进群即聊'.tr,
                style: const TextStyle(fontSize: 12, color: OkColors.textSecondary),
              ),
            ),
            ..._section(context, 'city', '同城群组'.tr),
            ..._section(context, 'interest', '兴趣圈子'.tr),
          ],
        );
      }),
    );
  }

  List<Widget> _section(BuildContext context, String category, String title) {
    final groups = controller.section(category);
    if (groups.isEmpty) {
      return const [];
    }
    return [
      _SectionHeader(title: title),
      ...groups.map((g) => _GroupRow(
            group: g,
            buttonState: controller.buttonStateOf(g),
            onJoin: () => _handleJoin(context, g),
          )),
    ];
  }

  Future<void> _handleJoin(BuildContext context, PlazaGroup group) async {
    final state = controller.buttonStateOf(group);
    if (state != PlazaJoinButtonState.idle) {
      // 非空态点击仅提示，不重复提交（服务端文案兜底本地状态）
      okDiscoverToast(
        context,
        state == PlazaJoinButtonState.joined ? '你已加入该群'.tr : '已提交申请，等待群主确认'.tr,
      );
      return;
    }
    final result = await controller.join(group.groupId);
    if (!context.mounted) {
      return;
    }
    // toast 服务端 msg（成功 msg / 友好错误文案），本地默认文案兜底
    okDiscoverToast(context, controller.joinMessage ?? switch (result) {
      PlazaJoinResult.failed => '加入失败，请稍后重试'.tr,
      _ => '申请已发送，等待群主确认'.tr,
    });
  }
}

/// 分组标题：对齐设计稿 .pl-sec（主色竖条 + 文案）
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: OkColors.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(title, style: const TextStyle(fontSize: 13, color: OkColors.textSecondary)),
        ],
      ),
    );
  }
}

/// 群卡片行：对齐设计稿 .pl-row（群头像/群名/成员数·在线/加入按钮）
class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.group,
    required this.buttonState,
    required this.onJoin,
  });

  final PlazaGroup group;
  final PlazaJoinButtonState buttonState;
  final VoidCallback onJoin;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: OkColors.surface,
        border: Border(bottom: BorderSide(color: OkColors.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          _GridAvatar(group: group),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.groupName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: OkColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '@count 位成员'.trParams({'count': '${group.memberCount}'}),
                        style: const TextStyle(fontSize: 12, color: OkColors.textSecondary),
                      ),
                      if (group.onlineCount > 0) ...[
                        const TextSpan(
                          text: ' · ',
                          style: TextStyle(fontSize: 12, color: OkColors.textSecondary),
                        ),
                        TextSpan(
                          text: '● @count 在线'.trParams({'count': '${group.onlineCount}'}),
                          style: const TextStyle(fontSize: 12, color: OkColors.primaryInk),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 加入按钮三态：加入（主色可点）/ 申请中（灰禁点）/ 已加入（灰）
          GestureDetector(
            onTap: onJoin,
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: buttonState == PlazaJoinButtonState.idle
                    ? OkColors.primary
                    : OkColors.bgChat,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                switch (buttonState) {
                  PlazaJoinButtonState.idle => '加入'.tr,
                  PlazaJoinButtonState.pending => '申请中'.tr,
                  PlazaJoinButtonState.joined => '已加入'.tr,
                },
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: buttonState == PlazaJoinButtonState.idle
                      ? OkColors.textInverse
                      : OkColors.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 群头像：服务端 icon 存在时渲染群头像图（缺图回退首字）；
/// 无 icon 时保留九宫格字块兜底（对齐设计稿 .g-av.sm）
class _GridAvatar extends StatelessWidget {
  const _GridAvatar({required this.group});

  final PlazaGroup group;

  /// 渲染层按 1/2/3 调用（与原型三格顺序一致），纯函数按 0/1/2 返回
  String _char(int index) => plazaGridChars(group.groupName)[index - 1];

  @override
  Widget build(BuildContext context) {
    final iconUrl = ApiConstants.getFullAvatarUrl(group.icon);
    if (group.icon != null && group.icon!.isNotEmpty) {
      return OkAvatar(name: group.groupName, imageUrl: iconUrl, size: OkAvatarSize.l, square: true);
    }
    // CH7W-065 存疑：与 GroupAvatar 拼图语义差异，待人工定夺
    // （GroupAvatar 需 memberAvatarUrls 图片网格，PlazaGroup 无成员头像字段，
    //   空列表回退紫色 group 图标会丢群名首字拼图语义；此处保留 OkMiniAvatar 手工拼图）
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(left: 0, top: 0, child: OkMiniAvatar(name: _char(1), size: 27, radius: 8)),
          Positioned(right: 0, top: 4, child: OkMiniAvatar(name: _char(2), size: 27, radius: 8)),
          Positioned(left: 4, bottom: 0, child: OkMiniAvatar(name: _char(3), size: 27, radius: 8)),
        ],
      ),
    );
  }
}

/// 群广场九宫格头像的三个字块（NP-05，纯函数便于钉测）。
///
/// 原实现对不足三字的群名填「?」（「脱」→ 三个「?」格）。改为末字重复补位，
/// 空名用「群」字兜底——全程不出现无意义的「?」方块。
/// 注意下标语义：渲染层 [_GridAvatar._char] 用 1/2/3 调用，本函数按 0/1/2 返回。
List<String> plazaGridChars(String groupName) {
  final name = groupName.trim();
  if (name.isEmpty) return const ['群', '群', '群'];
  final chars = name.characters.toList();
  String at(int i) => chars[i.clamp(0, chars.length - 1)];
  return [at(0), at(1), at(2)];
}
