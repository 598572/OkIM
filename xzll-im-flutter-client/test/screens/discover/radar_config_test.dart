import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/social/nearby_user.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/radar_config.dart';

/// 附近的人雷达参数 + 性别筛选纯逻辑（片 3 照稿 renderNearby/.radar CSS）。
void main() {
  group('雷达动画参数（照稿 .radar CSS）', () {
    test('雷达 148px + 三圈同心圆（52/78/104）', () {
      expect(radarSize, 148);
      expect(radarRings, [52, 78, 104]);
    });

    test('扫描 2.6s 线性旋转，扇形 90°', () {
      expect(radarSweepPeriod, const Duration(milliseconds: 2600));
      expect(radarSweepAngle, 90);
    });

    test('3 个 blip 错峰：周期 2.2/1.7/2.6s，延迟 0/0.4/0.9s', () {
      expect(radarBlips.length, 3);
      expect(radarBlips[0].period, const Duration(milliseconds: 2200));
      expect(radarBlips[0].delay, Duration.zero);
      expect(radarBlips[1].period, const Duration(milliseconds: 1700));
      expect(radarBlips[1].delay, const Duration(milliseconds: 400));
      expect(radarBlips[2].period, const Duration(milliseconds: 2600));
      expect(radarBlips[2].delay, const Duration(milliseconds: 900));
    });
  });

  group('性别筛选 chips', () {
    final users = [
      NearbyUser(userId: '1', nickname: '甲', gender: '男'),
      NearbyUser(userId: '2', nickname: '乙', gender: '女'),
      NearbyUser(userId: '3', nickname: '丙'), // 服务端未返回 gender
    ];

    test('chips = 全部/男/女', () {
      expect(nearbyGenderTabs, ['全部', '男', '女']);
    });

    test('「全部」返回全量（含未知性别）', () {
      expect(filterByGender(users, '全部').length, 3);
    });

    test('「男」「女」按 gender 精确过滤', () {
      final male = filterByGender(users, '男');
      expect(male.length, 1);
      expect(male.first.nickname, '甲');
      expect(filterByGender(users, '女').first.nickname, '乙');
    });

    test('未知性别仅在「全部」出现（男/女均不含）', () {
      final male = filterByGender(users, '男');
      final female = filterByGender(users, '女');
      expect(male.any((u) => u.nickname == '丙'), isFalse);
      expect(female.any((u) => u.nickname == '丙'), isFalse);
    });
  });

  group('NearbyUser.gender 解析', () {
    test('json 带 gender 时解析，缺省为 null', () {
      expect(NearbyUser.fromJson({'userId': '9', 'gender': '女'}).gender, '女');
      expect(NearbyUser.fromJson({'userId': '9'}).gender, isNull);
    });
  });
}
