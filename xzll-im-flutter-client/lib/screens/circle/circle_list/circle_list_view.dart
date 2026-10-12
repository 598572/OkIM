import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/screens/chat/utils/character_utils.dart';
import 'circle_list_controller.dart';

class CircleListView extends GetView<CircleListController> {
  const CircleListView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('圈子广场'.tr),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.add_circle_outline),
            onPressed: controller.goToCreate,
          ),
        ],
      ),
      body: Column(
        children: [
          // 分类Tab
          SizedBox(
            height: 44,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: CircleListController.categories.length,
              itemBuilder: (_, index) {
                final cat = CircleListController.categories[index];
                return Obx(() => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(cat),
                    selected: controller.currentCategory.value == (cat == '全部' ? '' : cat),
                    onSelected: (_) => controller.selectCategory(cat),
                  ),
                ));
              },
            ),
          ),
          const Divider(height: 1),
          // 圈子列表
          Expanded(
            child: Obx(() {
              if (controller.isLoading.value && controller.circles.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (controller.circles.isEmpty) {
                return Center(child: Text('暂无圈子'.tr));
              }
              return RefreshIndicator(
                onRefresh: controller.refresh,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notif) {
                    if (notif.metrics.pixels >= notif.metrics.maxScrollExtent - 100) {
                      controller.loadCircles();
                    }
                    return false;
                  },
                  child: ListView.builder(
                    itemCount: controller.circles.length,
                    itemBuilder: (_, index) {
                      final circle = controller.circles[index];
                      return ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 48,
                            height: 48,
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
                                          fontSize: 20,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onPrimary,
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                        ),
                        title: Text(circle.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          '${circle.memberCount}成员 · ${circle.postCount}帖子',
                          style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                        ),
                        trailing: Text(circle.category,
                            style: TextStyle(fontSize: 12, color: Colors.grey[500])),
                        onTap: () => controller.goToDetail(circle.id),
                      );
                    },
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}
