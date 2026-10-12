import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/widgets/media/video_player_screen.dart';

/// CH7W-061：视频播放页返回键必须常驻。
///
/// 根因：build 里 topbar 与 _showControls 绑在一起——用户点一下画面把
/// 控制栏切走之后，返回按钮跟着消失，只能靠系统手势退出；微信基准下
/// 返回键永远可见，隐藏的只是进度条等播放控制。
void main() {
  testWidgets('单击画面隐藏播放控制后，返回按钮仍然可见', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: VideoPlayerScreen(videoUrl: 'http://x/v.mp4'),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byIcon(Icons.arrow_back), findsOneWidget,
        reason: '初始状态返回按钮可见');

    // 点画面中央 = 切换控制栏显隐（全屏手势层是第一个挂载的 GestureDetector）
    await tester.tap(find.byType(GestureDetector).first);
    await tester.pump();

    expect(find.byIcon(Icons.arrow_back), findsOneWidget,
        reason: '控制栏切换只影响底部进度区，返回按钮不得跟随消失');
    expect(tester.takeException(), isNull);

    // 收尾销毁树：释放仍在转圈的加载动画，避免跨用例 "timer still pending" 噪声
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
