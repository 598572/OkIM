import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'activity_detail_controller.dart';

class ActivityDetailView extends GetView<ActivityDetailController> {
  const ActivityDetailView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('活动详情'.tr), centerTitle: true),
      body: Obx(() {
        if (controller.isLoading.value && controller.activity.value == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final a = controller.activity.value;
        if (a == null) return Center(child: Text('活动不存在'.tr));

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(a.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              _infoRow(Icons.category, '类型'.tr, _getTypeLabel(a.activityType)),
              _infoRow(Icons.location_on, '地点'.tr, a.location ?? '未指定'.tr),
              _infoRow(Icons.access_time, '时间'.tr, a.activityTime),
              _infoRow(Icons.people, '参加人数'.tr,
                  '@num人'.trParams({'num': '${a.joinedCount}${a.maxMembers > 0 ? "/${a.maxMembers}" : ""}'})),
              if (a.distance > 0)
                _infoRow(Icons.near_me, '距离'.tr, '${a.distance.toStringAsFixed(1)}km'),
              const SizedBox(height: 16),
              if (a.description != null && a.description!.isNotEmpty) ...[
                Text('活动描述'.tr, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text(a.description!, style: const TextStyle(fontSize: 14, height: 1.6)),
              ],
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: controller.toggleJoin,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: controller.isJoined.value ? Colors.grey : Colors.purple,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(
                    controller.isJoined.value ? '取消参加'.tr : '参加活动'.tr,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Colors.grey[600]),
          const SizedBox(width: 8),
          Text('$label: ', style: TextStyle(color: Colors.grey[600])),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }

  String _getTypeLabel(int type) {
    // 按 int 类型码派发（非按文案派发），展示文案走 .tr
    final labels = {
      1: '广场舞'.tr,
      2: '太极'.tr,
      3: '钓鱼'.tr,
      4: '聚餐'.tr,
      5: '旅游'.tr,
      6: '其他'.tr,
    };
    return labels[type] ?? '其他'.tr;
  }
}
