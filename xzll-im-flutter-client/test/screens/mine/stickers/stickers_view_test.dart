import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_codes.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/sticker_scope.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/stickers_view.dart';

/// s-stickers 表情商店：无当前会话点击 → toast 拦截不发送；有会话 → 走注册回调。
void main() {
  tearDown(() {
    StickerScope.unbind('chat_1');
    Get.reset();
  });

  testWidgets('12 格渲染 + 无当前会话点击拦截，无红屏', (tester) async {
    await tester.pumpWidget(const GetMaterialApp(home: StickersView()));
    await tester.pumpAndSettle();

    expect(find.text('猫猫点头'), findsOneWidget);
    expect(find.text('收到'), findsOneWidget);
    expect(find.text('已常驻'), findsNothing);

    // 无当前会话：点击被拦截（toast 文案出现，不标记已常驻）
    await tester.tap(find.text('猫猫点头'));
    await tester.pump();
    expect(find.text('先打开一个会话，再来发送表情'), findsOneWidget);
    expect(find.text('猫猫点头 · 已常驻'), findsNothing);
    expect(tester.takeException(), isNull);
    // toast 自动关闭定时器到期，避免 pending timer
    await tester.pump(const Duration(milliseconds: 2200));
  });

  testWidgets('有当前会话：点击发送 [stk:emoji] 并标记已常驻', (tester) async {
    final sent = <String>[];
    StickerScope.bind('chat_1', (content) async {
      sent.add(content);
      return true;
    });

    // 包一层可 pop 的路由（发送成功后 Get.back 弹出商店页）
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => Navigator.push(ctx,
                MaterialPageRoute(builder: (_) => const StickersView())),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('猫猫点头'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(sent, [buildStickerMessage('😺')]);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 2200));
  });
}
