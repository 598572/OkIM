import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/screens/contacts/utils/letter_index_bar.dart';

/// CH7W-037：字母索引条渲染与点击回调。
void main() {
  testWidgets('渲染全部字母且点击回调对应字母', (tester) async {
    final tapped = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: LetterIndexBar(
            letters: const ['A', 'B', 'Z'],
            onTap: tapped.add,
          ),
        ),
      ),
    ));

    expect(find.text('A'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    expect(find.text('Z'), findsOneWidget);

    await tester.tap(find.text('B'));
    await tester.pump();
    expect(tapped, ['B']);
  });
}
