import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/utils/member_display_name.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'group_members_logic.dart';

class GroupMembersView extends GetView<GroupMembersLogic> {
  const GroupMembersView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        title: Obx(() => Text(
            '群成员(@x)'.trParams({'x': '${controller.memberList.length}'}))),
        centerTitle: true,
        actions: [
          // 添加成员按钮
          if (controller.isOwner || controller.isAdmin)
            IconButton(
              icon: const Icon(Icons.person_add),
              onPressed: controller.goToAddMembers,
            ),
        ],
      ),
      body: Column(
        children: [
          // 搜索栏
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              onChanged: controller.updateSearchKeyword,
              decoration: InputDecoration(
                hintText: '搜索群成员'.tr,
                hintStyle: TextStyle(color: Colors.grey[400]),
                prefixIcon: const Icon(Icons.search, color: Colors.grey),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                filled: true,
                fillColor: Colors.grey[100],
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
          ),

          // 成员列表
          Expanded(
            child: Obx(() {
              if (controller.isLoading.value) {
                return const Center(child: CircularProgressIndicator());
              }

              final members = controller.filteredMemberList;
              if (members.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.people_outline, size: 64, color: Colors.grey[300]),
                      const SizedBox(height: 16),
                      Text(
                        controller.searchKeyword.isEmpty ? '暂无成员'.tr : '未找到匹配的成员'.tr,
                        style: TextStyle(color: Colors.grey[500]),
                      ),
                    ],
                  ),
                );
              }

              return RefreshIndicator(
                onRefresh: controller.loadGroupMembers,
                child: ListView.builder(
                  itemCount: members.length,
                  itemBuilder: (context, index) {
                    final member = members[index];
                    final memberId = member['userId']?.toString() ?? '';
                    final nickname = memberDisplayName(member);
                    final role = member['memberRole'] as int? ?? 3;
                    final muteFlag = member['muteFlag'] as int? ?? 0;
                    final headImage = member['headImage']?.toString() ?? '';
                    final isCurrentUser = memberId == controller.currentUserId;

                    return ListTile(
                      leading: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // CH7W-065：OkAvatar 收编（取色统一 avatarColorFor，
                          // 角色色兜底不再内联；禁言徽标 Stack 装饰保留）
                          OkAvatar(
                            name: nickname,
                            imageUrl: headImage,
                            size: OkAvatarSize.xl,
                          ),
                          // feat-group-permissions：被禁言成员头像右下角禁言徽标
                          if (muteFlag == 1)
                            Positioned(
                              right: -4,
                              bottom: -4,
                              child: Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.grey.shade300,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.mic_off,
                                  size: 12,
                                  color: Colors.red,
                                ),
                              ),
                            ),
                        ],
                      ),
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              nickname,
                              style: const TextStyle(fontWeight: FontWeight.w500),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isCurrentUser) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.blue.withOpacity(0.1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            child: Text(
                              '我'.tr,
                              style: const TextStyle(
                                fontSize: 10,
                                color: Colors.blue,
                              ),
                            ),
                            ),
                          ],
                        ],
                      ),
                      subtitle: role != 3
                          ? Text(
                              controller.getRoleLabel(role),
                              style: TextStyle(
                                fontSize: 12,
                                color: controller.getRoleColor(role),
                              ),
                            )
                          : null,
                      trailing: (controller.isOwner || (controller.isAdmin && role == 3)) && !isCurrentUser && role != 1
                          ? IconButton(
                              icon: const Icon(Icons.more_vert, color: Colors.grey),
                              onPressed: () => controller.showMemberActionMenu(member),
                            )
                          : null,
                      onTap: () => controller.showMemberActionMenu(member),
                    );
                  },
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}
