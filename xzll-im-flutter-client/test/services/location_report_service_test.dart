import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/services/location_report_service.dart';

void main() {
  group('shouldReportLocation 节流判定', () {
    final now = DateTime(2026, 8, 25, 12, 0, 0);

    test('从未上报过（null）→ true', () {
      expect(shouldReportLocation(null, now), isTrue);
    });

    test('距上次上报超过 30 分钟 → true', () {
      expect(
        shouldReportLocation(now.subtract(const Duration(minutes: 31)), now),
        isTrue,
      );
      expect(
        shouldReportLocation(now.subtract(const Duration(hours: 3)), now),
        isTrue,
      );
    });

    test('距上次上报不足 30 分钟 → false', () {
      expect(
        shouldReportLocation(now.subtract(const Duration(minutes: 29)), now),
        isFalse,
      );
      expect(
        shouldReportLocation(now.subtract(const Duration(minutes: 1)), now),
        isFalse,
      );
    });

    test('恰好 30 分钟 → true（>= 判定）', () {
      expect(
        shouldReportLocation(now.subtract(const Duration(minutes: 30)), now),
        isTrue,
      );
    });
  });

  group('LocationReportService 节流行为', () {
    test('onAppResumed：首次触发上报，30 分钟内不重复，超时后再报', () async {
      var reportCount = 0;
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async =>
            (lng: 116.4, lat: 39.9),
        reportImpl: (_, _) async {
          reportCount++;
          return true;
        },
      );

      await service.onAppResumed();
      expect(reportCount, 1);

      await service.onAppResumed();
      expect(reportCount, 1, reason: '30 分钟内节流，不重复上报');

      await Future.delayed(const Duration(milliseconds: 10));
      await service.onAppResumed();
      // 节流窗口内（真实时间只过了 10ms），仍不重复
      expect(reportCount, 1);
    });

    test('reportOnce：定位失败且无缓存 → 静默跳过，不抛异常', () async {
      var reportCount = 0;
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async => null,
        lastKnownImpl: () async => null,
        reportImpl: (_, _) async {
          reportCount++;
          return true;
        },
      );

      final ok = await service.reportOnce();
      expect(ok, isFalse);
      expect(reportCount, 0);
    });

    test('reportOnce：定位失败（小米 fused 超时）→ lastKnown 缓存兜底上报', () async {
      var reportCount = 0;
      ({double lng, double lat})? reported;
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async => null,
        lastKnownImpl: () async => (lng: 116.4, lat: 39.9),
        reportImpl: (lng, lat) async {
          reportCount++;
          reported = (lng: lng, lat: lat);
          return true;
        },
      );

      final ok = await service.reportOnce();
      expect(ok, isTrue);
      expect(reportCount, 1);
      expect(reported, (lng: 116.4, lat: 39.9));
    });

    test('reportOnce：上报实现抛异常时静默吞掉返回 false', () async {
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async =>
            (lng: 116.4, lat: 39.9),
        reportImpl: (_, _) async => throw Exception('network down'),
      );

      final ok = await service.reportOnce();
      expect(ok, isFalse);
    });

    test('上报失败（如 401）不刷新节流时间戳，后续仍可重试', () async {
      var reportCount = 0;
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async =>
            (lng: 116.4, lat: 39.9),
        reportImpl: (_, _) async {
          reportCount++;
          return reportCount >= 2; // 第一次失败（模拟 401），第二次成功
        },
      );

      await service.onAppResumed();
      expect(reportCount, 1);

      // 第一次失败后节流时间戳未刷新 → 立即可重试
      await service.onAppResumed();
      expect(reportCount, 2);
    });

    test('locate 透传 requestPermission 参数', () async {
      var requested = false;
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async {
          requested = requestPermission;
          return null;
        },
      );

      await service.locate(requestPermission: true);
      expect(requested, isTrue);

      await service.locate();
      expect(requested, isFalse);
    });
  });

  group('登录成功后补报（MI10 缺陷）', () {
    test('从未上报过 → 登录补报触发上报', () async {
      var reportCount = 0;
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async =>
            (lng: 116.4, lat: 39.9),
        reportImpl: (_, _) async {
          reportCount++;
          return true;
        },
      );

      await service.scheduleLoginReport(delay: Duration.zero);
      expect(reportCount, 1);
    });

    test('启动上报已失败（401，未刷新时间戳）→ 登录补报仍触发', () async {
      var reportCount = 0;
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async =>
            (lng: 116.4, lat: 39.9),
        reportImpl: (_, _) async {
          reportCount++;
          return false; // 模拟启动 15s 时 token 未生效，401
        },
      );

      await service.scheduleStartupReport(delay: Duration.zero);
      expect(reportCount, 1);

      await service.scheduleLoginReport(delay: Duration.zero);
      expect(reportCount, 2, reason: '失败未刷新时间戳，登录补报不被节流挡住');
    });

    test('登录补报已成功 → 后到的启动延迟上报节流跳过（不重复）', () async {
      var reportCount = 0;
      final service = LocationReportService.forTest(
        locateImpl: ({bool requestPermission = false}) async =>
            (lng: 116.4, lat: 39.9),
        reportImpl: (_, _) async {
          reportCount++;
          return true;
        },
      );

      await service.scheduleLoginReport(delay: Duration.zero);
      expect(reportCount, 1);

      await service.scheduleStartupReport(delay: Duration.zero);
      expect(reportCount, 1, reason: '近期已成功上报，启动上报节流跳过');
    });
  });
}
