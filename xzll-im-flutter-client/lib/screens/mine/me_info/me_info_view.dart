import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/controllers/profile_controller.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';

/// 个人信息页（照稿 s-meinfo / renderMeInfo）：两组白卡 cell。
/// 昵称走 ProfileController.updateUserInfo（改后同步 s-me）；
/// 个性签名服务端持久化（走查 7 轮），SharedPreferences 作缓存。
class MeInfoView extends StatefulWidget {
  const MeInfoView({super.key});

  @override
  State<MeInfoView> createState() => _MeInfoViewState();
}

class _MeInfoViewState extends State<MeInfoView> {
  ProfileController get controller => Get.find<ProfileController>();
  int _signVersion = 0;

  static const String _signKey = 'okim_my_sign';

  /// 默认签名（展示兜底文案，随语言翻译）
  static String get _defaultSign => '保持热爱，奔赴山海'.tr;

  Future<void> _editNickname(BuildContext context) async {
    final user = controller.testUserInfo ?? controller.userInfo.value;
    if (user == null) return;
    final current =
        controller.displayUserFullName.value ?? user.userFullName ?? '';
    final v = await OkSheet.showInput(context,
        title: '修改昵称'.tr, hint: '输入新昵称'.tr, initialValue: current);
    if (v == null || v.isEmpty) return;
    // 走查9轮：updateUserInfo 内部失败已弹 snackbar，这里只在成功时 toast 成功
    await controller.updateUserInfo(user.userName, v);
  }

  Future<void> _editSign(BuildContext context, String current) async {
    final v = await OkSheet.showInput(context,
        title: '个性签名'.tr, hint: '写点什么介绍自己…'.tr, initialValue: current);
    if (v == null || v.isEmpty) return;
    // 服务端持久化（走查 7 轮）；成功才写本地缓存
    var ok = false;
    try {
      final appData = Get.find<AppData>();
      final resp = await http.put(
        Uri.parse(ApiConstants.updateUserProfile),
        headers: {
          ...appData.getAuthHeaders(),
          'Content-Type': 'application/json',
        },
        body: json.encode({'personSign': v}),
      );
      final parsed =
          resp.statusCode == 200 ? json.decode(resp.body) : null;
      ok = parsed is Map && parsed['code'] == 1;
    } catch (_) {}
    if (!ok) {
      OkToast.showToast('签名保存失败，请重试'.tr, err: true);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_signKey, v);
    OkToast.showToast('签名已更新'.tr);
    setState(() => _signVersion++);
  }

  Future<void> _pickGender(BuildContext context) async {
    final i = await OkSheet.showActions(context,
        title: '性别'.tr,
        actions: [
          OkSheetAction(label: '男'.tr),
          OkSheetAction(label: '女'.tr),
        ]);
    if (i == null) return;
    // 走查9轮：原只弹 toast 假成功零持久化——接入服务端 sex 字段
    final ok = await controller.updateSex(i == 0 ? 1 : 0);
    if (ok) {
      OkToast.showToast('已设置为 @sex'.trParams(
          {'sex': i == 0 ? '男'.tr : '女'.tr}));
      setState(() {});
    } else {
      OkToast.showToast('设置失败，请稍后再试'.tr, err: true);
    }
  }

  void _pickAvatar() {
    Get.dialog(
      AlertDialog(
        title: Text('选择头像'.tr),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: Text('拍照'.tr),
              onTap: () {
                Get.back();
                controller.uploadAvatar(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: Text('从相册选择'.tr),
              onTap: () {
                Get.back();
                controller.uploadAvatar(ImageSource.gallery);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('个人信息'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Obx(() {
        // CH7W-060 第二实例：Obx 靠惰性订阅工作——这里若写
        // `testUserInfo ?? userInfo.value`，testUserInfo 从首页起非空，
        // `??` 短路使 userInfo.value 整个生命周期未被读取 → 本 Obx 根本
        // 订阅不到 userInfo，上传成功后控制器的通知无人接收，旧头像
        // 挂到重进。渲染源必须是 Rx（控制器保证通知发出时 testUserInfo
        // 已同步为新值），testUserInfo 只留给非响应式的命令式流程读取。
        final user =
            controller.userInfo.value ?? const UserInfo(userId: '', userName: '');
        final name = controller.displayUserFullName.value ??
            user.userFullName ??
            user.userName;
        return FutureBuilder<String>(
          key: ValueKey(_signVersion),
          future: _loadSign(),
          builder: (context, snap) {
            final sign = snap.data ?? _defaultSign;
            return ListView(
              children: [
                _Group(children: [
                  _cell(
                    leading: '头像'.tr,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OkAvatar(
                          name: user.userFullName ?? user.userName,
                          imageUrl: user.headImage,
                          size: OkAvatarSize.xl,
                        ),
                        const _Chev(),
                      ],
                    ),
                    onTap: _pickAvatar,
                  ),
                  _cell(
                    leading: '昵称'.tr,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(name, style: OkTextStyles.secondary),
                        const _Chev(),
                      ],
                    ),
                    onTap: () => _editNickname(context),
                  ),
                  _cell(
                    leading: 'OkIM 号'.tr,
                    trailing: Text(user.userName,
                        style: OkTextStyles.secondary),
                  ),
                  _cell(
                    leading: '性别'.tr,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_sexText(user.sex), style: OkTextStyles.secondary),
                        const _Chev(),
                      ],
                    ),
                    onTap: () => _pickGender(context),
                  ),
                ]),
                const SizedBox(height: OkSpacing.s8),
                _Group(children: [
                  _cell(
                    leading: '个性签名'.tr,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: Text(sign,
                              style: OkTextStyles.secondary,
                              overflow: TextOverflow.ellipsis),
                        ),
                        const _Chev(),
                      ],
                    ),
                    onTap: () => _editSign(context, sign),
                  ),
                  _cell(
                    leading: '我的二维码'.tr,
                    trailing: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.qr_code_2,
                            size: 20, color: OkColors.textTertiary),
                        _Chev(),
                      ],
                    ),
                    onTap: () => Get.toNamed(RouterName.myQrcode),
                  ),
                ]),
              ],
            );
          },
        );
      }),
    );
  }

  static String _sexText(int? sex) {
    // 按服务端 int 枚举派发（非按文案派发），仅展示文案走 .tr
    switch (sex) {
      case 0:
        return '女'.tr;
      case 1:
        return '男'.tr;
      case 2:
        return '其他'.tr;
      default:
        return '未设置'.tr;
    }
  }

  /// 签名读取：本地缓存优先，无缓存再拉服务端 profile/me（走查 7 轮：重装恢复）
  static Future<String> _loadSign() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(_signKey);
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      if (!Get.isRegistered<AppData>()) return _defaultSign;
      final appData = Get.find<AppData>();
      final resp = await http.get(
        Uri.parse(ApiConstants.getUserProfile),
        headers: appData.getAuthHeaders(),
      );
      if (resp.statusCode != 200) return _defaultSign;
      final parsed = json.decode(resp.body);
      if (parsed is Map && parsed['code'] == 1 && parsed['data'] is Map) {
        final sign = parsed['data']['personSign']?.toString() ?? '';
        if (sign.trim().isNotEmpty) {
          await prefs.setString(_signKey, sign);
          return sign;
        }
      }
    } catch (_) {}
    return _defaultSign;
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.surface,
      child: Column(children: children),
    );
  }
}

Widget _cell({
  required String leading,
  required Widget trailing,
  VoidCallback? onTap,
}) {
  return InkWell(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(
          horizontal: OkSpacing.s16, vertical: 12),
      decoration: const BoxDecoration(
        border: Border(
            bottom: BorderSide(color: OkColors.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          Text(leading, style: OkTextStyles.body),
          const Spacer(),
          trailing,
        ],
      ),
    ),
  );
}

class _Chev extends StatelessWidget {
  const _Chev();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(left: OkSpacing.s4),
      child: Icon(Icons.chevron_right, size: 16, color: OkColors.textTertiary),
    );
  }
}
