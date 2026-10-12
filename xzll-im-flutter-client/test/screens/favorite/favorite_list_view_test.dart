import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/config/api_config.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_list_logic.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_list_view.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../../helpers/fake_imsdk_manager.dart';

/// s-favorites 收藏页：fav-row 照稿渲染 + 点击弹操作面板（三项），无红屏。
class _FakeLogic extends FavoriteListController {
  @override
  void onInit() {}

  /// 页面 initState 现在会触发 loadFavorites（进页必跑，真机「二次进入
  /// 不再发请求」修复）；单测里屏蔽网络链路，数据由用例直接注入。
  @override
  Future<void> loadFavorites() async {}
}

ChatMessage _msg(String id, String content, int type) => ChatMessage(
      clientMsgId: 'c_$id',
      msgId: id,
      content: content,
      fromUserId: 'u2',
      toUserId: 'me',
      type: type,
      timestamp: DateTime(2026, 8, 20, 10, 30),
      chatId: '100-me-u2',
      fromNickname: '阿伟',
    );

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
    Get.put<AppData>(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
  });
  tearDown(() {
    Get.delete<FavoriteListController>(force: true);
    Get.delete<IMSDKManager>(force: true);
    Get.delete<AppData>(force: true);
    Get.reset();
  });

  testWidgets('收藏行渲染 + 点击弹 OkSheet 三项操作', (tester) async {
    final logic = _FakeLogic();
    Get.put<FavoriteListController>(logic);
    logic.favoriteMessages.assignAll([
      _msg('1', '周五晚 8 点老地方见', 1),
      _msg('2', '', 2),
      _msg('3', '', 3),
    ]);

    await tester.pumpWidget(const GetMaterialApp(home: FavoriteListView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('周五晚 8 点老地方见'), findsOneWidget);
    expect(find.text('[语音]'), findsOneWidget);
    expect(find.text('[位置]'), findsOneWidget);
    expect(find.textContaining('来自 阿伟'), findsNWidgets(3));

    // 点击行 → 操作面板
    await tester.tap(find.text('周五晚 8 点老地方见'));
    await tester.pumpAndSettle();
    expect(find.text('跳到来源聊天'), findsOneWidget);
    expect(find.text('转发给朋友…'), findsOneWidget);
    expect(find.text('删除该收藏'), findsOneWidget);
    expect(tester.takeException(), isNull);

    Get.reset();
  });

  /// ch7 问题2：sourceNames 异步补齐后列表行必须刷新（原实现行内读 RxMap
  /// 在 ListView.builder 惰性布局期执行，注册不到 Obx 依赖，永远显示兜底）。
  testWidgets('sourceNames 补齐后「来自 xxx」从兜底刷新为昵称', (tester) async {
    final logic = _FakeLogic();
    Get.put<FavoriteListController>(logic);
    // 无 fromNickname：逼出 sourceNames 解析路径（c2c key=u2）
    logic.favoriteMessages.assignAll([
      ChatMessage(
        clientMsgId: 'c9',
        msgId: '9',
        content: 'hello',
        fromUserId: 'u2',
        toUserId: 'me',
        type: 1,
        timestamp: DateTime(2026, 8, 20, 10, 30),
        chatId: '100-me-u2',
      ),
    ]);

    await tester.pumpWidget(const GetMaterialApp(home: FavoriteListView()));
    await tester.pump();

    // 解析完成前：ID 兜底（u2 短 ID 原样显示）
    expect(find.textContaining('来自 u2'), findsOneWidget);

    // 模拟 _resolveSourceNames 异步补齐
    logic.sourceNames.assignAll({'u2': '林小风'});
    await tester.pump();

    expect(find.text('来自 林小风'), findsOneWidget);
    expect(find.textContaining('来自 u2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  /// displayNameOf 优先级：sourceNames（会话来源语义）> fromNickname > ID 兜底
  test('displayNameOf 优先解析出的来源名，其次发送者昵称，最后 ID 兜底', () {
    final logic = _FakeLogic();
    Get.put<FavoriteListController>(logic);
    final msg = ChatMessage(
      clientMsgId: 'c8',
      msgId: '8',
      content: 'x',
      fromUserId: 'u2',
      toUserId: 'me',
      type: 1,
      timestamp: DateTime.now(),
      chatId: '100-me-u2',
      fromNickname: '发送者昵称',
    );

    // 无解析：退发送者昵称
    expect(logic.displayNameOf(msg), '发送者昵称');
    // 解析命中：优先来源名（「来自」= 会话来源，不是发送者）
    logic.sourceNames.assignAll({'u2': '林小风'});
    expect(logic.displayNameOf(msg), '林小风');
    Get.delete<FavoriteListController>(force: true);
  });

  /// 解析期间占位：isResolvingSources=true 且未命中时不闪 ID 截断，显示「…」
  test('displayNameOf 解析期间显示「…」占位，解析结束后回兜底', () {
    final logic = _FakeLogic();
    Get.put<FavoriteListController>(logic);
    final msg = ChatMessage(
      clientMsgId: 'c10',
      msgId: '10',
      content: 'x',
      fromUserId: 'u2',
      toUserId: 'me',
      type: 1,
      timestamp: DateTime.now(),
      chatId: '100-me-u2',
    );

    logic.isResolvingSources.value = true;
    expect(logic.displayNameOf(msg), '…');
    logic.isResolvingSources.value = false;
    expect(logic.displayNameOf(msg), 'u2');
    Get.delete<FavoriteListController>(force: true);
  });

  /// me 取值链：AppData.user.id 缺失时退 ApiConfig.currentUserId，
  /// 两条路径算出的来源 key 必须一致（「来自自己」错位根因的回归钉）。
  test('me 缺失时退 ApiConfig，c2c 仍取对端', () {
    Get.find<AppData>().user.value = User(id: '', userName: '');
    ApiConfig.currentUserId = 'me';
    final logic = _FakeLogic();
    Get.put<FavoriteListController>(logic);
    final msg = ChatMessage(
      clientMsgId: 'c11',
      msgId: '11',
      content: 'x',
      fromUserId: 'me',
      toUserId: 'u9',
      type: 1,
      timestamp: DateTime.now(),
      chatId: '100-me-u9',
    );
    expect(logic.displayNameOf(msg), 'u9');
    ApiConfig.currentUserId = null;
    Get.delete<FavoriteListController>(force: true);
  });
}
