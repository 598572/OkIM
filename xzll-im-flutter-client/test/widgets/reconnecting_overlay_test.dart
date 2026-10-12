import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/widgets/reconnecting_overlay.dart';

void main() {
  group('ReconnectingOverlay（任务8.4：重连中 overlay 渲染、无红屏）', () {
    testWidgets('isReconnecting=true 时渲染遮罩与文案，无红屏', (tester) async {
      final isReconnecting = false.obs;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const SizedBox.expand(),
                ReconnectingOverlay(isReconnecting: isReconnecting),
              ],
            ),
          ),
        ),
      );

      isReconnecting.value = true;
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('网络不稳定，正在重连...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('isReconnecting=false 时不渲染遮罩，无红屏', (tester) async {
      final isReconnecting = false.obs;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const SizedBox.expand(),
                ReconnectingOverlay(isReconnecting: isReconnecting),
              ],
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('网络不稳定，正在重连...'), findsNothing);
    });

    testWidgets('重连成功（true→false）遮罩消失，无红屏', (tester) async {
      final isReconnecting = true.obs;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const SizedBox.expand(),
                ReconnectingOverlay(isReconnecting: isReconnecting),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('网络不稳定，正在重连...'), findsOneWidget);

      isReconnecting.value = false;
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('网络不稳定，正在重连...'), findsNothing);
    });
  });
}
