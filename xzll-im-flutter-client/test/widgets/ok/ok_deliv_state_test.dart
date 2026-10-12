import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_deliv_state.dart';

void main() {
  testWidgets('sending 态渲染 spinner 且无红屏', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: OkDelivState(status: OkDelivStatus.sending))));
    expect(tester.takeException(), isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('sent 态渲染单勾', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: OkDelivState(status: OkDelivStatus.sent))));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  testWidgets('read 态渲染双勾（主色）', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: OkDelivState(status: OkDelivStatus.read))));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.check), findsNWidgets(2));
  });

  testWidgets('failed 态红时钟可点，回调触发', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: OkDelivState(
                status: OkDelivStatus.failed, onTapFailed: () => tapped++))));
    expect(tester.takeException(), isNull);
    final icon = tester.widget<Icon>(find.byIcon(Icons.schedule));
    expect(icon.color, isNotNull);
    await tester.tap(find.byIcon(Icons.schedule));
    expect(tapped, 1);
  });
}
