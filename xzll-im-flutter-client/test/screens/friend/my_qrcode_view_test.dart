import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:xzll_im_flutter_client/screens/friend/my_qrcode/my_qrcode_view.dart';

void main() {
  testWidgets('我的二维码页渲染：头像昵称 + 二维码 + 账号名，无红屏', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MyQrcodeView(userId: 'u123', nickname: '张三', accountName: 'okim_001'),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('张三'), findsOneWidget);
    expect(find.textContaining('okim_001'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
  });

  testWidgets('无昵称（User 模型无昵称字段）：名字行隐藏，只留账号行', (tester) async {
    // CH7W-030：登录态 User 只有 userName 无昵称字段，名字行与 OkIM 号同源
    // 会两行重复 → 隐藏名字行，只展示账号行
    await tester.pumpWidget(
      const MaterialApp(
        home: MyQrcodeView(userId: 'u123', accountName: 'okim_001'),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('OkIM 号：okim_001'), findsOneWidget);
    // 名字行隐藏：不存在与账号同源的重复名字文本
    expect(find.text('okim_001'), findsNothing);
    // 两行内容不同（注入昵称时名字行与账号行各异，不重复）
    await tester.pumpWidget(
      const MaterialApp(
        home: MyQrcodeView(userId: 'u123', nickname: '张三', accountName: 'okim_001'),
      ),
    );
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('OkIM 号：okim_001'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('qrcodeAccount（CH7W-056：OkIM 号空串兜底）', () {
    test('accountName 优先', () {
      expect(qrcodeAccount('okim_001', 'zhang', 'u123'), 'okim_001');
    });
    test('accountName 空串 → 回落 userName', () {
      expect(qrcodeAccount('', 'zhang', 'u123'), 'zhang');
    });
    test('userName 空串 → 兜底 uid（修复前空串直接显示空）', () {
      expect(qrcodeAccount(null, '', 'u123'), 'u123');
    });
    test('全空 → uid 兜底', () {
      expect(qrcodeAccount(null, null, 'u123'), 'u123');
    });
  });
}
