import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 添加群成员好友选择器（群信息页加号 / 群成员页右上角加号共用）。
///
/// 加载操作人自己的好友列表，排除已在群中的成员，弹多选对话框。
/// 返回选中的 userIds；用户取消或无可添加好友时返回空列表。
Future<List<String>> showAddMemberPicker({
  required bool isOwner,
  required bool isAdmin,
  required List<Map<String, dynamic>> memberList,
}) async {
  if (!isOwner && !isAdmin) {
    Get.snackbar('提示'.tr, '只有群主或管理员可以添加成员'.tr);
    return const [];
  }

  final friends = await UserApi.getFriendList();
  if (friends.isEmpty) {
    Get.snackbar('提示'.tr, '暂无好友可添加'.tr);
    return const [];
  }

  final existingIds = memberList
      .map((m) => m['userId']?.toString() ?? '')
      .toSet();
  final availableFriends = friends
      .where((f) => !existingIds.contains(f.userId))
      .toList();

  if (availableFriends.isEmpty) {
    Get.snackbar('提示'.tr, '所有好友都已在群中'.tr);
    return const [];
  }

  final selectedIds = <String>{};
  var confirmed = false;

  await showDialog(
    context: Get.context!,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text('添加群成员'.tr),
        content: SizedBox(
          width: double.maxFinite,
          height: 400,
          child: ListView.builder(
            itemCount: availableFriends.length,
            itemBuilder: (context, index) {
              final friend = availableFriends[index];
              final isSelected = selectedIds.contains(friend.userId);
              final avatarUrl =
                  (friend.headImage?.isNotEmpty == true &&
                          friend.headImage!.startsWith('http'))
                      ? friend.headImage
                      : null;
              return CheckboxListTile(
                value: isSelected,
                // CH7W-065：OkAvatar 收编，取色统一 avatarColorFor
                secondary: OkAvatar(
                  name: friend.userName,
                  imageUrl: avatarUrl,
                  size: OkAvatarSize.l,
                ),
                title: Text(friend.userName),
                subtitle: Text(
                  friend.userId,
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
                onChanged: (checked) {
                  setState(() {
                    if (checked == true) {
                      selectedIds.add(friend.userId);
                    } else {
                      selectedIds.remove(friend.userId);
                    }
                  });
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text('取消'.tr)),
          TextButton(
            onPressed: () {
              confirmed = true;
              Get.back();
            },
            child: Text('确定(@x)'.trParams({'x': '${selectedIds.length}'})),
          ),
        ],
      ),
    ),
  );

  return confirmed ? selectedIds.toList() : const [];
}
