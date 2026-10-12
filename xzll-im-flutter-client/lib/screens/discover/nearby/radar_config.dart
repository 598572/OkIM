/// 附近的人雷达动画参数 + 性别筛选（片 3 照稿，纯常量/纯函数可单测）。
///
/// 对齐 docs/design/ch07-okim-prototype-final.html：
/// - .radar 148px 圆 + 三圈同心圆网格（52/78/104px 半径）+ bgPage 底
/// - .sweep conic 扫描扇形（90° 张角、主色 36%）2.6s 线性无限旋转
/// - 3 个 .blip 绿点错峰脉冲（2.2s/1.7s/2.6s，延迟 0/.4/.9s，循环）
/// - .dotc 中心 8px 深主色点
library;

import 'package:xzll_im_flutter_client/models/social/nearby_user.dart';
import 'package:get/get.dart';

/// 雷达尺寸（px）
const double radarSize = 148;

/// 同心圆网格半径（.radar background 三圈 radial-gradient）
const List<double> radarRings = [52, 78, 104];

/// 扫描扇形参数
const Duration radarSweepPeriod = Duration(milliseconds: 2600);
const double radarSweepAngle = 90; // 度

/// blip 错峰参数（照稿 .blip.a/.b/.c：top/left、周期、延迟）
class RadarBlipSpec {
  const RadarBlipSpec({required this.top, required this.left, required this.period, required this.delay});
  final double top;
  final double left;
  final Duration period;
  final Duration delay;
}

const List<RadarBlipSpec> radarBlips = [
  RadarBlipSpec(top: 36, left: 60, period: Duration(milliseconds: 2200), delay: Duration.zero),
  RadarBlipSpec(top: 88, left: 98, period: Duration(milliseconds: 1700), delay: Duration(milliseconds: 400)),
  RadarBlipSpec(top: 104, left: 42, period: Duration(milliseconds: 2600), delay: Duration(milliseconds: 900)),
];

/// 性别筛选 chips（照稿 nearbyG：全部/男/女）
List<String> get nearbyGenderTabs => ['全部'.tr, '男'.tr, '女'.tr];

/// 距离档位（km）：切换即重查；默认 10km（好友 23km 外看不见的走查问题）
const List<double> nearbyDistanceOptions = [1, 5, 10, 50];
const double nearbyDefaultDistance = 50; // 走查4轮：默认10km连同城好友都搜不到，改50km

/// 性别筛选：'全部'.tr 返回全量；未知性别（null）仅在「全部」出现。
/// 注意：此处用 getter（.tr 依赖运行时语言），列表常量改 getter。
/// （服务端 nearby 接口未返回 gender 时全部归为未知，chips 仍可切换不报错）
List<NearbyUser> filterByGender(List<NearbyUser> users, String tab) =>
    tab == nearbyGenderTabs.first
        ? users
        : users.where((u) => u.gender == tab).toList();
