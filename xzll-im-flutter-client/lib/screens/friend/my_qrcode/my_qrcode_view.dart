import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/utils/qr_payload.dart';

/// 我的二维码（照稿 s-qr：白底 hero 居中卡片，头像白描边压顶 +
/// 二维码 158 + 名字 + OkIM 号 + 底部提示语）。
///
/// 二维码内容为协议串 `xzllim://user/{userId}`（见 qr_payload.dart）。
class MyQrcodeView extends StatelessWidget {
  const MyQrcodeView({super.key, this.userId, this.nickname, this.accountName});

  /// 可注入参数（widget test 用）；不传则读当前登录用户
  final String? userId;
  final String? nickname;
  final String? accountName;

  @override
  Widget build(BuildContext context) {
    // 参数齐全（widget test）时不触碰 Get 容器
    final user = userId == null ? Get.find<AppData>().user.value : null;
    final uid = userId ?? user!.id;
    // CH7W-030：User 模型无昵称字段（只有 userName），登录态下 userName 与
    // OkIM 号同源，名字行会两行重复 → 仅显式注入 nickname 时展示名字行，
    // 否则只留账号行（对齐微信二维码页「昵称 + 微信号」两行不重复）
    final name = nickname;
    // CH7W-056：空串不回落（旧 `?? uid` 只对 null 生效）→ OkIM 号显示为空
    final account = qrcodeAccount(accountName, user?.userName, uid);

    return Scaffold(
      backgroundColor: OkColors.surface,
      appBar: AppBar(
        title: Text('我的二维码'.tr, style: OkTextStyles.title),
        centerTitle: true,
        backgroundColor: OkColors.surface,
      ),
      body: LayoutBuilder(builder: (context, constraints) {
        // 二维码卡片加宽：屏宽 - 64（两侧各 32 边距），不再固定 230 窄卡
        final cardWidth = constraints.maxWidth - 64;
        // 走查 8 轮：去掉压卡片的头像、整卡水平垂直居中
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 二维码卡片（照稿 .qr-card：bgPage 底、0.5 描边、r14，宽度=屏宽-64）
              Container(
                width: cardWidth,
                padding: const EdgeInsets.fromLTRB(14, 24, 14, 20),
                decoration: BoxDecoration(
                  color: OkColors.bgPage,
                  borderRadius: BorderRadius.circular(OkRadius.r16 - 2),
                  border: Border.all(color: OkColors.divider, width: 0.5),
                ),
                child: Column(
                  children: [
                    QrImageView(
                      data: buildUserQrPayload(uid),
                      version: QrVersions.auto,
                      // 走查 4/5/6 轮：158 偏小，放大到 188 更醒目
                      size: 188,
                      backgroundColor: OkColors.bgPage,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: OkColors.textPrimary,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: OkColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: OkSpacing.s12 - 2),
                    // 名字行：仅显式注入 nickname 时展示（CH7W-030 防两行重复）
                    if (name != null && name.isNotEmpty)
                      Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: OkTextStyles.title),
                    if (name != null && name.isNotEmpty)
                      const SizedBox(height: OkSpacing.s4),
                    Text('OkIM 号：@account'.trParams({'account': account}),
                        style: OkTextStyles.caption
                            .copyWith(color: OkColors.textTertiary)),
                  ],
                ),
              ),
              const SizedBox(height: OkSpacing.s12 + 2),
              // 提示语（照稿 .qr-tip）
              Text('扫一扫上面的二维码，加我为好友'.tr,
                  style: OkTextStyles.caption
                      .copyWith(color: OkColors.textTertiary)),
            ],
          ),
        );
        },
      ),
    );
  }
}

/// 二维码页账号行取值：accountName 优先，空串回落 userName，再空兜底 uid。
/// CH7W-056：旧逻辑 `accountName ?? user?.userName ?? uid` 对空串不生效——
/// 冷启动后 userName 为 '' 时 OkIM 号直接显示为空。
String qrcodeAccount(String? accountName, String? userName, String uid) {
  if (accountName != null && accountName.isNotEmpty) return accountName;
  if (userName != null && userName.isNotEmpty) return userName;
  return uid;
}
