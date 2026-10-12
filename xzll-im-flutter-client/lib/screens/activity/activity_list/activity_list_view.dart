import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'activity_list_controller.dart';

class ActivityListView extends GetView<ActivityListController> {
  const ActivityListView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('活动'.tr),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: controller.goToCreate,
          ),
        ],
      ),
      body: Column(
        children: [
          // PP-074：原「活动类型」筛选 chips 已下线。
          // `selectType` 只重置分页，loadActivities 从不把类型传给接口
          // （SocialService.getActivityList 无 type 参数、服务端 /list 也无该入参）
          // —— 选任何分类都返回同一份全部活动，属**假筛选**，不该提供。
          // 若以后要真筛选，需服务端先加 type 入参（跨端改动）。
          Expanded(
            child: Obx(() {
              if (controller.isLoading.value && controller.activities.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              if (controller.activities.isEmpty) {
                return Center(child: Text('暂无活动'.tr));
              }
              return RefreshIndicator(
                onRefresh: controller.refresh,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notif) {
                    if (notif.metrics.pixels >= notif.metrics.maxScrollExtent - 100) {
                      controller.loadActivities();
                    }
                    return false;
                  },
                  child: ListView.builder(
                    itemCount: controller.activities.length,
                    itemBuilder: (_, index) {
                      final a = controller.activities[index];
                      return Card(
                        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: ListTile(
                          contentPadding: const EdgeInsets.all(12),
                          title: Text(a.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 4),
                              if (a.location != null)
                                Text('地点: @loc'.trParams({'loc': a.location!}), style: TextStyle(fontSize: 13, color: Colors.grey[600])),
                              Text('时间: @time'.trParams({'time': a.activityTime}),
                                  style: TextStyle(fontSize: 13, color: Colors.grey[600])),
                              Text('@num人参加'.trParams({
                                'num': '${a.joinedCount}/${a.maxMembers > 0 ? a.maxMembers : '不限'.tr}'
                              }),
                                  style: TextStyle(fontSize: 13, color: Colors.grey[600])),
                            ],
                          ),
                          trailing: a.isJoined
                              ? Text('已参加'.tr, style: TextStyle(color: Colors.green, fontSize: 13))
                              : null,
                          onTap: () => controller.goToDetail(a.id),
                        ),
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
