import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/character_utils.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'circle_detail_controller.dart';

class CircleDetailView extends GetView<CircleDetailController> {
  const CircleDetailView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('圈子详情'.tr), centerTitle: true),
      body: Obx(() {
        if (controller.isLoading.value && controller.circle.value == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final circle = controller.circle.value;
        if (circle == null) return Center(child: Text('圈子不存在'.tr));

        return Column(
          children: [
            // 顶部信息卡
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              color: Colors.white,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: ColoredBox(
                            color: Theme.of(context).colorScheme.primary,
                            child: circle.icon != null
                                ? Image(
                                    image: NetworkImage(
                                        ApiConstants.getFullAvatarUrl(
                                            circle.icon)),
                                    fit: BoxFit.cover,
                                  )
                                : Center(
                                    child: Text(
                                      firstChar(circle.name),
                                      style: TextStyle(
                                        fontSize: 24,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onPrimary,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(circle.name,
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 4),
                            Text('${circle.memberCount}成员 · ${circle.postCount}帖子',
                                style: TextStyle(fontSize: 13, color: Colors.grey[600])),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        onPressed: controller.toggleJoin,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: controller.isJoined.value ? Colors.grey : Colors.purple,
                          foregroundColor: Colors.white,
                        ),
                        child: Text(controller.isJoined.value ? '已加入'.tr : '加入'.tr),
                      ),
                    ],
                  ),
                  if (circle.description != null && circle.description!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(circle.description!, style: TextStyle(fontSize: 14, color: Colors.grey[700])),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            // Tab栏
            TabBar(
              controller: controller.tabController,
              tabs: const [Tab(text: '帖子'), Tab(text: '成员')],
            ),
            // Tab内容
            Expanded(
              child: TabBarView(
                controller: controller.tabController,
                children: [
                  // 帖子列表
                  Obx(() => ListView.builder(
                    itemCount: controller.posts.length,
                    itemBuilder: (_, i) {
                      final post = controller.posts[i];
                      return ListTile(
                        title: Text(post.content, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${post.nickname} · ${post.likeCount}赞 ${post.commentCount}评论',
                            style: TextStyle(fontSize: 12, color: Colors.grey[600])),
                      );
                    },
                  )),
                  // 成员列表
                  Obx(() => ListView.builder(
                    itemCount: controller.members.length,
                    itemBuilder: (_, i) {
                      final m = controller.members[i];
                      return ListTile(
                        // CH7W-065：OkAvatar 收编，取色统一 avatarColorFor
                        leading: OkAvatar(
                          name: m.nickname,
                          imageUrl: m.avatar != null
                              ? ApiConstants.getFullAvatarUrl(m.avatar)
                              : null,
                          size: OkAvatarSize.l,
                        ),
                        title: Text(m.nickname),
                        trailing: Text(
                          m.role == 2 ? '圈主' : m.role == 1 ? '管理员' : '成员',
                          style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                        ),
                      );
                    },
                  )),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}
