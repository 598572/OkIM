import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'activity_create_controller.dart';

class ActivityCreateView extends GetView<ActivityCreateController> {
  const ActivityCreateView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('发起活动'.tr), centerTitle: true),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: controller.titleController,
              decoration: InputDecoration(
                labelText: '活动标题'.tr,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.title),
              ),
            ),
            const SizedBox(height: 16),
            Text('活动类型'.tr, style: TextStyle(fontSize: 14, color: Colors.grey[700])),
            const SizedBox(height: 8),
            Obx(() => Wrap(
              spacing: 8,
              children: ActivityCreateController.activityTypes.map((item) {
                return ChoiceChip(
                  label: Text((item['label'] as String).tr),
                  selected: controller.activityType.value == item['value'],
                  onSelected: (_) => controller.activityType(item['value'] as int),
                );
              }).toList(),
            )),
            const SizedBox(height: 16),
            TextField(
              controller: controller.descriptionController,
              decoration: InputDecoration(
                labelText: '活动描述（选填）'.tr,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.description),
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller.locationController,
              decoration: InputDecoration(
                labelText: '活动地点（选填）'.tr,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.location_on),
              ),
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () async {
                final date = await showDatePicker(
                  context: context,
                  initialDate: DateTime.now().add(const Duration(days: 1)),
                  firstDate: DateTime.now(),
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                );
                if (date != null) {
                  final time = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay.now(),
                  );
                  if (time != null) {
                    controller.setActivityTime(DateTime(
                      date.year, date.month, date.day, time.hour, time.minute,
                    ));
                  }
                }
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: '活动时间'.tr,
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.access_time),
                ),
                child: Obx(() => Text(
                  controller.activityTime.value != null
                      ? '${controller.activityTime.value!.year}-${controller.activityTime.value!.month.toString().padLeft(2, '0')}-${controller.activityTime.value!.day.toString().padLeft(2, '0')} ${controller.activityTime.value!.hour.toString().padLeft(2, '0')}:${controller.activityTime.value!.minute.toString().padLeft(2, '0')}'
                      : '请选择时间'.tr,
                  style: TextStyle(
                    color: controller.activityTime.value != null ? Colors.black : Colors.grey,
                  ),
                )),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller.maxMembersController,
              decoration: InputDecoration(
                labelText: '人数上限（选填）'.tr,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.people),
              ),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 32),
            Obx(() => ElevatedButton(
              onPressed: controller.isLoading.value ? null : controller.handleCreate,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.purple,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: controller.isLoading.value
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : Text('发起活动'.tr, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            )),
          ],
        ),
      ),
    );
  }
}
