import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/services/call_service.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_alert.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 好友资料页（照稿 s-profile：居中大头像 + 性别图标 + 双操作按钮 + cell 组）。
///
/// 未做项（照稿有、数据模型暂无对应字段/接口，登记后置）：
/// - 背景音乐、匿名提问箱
/// - 地区 cell（Friend 模型无 region 字段）
/// PP-039：个性签名 cell 已补（personSign 字段模型已有）。
class FriendProfilePage extends StatefulWidget {
  const FriendProfilePage({super.key, this.friend});

  final Friend? friend;

  @override
  State<FriendProfilePage> createState() => _FriendProfilePageState();
}

class _FriendProfilePageState extends State<FriendProfilePage> {
  late Friend _f;

  @override
  void initState() {
    super.initState();
    _f = widget.friend ?? (Get.arguments as Friend);
  }

  AppData get _appData => Get.find<ContactsLogic>().appData;

  Future<void> _editRemark(BuildContext context, Friend f) async {
    final value = await OkSheet.showInput(
      context,
      title: '设置备注'.tr,
      hint: '备注名'.tr,
      initialValue: f.remark ?? '',
    );
    if (value == null) return;
    final resp = await FriendService().setRemark(
      _appData.user.value.id,
      f.friendId,
      value,
    );
    if (resp.success) {
      OkToast.showToast('已保存'.tr);
      Get.find<ContactsLogic>().refreshFriendList();
      // PP-036：留在资料页，备注 cell 就地更新（照稿 renderProfile 就地重渲染）
      setState(() => _f = _f.copyWith(remark: value));
    } else {
      OkToast.showToast(resp.message ?? '设置备注失败'.tr, err: true);
    }
  }

  void _startChat(Friend f) {
    final logic = Get.find<ContactsLogic>();
    final conversation = Conversation(
      name: f.displayName,
      headImage: f.friendAvatar ?? 'assets/other_headImage.png',
      lastMessage: '',
      timestamp: DateTime.now().toString(),
      userId: logic.appData.user.value.id,
      unreadCount: 0,
      targetUserId: f.friendId,
      targetUserName: f.displayName,
      targetUserAvatar: f.friendAvatar,
      chatId: null,
    );
    Get.toNamed(RouterName.chat, arguments: conversation);
  }

  /// 删除好友（CH7W-044）：底部 danger cell → OkAlert.danger 确认 →
  /// 调删除接口 → 刷新通讯录并返回。服务端为双向解除，无撤销接口
  /// （本地回滚兜底见 contacts_logic.restoreFriend）。
  Future<void> _deleteFriend(BuildContext context, Friend f) async {
    final confirmed = await OkAlert.danger(
      context,
      title: '删除好友'.tr,
      body: '删除后，你将不再和「@name」是好友关系'.trParams({'name': f.displayName}),
    );
    if (confirmed != true) return;
    final resp = await FriendService().deleteFriend(
      _appData.user.value.id,
      f.friendId,
    );
    if (resp.success) {
      // 先返回再 toast：toast 也是路由，后弹会被 Get.back 误弹掉（页面卡住）
      if (context.mounted) Get.back(result: true);
      OkToast.showToast('已删除'.tr);
      Get.find<ContactsLogic>().refreshFriendList();
    } else {
      OkToast.showToast(resp.message ?? '删除好友失败'.tr, err: true);
    }
  }

  /// 音视频通话入口：弹二选（语音通话/视频通话），按选择发起对应媒体类型
  /// （ch7w CH7W-013：原固定语音无视频入口，文案与行为不符）
  Future<void> _showCallTypeSheet(BuildContext context, Friend f) async {
    final index = await OkSheet.show(
      context,
      actions: [
        OkSheetAction(label: '语音通话'.tr, icon: Icons.call_outlined),
        OkSheetAction(label: '视频通话'.tr, icon: Icons.videocam_outlined),
      ],
    );
    if (index == null) return;
    await _startCall(f, index == 0 ? 2 : 1);
  }

  /// 复核1-P2：权限永久拒绝时引导去系统设置（对齐 chat_logic 同款交互）
  void _showPermissionSettingsDialog(String permissionName) {
    Get.dialog(
      AlertDialog(
        title: Text('@name权限被拒绝'.trParams({'name': permissionName})),
        content: Text('请在系统设置中开启@name权限，以使用通话功能'
            .trParams({'name': permissionName})),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text('取消'.tr)),
          TextButton(
            onPressed: () {
              Get.back();
              openAppSettings();
            },
            child: Text('去设置'.tr),
          ),
        ],
      ),
    );
  }

  /// 音视频通话（按 mediaType：1=视频 2=语音）：复用已有 call 路由全流程
  /// （权限→建会话→token→信令→通话页）
  Future<void> _startCall(Friend f, int mediaType) async {
    final currentUserId = _appData.user.value.id;
    try {
      // 0. 麦克风权限
      final mic = await Permission.microphone.request();
      if (!mic.isGranted) {
        if (mic.isPermanentlyDenied) {
          // 复核1-P2：永久拒绝给设置引导，否则每次点击只剩 toast 死锁
          _showPermissionSettingsDialog('麦克风'.tr);
        } else {
          OkToast.showToast('需要麦克风权限才能通话'.tr, err: true);
        }
        return;
      }
      // 0.5 视频通话额外校验摄像头权限（对齐 chat_logic._checkCallPermissions）
      if (mediaType == 1) {
        final cam = await Permission.camera.request();
        if (!cam.isGranted) {
          if (cam.isPermanentlyDenied) {
            _showPermissionSettingsDialog('摄像头'.tr);
          } else {
            OkToast.showToast('需要摄像头权限才能视频通话'.tr, err: true);
          }
          return;
        }
      }
      // 1. 创建通话会话
      final session = await CallService.initiateCall(f.friendId, mediaType);
      final sessionIdInt = int.tryParse(session.callId);
      if (sessionIdInt == null || sessionIdInt == 0) {
        OkToast.showToast('通话失败，会话标识异常，请重试'.tr, err: true);
        return;
      }
      // 2. LiveKit token
      final tokenResp = await CallService.getToken(
        session.roomName!,
        currentUserId,
      );
      // 3. 通话信令
      IMSDKManager.to.sendCallOffer(
        sessionId: session.callId,
        fromUserId: currentUserId,
        toUserId: f.friendId,
        callType: mediaType,
        roomName: session.roomName!,
        fromUserName: _appData.user.value.userName,
        fromUserAvatar: _appData.user.value.avatar ?? '',
      );
      // 4. 通话页（ch7w CH7W-015：携带对端头像，通话页头像渲染用）
      await Get.toNamed(
        RouterName.videoCall,
        arguments: {
          'wsUrl': tokenResp.wsUrl,
          'token': tokenResp.token,
          'roomName': tokenResp.roomName,
          'remoteUserId': f.friendId,
          'remoteUserName': f.displayName,
          'remoteAvatar': f.friendAvatar ?? '',
          'isCaller': true,
          'mediaType': mediaType,
          'sessionId': sessionIdInt,
        },
      );
    } catch (_) {
      OkToast.showToast('网络异常，发起通话失败'.tr, err: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _f;
    final displayName = f.displayName;
    final blocked = f.blackFlag == true;
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('资料'.tr, style: OkTextStyles.title),
        centerTitle: true,
      ),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          // 居中大头像 + 名字 + 性别（照稿 .prof-head：88 方头像、20 w600 名字、性别小图标）
          Container(
            color: OkColors.surface,
            padding: const EdgeInsets.fromLTRB(
              OkSpacing.s16,
              OkSpacing.s24 + 4,
              OkSpacing.s16,
              OkSpacing.s24 - 2,
            ),
            child: Column(
              children: [
                OkAvatar(
                  name: displayName,
                  imageUrl: f.friendAvatar,
                  size: OkAvatarSize.hero,
                  square: true,
                ),
                const SizedBox(height: OkSpacing.s12 - 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayName,
                      style: OkTextStyles.display.copyWith(fontSize: 20),
                    ),
                    if (f.sexText != '未知') ...[
                      const SizedBox(width: OkSpacing.s4 + 2),
                      Icon(
                        f.sexText == '女' ? Icons.female : Icons.male,
                        size: 14,
                        // 照稿：女粉（av-4）、男蓝（av-1）
                        color: f.sexText == '女' ? OkColors.pink : OkColors.blue,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          // 双操作按钮（照稿 .prof-acts：发消息 primary / 音视频通话 secondary，等宽 44 高）
          Padding(
            padding: const EdgeInsets.all(OkSpacing.s16),
            child: Row(
              children: [
                Expanded(
                  child: _ProfileButton(
                    label: blocked ? '已拉黑，无法发消息'.tr : '发消息'.tr,
                    icon: Icons.chat_outlined,
                    primary: true,
                    onTap: blocked ? null : () => _startChat(f),
                  ),
                ),
                const SizedBox(width: OkSpacing.s12),
                Expanded(
                  // ch7w CH7W-014：拉黑好友音视频通话同款禁用（与发消息按钮一致）
                  child: _ProfileButton(
                    label: blocked ? '已拉黑，无法通话'.tr : '音视频通话'.tr,
                    icon: Icons.call_outlined,
                    primary: false,
                    onTap: blocked
                        ? null
                        : () => _showCallTypeSheet(context, f),
                  ),
                ),
              ],
            ),
          ),
          // 信息 cell 组（照稿 .cell：备注和标签可点 / 性别 / 个性签名（PP-039））
          Container(
            color: OkColors.surface,
            child: Column(
              children: [
                _InfoCell(
                  label: '备注和标签'.tr,
                  value: (f.remark ?? '').trim().isNotEmpty
                      ? f.remark!
                      : '设置备注'.tr,
                  showChevron: true,
                  onTap: () => _editRemark(context, f),
                ),
                _InfoCell(label: '性别'.tr, value: f.sexText),
                // PP-039：照稿 2467 行的个性签名 cell，未设置时照稿占位文案
                _InfoCell(
                  label: '个性签名'.tr,
                  value: (f.personSign ?? '').trim().isNotEmpty
                      ? f.personSign!
                      : '这个人很懒，什么都没留下'.tr,
                ),
                _InfoCell(label: 'OkIM 号'.tr, value: f.friendId, isLast: true),
                // 照稿另有 地区/背景音乐/匿名提问箱 cell，模型暂无字段，登记未做
              ],
            ),
          ),
          // 删除好友（CH7W-044：底部 danger cell，红字居中）
          Container(
            margin: const EdgeInsets.only(top: OkSpacing.s12),
            color: OkColors.surface,
            child: _DangerCell(
              label: '删除好友'.tr,
              onTap: () => _deleteFriend(context, f),
            ),
          ),
        ],
      ),
    );
  }
}

/// 危险操作 cell（照稿 .cell.danger：红字居中，底部 hairline）
class _DangerCell extends StatelessWidget {
  const _DangerCell({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: OkColors.divider, width: 0.5),
          ),
        ),
        child: Text(
          label,
          style: OkTextStyles.body.copyWith(
            color: OkColors.danger,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// 双操作按钮（照稿 .ok-btn.l：44 高 r8；primary 主色 / secondary 灰底）
class _ProfileButton extends StatelessWidget {
  const _ProfileButton({
    required this.label,
    required this.icon,
    required this.primary,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final bg = !enabled
        ? OkColors.primaryDisabled
        : primary
        ? OkColors.primary
        : OkColors.bgNav;
    final fg = !enabled || primary
        ? OkColors.textInverse
        : OkColors.textPrimary;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: fg),
              const SizedBox(width: OkSpacing.s4 + 2),
              Text(
                label,
                style: OkTextStyles.body.copyWith(
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 信息 cell（照稿 .cell.grow-label：16 label + 14 灰值 + chev）
class _InfoCell extends StatelessWidget {
  const _InfoCell({
    required this.label,
    required this.value,
    this.showChevron = false,
    this.onTap,
    this.isLast = false,
  });

  final String label;
  final String value;
  final bool showChevron;
  final VoidCallback? onTap;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.symmetric(horizontal: OkSpacing.s16),
        decoration: BoxDecoration(
          color: OkColors.surface,
          border: isLast
              ? const Border(
                  bottom: BorderSide(color: OkColors.divider, width: 0.5),
                )
              : const Border(
                  top: BorderSide(color: OkColors.divider, width: 0.5),
                ),
        ),
        child: Row(
          children: [
            Expanded(child: Text(label, style: OkTextStyles.body)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: OkTextStyles.secondary.copyWith(
                  color: OkColors.textSecondary,
                ),
              ),
            ),
            if (showChevron)
              const Padding(
                padding: EdgeInsets.only(left: OkSpacing.s4),
                child: Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: OkColors.textTertiary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
