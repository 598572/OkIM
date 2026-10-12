import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/screens/contacts/utils/letter_index_bar.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/screens/mine/mine_status.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_long_press.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 通讯录页（照稿 s-contacts：搜索实时过滤 + 三入口 cell + 字母分组列表 +
/// 好友操作面板 + OkPageStates 四态）。
class ContactsView extends GetView<ContactsLogic> {
  const ContactsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('通讯录'.tr, style: OkTextStyles.title),
        centerTitle: true,
        backgroundColor: OkColors.bgNav,
        actions: [
          IconButton(
            icon: const Icon(Icons.person_add_alt_1_outlined, size: 24),
            color: OkColors.textPrimary,
            onPressed: () => Get.toNamed(RouterName.userSearch),
          ),
        ],
      ),
      body: Obx(() {
        final list = controller.friendList;
        final state = controller.isLoading.value && list.isEmpty
            ? OkPageState.loading
            : controller.errorMessage.value.isNotEmpty && list.isEmpty
                ? OkPageState.failed
                : controller.searchQuery.value.isEmpty && list.isEmpty
                    ? OkPageState.empty
                    : OkPageState.normal;
        return OkPageStates(
          state: state,
          skeletonRows: 8,
          empty: OkEmptyData(
            title: '暂无好友'.tr,
            subtitle: '添加好友，开启你的联系人圈'.tr,
            icon: Icons.people_outline,
            ctaLabel: '添加好友'.tr,
            onCta: () => Get.toNamed(RouterName.userSearch),
          ),
          failedTitle: '通讯录加载失败'.tr,
          failedSubtitle: '请检查网络设置后重试'.tr,
          onRetry: controller.refreshFriendList,
          child: RefreshIndicator(
            onRefresh: controller.refreshFriendList,
            child: _ContactsBody(controller: controller),
          ),
        );
      }),
    );
  }
}

/// 列表主体：搜索框（保持光标）+ 三入口 + 字母分组好友列表。
/// 独立成 widget 便于 widget test 注入数据（不走网络）。
class _ContactsBody extends StatelessWidget {
  _ContactsBody({required this.controller});

  final ContactsLogic controller;

  /// CH7W-037：字母分组头挂 key，索引条点击后 ensureVisible 跳组。
  /// _ContactsBody 在 Obx 重建间保持同一 element，实例字段稳定。
  final Map<String, GlobalKey> _sectionKeys = {};

  void _openFriendMenu(BuildContext context, Friend friend) {
    final isBlocked = friend.blackFlag == true;
    OkSheet.show(
      context,
      title: friend.displayName,
      actions: [
        OkSheetAction(
            label: '发消息'.tr,
            icon: Icons.chat_outlined,
            onTap: () => _startChatWithFriend(friend)),
        OkSheetAction(
            label: '查看资料'.tr,
            icon: Icons.person_outline,
            onTap: () => Get.toNamed(RouterName.friendProfile, arguments: friend)),
        OkSheetAction(
            label: '设置备注'.tr,
            icon: Icons.edit_outlined,
            onTap: () => _editRemark(context, friend)),
        OkSheetAction(
            label: isBlocked ? '解除拉黑'.tr : '拉黑'.tr,
            icon: Icons.shield_outlined,
            danger: !isBlocked,
            onTap: () => _toggleBlock(friend)),
        OkSheetAction(
            label: '删除'.tr,
            icon: Icons.delete_outline,
            danger: true,
            onTap: () => _confirmDelete(context, friend)),
      ],
    );
  }

  void _startChatWithFriend(Friend friend) {
    if (friend.blackFlag == true) {
      OkToast.showToast('已拉黑对方，无法发送消息'.tr);
      return;
    }
    final conversation = Conversation(
      name: friend.displayName,
      headImage: friend.friendAvatar ?? 'assets/other_headImage.png',
      lastMessage: '',
      timestamp: DateTime.now().toString(),
      userId: controller.appData.user.value.id,
      unreadCount: 0,
      targetUserId: friend.friendId,
      targetUserName: friend.displayName,
      targetUserAvatar: friend.friendAvatar,
      chatId: null, // 从联系人启动聊天时没有 chatId，由 ChatLogic 生成
    );
    Get.toNamed(RouterName.chat, arguments: conversation);
  }

  Future<void> _editRemark(BuildContext context, Friend friend) async {
    final value = await OkSheet.showInput(
      context,
      title: '设置备注'.tr,
      hint: '${friend.displayName} 的备注',
      initialValue: friend.remark ?? '',
    );
    if (value == null) return;
    final response = await FriendService().setRemark(
      controller.appData.user.value.id,
      friend.friendId,
      value,
    );
    if (response.success) {
      OkToast.showToast('已保存'.tr);
      controller.refreshFriendList();
    } else {
      OkToast.showToast(response.message ?? '设置备注失败'.tr, err: true);
    }
  }

  Future<void> _toggleBlock(Friend friend) async {
    final block = friend.blackFlag != true;
    final response = await FriendService().blockFriend(
      controller.appData.user.value.id,
      friend.friendId,
      block,
    );
    if (response.success) {
      OkToast.showToast(block ? '已拉黑'.tr : '已解除拉黑'.tr);
      controller.refreshFriendList();
    } else {
      OkToast.showToast(response.message ?? (block ? '拉黑失败'.tr : '取消拉黑失败'.tr),
          err: true);
    }
  }

  Future<void> _confirmDelete(BuildContext context, Friend friend) async {
    final ok = await OkAlert.danger(
      context,
      title: '删除好友'.tr,
      body: '删除后将同步移出你的通讯录'.tr,
      okLabel: '删除'.tr,
    );
    if (ok != true) return;
    final response = await FriendService().deleteFriend(
      controller.appData.user.value.id,
      friend.friendId,
    );
    if (response.success) {
      // 走查9轮：撤销是假撤销（服务端已删、本地插回一刷新就消失）——
      // 去掉撤销按钮改纯 toast，避免误导（后端 undo 接口排期第 8 章）
      OkToast.showToast('已删除「@name」'.trParams({'name': friend.displayName}));
      controller.refreshFriendList();
    } else {
      OkToast.showToast(response.message ?? '删除好友失败'.tr, err: true);
    }
  }

  void _openGroupOptions(BuildContext context) {
    OkSheet.show(
      context,
      title: '群聊'.tr,
      actions: [
        OkSheetAction(
          label: '创建群聊'.tr,
          icon: Icons.group_add_outlined,
          onTap: () => Get.toNamed(RouterName.groupCreate),
        ),
        OkSheetAction(
          label: '我加入的群聊'.tr,
          icon: Icons.group_outlined,
          onTap: () => Get.toNamed(RouterName.groupList),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final searchController = controller.searchController;
    final body = CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: ColoredBox(
            color: OkColors.surface,
            child: Column(
              children: [
                // 搜索框（走查 4/5/6 轮持续抱怨太小：44/16px → 48 高 20px 图标、
                // 聚焦主色描边，与添加好友页搜索框同规格）
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      OkSpacing.s16, OkSpacing.s12 - 2, OkSpacing.s16, 6),
                  child: SizedBox(
                    height: 48,
                    child: TextField(
                      controller: searchController,
                      onChanged: controller.onSearchChanged,
                      style: OkTextStyles.secondary.copyWith(
                          color: OkColors.textPrimary, fontSize: 15),
                      decoration: InputDecoration(
                        hintText: '搜索'.tr,
                        hintStyle: OkTextStyles.secondary.copyWith(
                            fontSize: 15, color: OkColors.textTertiary),
                        prefixIcon: const Icon(Icons.search,
                            size: 20, color: OkColors.textSecondary),
                        prefixIconConstraints: const BoxConstraints(
                            minWidth: 44, minHeight: 20),
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 13),
                        filled: true,
                        fillColor: OkColors.bgPage,
                        // 胶囊灰底描边（对齐微信通讯录搜索框）
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(OkRadius.pill),
                          borderSide: const BorderSide(
                              color: OkColors.dividerStrong, width: 1),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(OkRadius.pill),
                          borderSide: const BorderSide(
                              color: OkColors.dividerStrong, width: 1),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(OkRadius.pill),
                          borderSide: const BorderSide(
                              color: OkColors.primary, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                ),
                // 三入口 cell（照稿：新的朋友橙 + 待处理 badge / 群聊蓝 / 我的设备灰）
                Obx(() {
                  final pending = controller.unreadFriendRequestCount.value;
                  return _EntryCell(
                    icon: Icons.person_add_alt_1_outlined,
                    iconBg: OkColors.warning,
                    label: '新的朋友'.tr,
                    badgeCount: pending,
                    onTap: () => Get.toNamed(RouterName.friendRequest),
                  );
                }),
                _EntryCell(
                  icon: Icons.group_outlined,
                  iconBg: OkColors.blue,
                  label: '群聊'.tr,
                  onTap: () => _openGroupOptions(context),
                ),
                _EntryCell(
                  icon: Icons.devices_outlined,
                  iconBg: OkColors.textSecondary,
                  label: '我的设备'.tr,
                  onTap: () => Get.toNamed(RouterName.devices),
                ),
              ],
            ),
          ),
        ),
        // 搜索无结果的空态（照稿 ok-empty search）
        Obx(() {
          final query = controller.searchQuery.value;
          if (query.isEmpty) return const SliverToBoxAdapter();
          final grouped = controller.groupedFriends;
          if (grouped.isNotEmpty) return const SliverToBoxAdapter();
          return SliverFillRemaining(
            hasScrollBody: false,
            child: OkStateView(
              icon: Icons.search,
              title: '未找到相关内容'.tr,
              subtitle: '换个关键词再试试'.tr,
            ),
          );
        }),
        // 字母分组列表（照稿 .letter + .friend）
        Obx(() {
          final grouped = controller.groupedFriends;
          final slivers = <Widget>[];
          grouped.forEach((letter, friends) {
            slivers.add(SliverToBoxAdapter(
              // CH7W-037：组头挂 key 供索引条跳转
              key: _sectionKeys.putIfAbsent(letter, GlobalKey.new),
              child: _LetterHeader(letter: letter),
            ));
            slivers.add(SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) => _FriendCell(
                  friend: friends[i],
                  showDivider: i < friends.length - 1,
                  // 走查9轮：点按直达资料页（微信一致），长按才弹菜单
                  onTap: (ctx) =>
                      Get.toNamed(RouterName.friendProfile, arguments: friends[i]),
                  onLongPress: () => _openFriendMenu(context, friends[i]),
                ),
                childCount: friends.length,
              ),
            ));
          });
          return SliverMainAxisGroup(slivers: slivers);
        }),
      ],
    );

    // CH7W-037：右侧字母索引条（微信一致）。搜索态/空列表不显示。
    // 走查实锤：此处 Obx 曾在 `body` 与 `Stack` 两种树形间切换——输入首字母
    // 瞬间 CustomScrollView 整棵重挂载，TextField State 重建丢焦点 → 键盘
    // 收起。恒返回 Stack，索引条用 Offstage+IgnorePointer 控显隐，树形稳定。
    return Stack(
      children: [
        body,
        Positioned(
          right: 2,
          top: 120,
          bottom: 40,
          child: Obx(() {
            final showIndex = controller.searchQuery.value.isEmpty &&
                controller.groupedFriends.isNotEmpty;
            return Offstage(
              offstage: !showIndex,
              child: IgnorePointer(
                ignoring: !showIndex,
                child: LetterIndexBar(
                  letters: controller.groupedFriends.keys.toList(),
                  onTap: (letter) {
                    final ctx = _sectionKeys[letter]?.currentContext;
                    if (ctx == null) return;
                    Scrollable.ensureVisible(
                      ctx,
                      duration: const Duration(milliseconds: 240),
                      alignment: 0.0,
                    );
                  },
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

/// 分组字母头（照稿 .letter：bgPage 底、13px 二级灰、上分隔线）
class _LetterHeader extends StatelessWidget {
  const _LetterHeader({required this.letter});

  final String letter;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
          horizontal: OkSpacing.s16, vertical: OkSpacing.s8),
      decoration: const BoxDecoration(
        color: OkColors.bgPage,
        border: Border(top: BorderSide(color: OkColors.divider, width: 0.5)),
      ),
      child: Text(letter,
          style: OkTextStyles.secondary.copyWith(fontSize: 13)),
    );
  }
}

/// 好友行（照稿 .friend：62 高、圆头像 40、名字 17 w600、拉黑 .blk 标签）
class _FriendCell extends StatelessWidget {
  const _FriendCell({
    required this.friend,
    required this.onTap,
    required this.onLongPress,
    this.showDivider = true,
  });

  final Friend friend;
  final void Function(BuildContext) onTap;
  final VoidCallback onLongPress;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final blocked = friend.blackFlag == true;
    return OkLongPress(
      onLongPressStart: onLongPress,
      onTap: () => onTap(context),
      child: Container(
        constraints: const BoxConstraints(minHeight: 62),
        padding: const EdgeInsets.symmetric(
            horizontal: OkSpacing.s16, vertical: OkSpacing.s12 - 2),
        decoration: BoxDecoration(
          color: OkColors.surface,
          border: showDivider
              ? const Border(
                  top: BorderSide(color: OkColors.divider, width: 0.5))
              : null,
        ),
        child: Row(
          children: [
            // CH7W-062：通讯录与会话列表同场景同档——微信两页列表头像一致，
            // 此前 40 与会话列表 48 并排切 tab 头像跳动，是「最近会话偏大」
            // 观感的对照来源；全库档位大盘见 CH7W-065
            OkAvatar(
                name: friend.displayName,
                imageUrl: friend.friendAvatar,
                size: OkAvatarSize.xl),
            const SizedBox(width: OkSpacing.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          friend.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: OkTextStyles.title,
                        ),
                      ),
                      if (blocked) ...[
                        const SizedBox(width: OkSpacing.s4 + 2),
                        // 拉黑标签（照稿 .blk：11px 描边小签）
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: OkSpacing.s4),
                          decoration: BoxDecoration(
                            border: Border.all(
                                color: OkColors.dividerStrong, width: 0.5),
                            borderRadius:
                                BorderRadius.circular(OkRadius.r4 - 1),
                          ),
                          child: Text('已拉黑'.tr,
                              style: OkTextStyles.micro.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w400,
                                  color: OkColors.textSecondary,
                                  height: 15 / 11)),
                        ),
                      ],
                      if (!blocked) ...[
                        const SizedBox(width: OkSpacing.s4 + 2),
                        // 好友状态展示（user-status-sync）：服务端已归一化——
                        // 连接离线一律 5（离线）；连接在线透出原始手动状态（null 按 0）。
                        // 显式非默认（>0）→ 状态文案胶囊；=0/null → 现有 online 连接判定。
                        if (friend.userStatus != null &&
                            friend.userStatus! > 0)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: MeStatusStore.colorOf(
                                      statusFromInt(friend.userStatus)),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 3),
                              Text(statusFromInt(friend.userStatus!),
                                  style: OkTextStyles.micro.copyWith(
                                      fontSize: 11,
                                      color: MeStatusStore.colorOf(
                                          statusFromInt(friend.userStatus)))),
                            ],
                          )
                        else if (friend.online == true)
                          // 在线胶囊（照稿 .f-st：圆点 + 文案）
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: OkColors.success,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 3),
                              Text('在线'.tr,
                                  style: OkTextStyles.micro.copyWith(
                                      fontSize: 11,
                                      color: OkColors.success)),
                            ],
                          ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  // 第二行：个性签名（照稿 .f-sub；空显示默认灰字）
                  Text(
                    (friend.personSign?.trim().isNotEmpty ?? false)
                        ? friend.personSign!
                        : '这个家伙很懒，什么都没留下'.tr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, color: OkColors.textSecondary),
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

/// 入口 cell（照稿 .cell.grow-label + .cico.solid 30px 彩底方 icon + chev）
class _EntryCell extends StatelessWidget {
  const _EntryCell({
    required this.icon,
    required this.iconBg,
    required this.label,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final Color iconBg;
  final String label;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: OkSpacing.s12),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: OkColors.divider, width: 0.5)),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(OkRadius.r8 - 1),
                ),
                child:
                    Icon(icon, size: 18, color: OkColors.textInverse),
              ),
              const SizedBox(width: OkSpacing.s12),
              Expanded(
                child: Text(label, style: OkTextStyles.body),
              ),
              if (badgeCount > 0)
                // 待处理 badge（照稿 .ok-badge：danger 底 18 高）
                Container(
                  constraints:
                      const BoxConstraints(minWidth: 18, minHeight: 18),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  margin: const EdgeInsets.only(right: OkSpacing.s4),
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: OkColors.danger,
                    borderRadius: BorderRadius.all(Radius.circular(9)),
                  ),
                  child: Text(
                    badgeCount > 99 ? '99+' : '$badgeCount',
                    style: OkTextStyles.micro.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: OkColors.textInverse,
                        height: 1),
                  ),
                ),
              const Icon(Icons.chevron_right,
                  size: 16, color: OkColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
