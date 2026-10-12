import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/friend.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_logic.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_view.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 通讯录页 widget test（照稿 s-contacts）：
/// 搜索实时过滤（光标保持由 TextEditingController 天然保证）/ 字母分组 /
/// 拉黑标签 / 待处理 badge / 好友操作面板。
class _TestContactsLogic extends ContactsLogic {
  @override
  // ignore: must_call_super
  void onInit() {
    // 测试替身：跳过网络加载与事件订阅，由测试直接灌数据
  }
}

Friend _f(String id, String name, {bool blocked = false}) => Friend(
      friendId: id,
      friendName: name,
      blackFlag: blocked,
    );

/// 带 stub 路由的包装（跳转类测试验证 Get.toNamed 到达目标页）
Widget _wrap(Widget child, {bool withRoutes = false}) => GetMaterialApp(
      home: child,
      getPages: withRoutes
          ? [
              GetPage(
                  name: RouterName.chat,
                  page: () => Scaffold(
                      appBar: AppBar(title: const Text('聊天')),
                      body: const Text('stub-chat'))),
              GetPage(
                  name: RouterName.friendProfile,
                  page: () => Scaffold(
                      appBar: AppBar(title: const Text('好友资料')),
                      body: const Text('stub-friend'))),
            ]
          : null,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ContactsLogic logic;

  setUp(() {
    Get.reset();
    Get.put<AppData>(AppData());
    logic = Get.put(_TestContactsLogic());
  });

  tearDown(() {
    Get.delete<ContactsLogic>(force: true);
    Get.delete<AppData>(force: true);
  });

  testWidgets('正常态：三入口 + 字母分组好友列表渲染，无红屏', (tester) async {
    logic.friendList.value = [
      _f('u1', 'Amy'),
      _f('u2', '张三', blocked: true),
    ];
    logic.unreadFriendRequestCount.value = 2;
    await tester.pumpWidget(_wrap(const ContactsView()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('新的朋友'), findsOneWidget);
    expect(find.text('群聊'), findsOneWidget);
    expect(find.text('我的设备'), findsOneWidget);
    expect(find.text('2'), findsOneWidget); // 待处理 badge
    // 分组字母 A（头像首字同为 A，允许两处）；张三拼音首字母 Z（CH7W-037）
    // CH7W-037 索引条上线后：组头「Z」+ 索引条「Z」各一 → 允许多处
    expect(find.text('A'), findsWidgets);
    expect(find.text('Z'), findsWidgets);
    expect(find.text('Amy'), findsOneWidget);
    expect(find.text('已拉黑'), findsOneWidget);
  });

  testWidgets('搜索框输入实时过滤且不丢焦点', (tester) async {
    logic.friendList.value = [
      _f('u1', 'Amy'),
      _f('u2', 'Bob'),
    ];
    await tester.pumpWidget(_wrap(const ContactsView()));
    await tester.pumpAndSettle();

    // 走查12项#6 回归：原 Obx 在 Stack/body 两树形间切换，输入首字母瞬间
    // CustomScrollView 整棵重挂载、TextField 丢焦点键盘收起。逐字符输入并
    // 每步断言焦点仍在 TextField——单字符场景必须钉死。
    void expectFocusOnSearchField() {
      final focus = FocusManager.instance.primaryFocus;
      expect(focus, isNotNull);
      final ctx = focus!.context;
      expect(ctx, isNotNull);
      final onEditable = ctx is Element &&
          ctx.findAncestorStateOfType<EditableTextState>() != null;
      expect(onEditable, isTrue,
          reason: '焦点必须仍在搜索框 EditableText 上（键盘不收起）');
    }

    await tester.enterText(find.byType(TextField), 'A');
    await tester.pump();
    expectFocusOnSearchField();

    await tester.enterText(find.byType(TextField), 'Am');
    await tester.pump();

    expect(tester.takeException(), isNull);
    expectFocusOnSearchField();
    expect(find.text('Amy'), findsOneWidget);
    expect(find.text('Bob'), findsNothing);
    // 顶部分组字母只剩 A（好友头像首字同为 A）
    expect(find.text('A'), findsWidgets);
    expect(find.text('B'), findsNothing);
  });

  testWidgets('搜索无结果：未找到相关内容空态', (tester) async {
    logic.friendList.value = [_f('u1', 'Amy')];
    await tester.pumpWidget(_wrap(const ContactsView()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '不存在的');
    await tester.pumpAndSettle();

    expect(find.text('未找到相关内容'), findsOneWidget);
    expect(find.text('换个关键词再试试'), findsOneWidget);
  });

  testWidgets('点按直达资料页，长按弹出操作面板（走查9轮交互变更）', (tester) async {
    logic.friendList.value = [_f('u1', 'Amy')];
    await tester.pumpWidget(_wrap(const ContactsView(), withRoutes: true));
    await tester.pumpAndSettle();

    // 点按 → 直达资料页（不再弹面板）
    await tester.tap(find.text('Amy'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('stub-friend'), findsOneWidget);
    expect(find.text('发消息'), findsNothing);

    // 返回 → 长按 → 操作面板（发消息/查看资料/设置备注/拉黑/删除）
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Amy'));
    await tester.pumpAndSettle();
    expect(find.text('发消息'), findsOneWidget);
    expect(find.text('查看资料'), findsOneWidget);
    expect(find.text('设置备注'), findsOneWidget);
    expect(find.text('拉黑'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
  });

  testWidgets('面板动作执行：点「发消息」跳聊天页、点「查看资料」跳资料页',
      (tester) async {
    // P0 回归：OkSheet 曾只 pop 不执行 action.onTap——面板所有动作
    // 「点击没反应」。此测试钉住动作真的触发路由跳转。
    logic.friendList.value = [_f('u1', 'Amy')];
    await tester.pumpWidget(_wrap(const ContactsView(), withRoutes: true));
    await tester.pumpAndSettle();

    // 发消息 → chat 路由（契约：Conversation 对象，ChatLogic 强转不崩）
    await tester.longPress(find.text('Amy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发消息'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('stub-chat'), findsOneWidget);

    // 返回 → 查看资料 → friendProfile 路由
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Amy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看资料'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('stub-friend'), findsOneWidget);
  });

  testWidgets('空态：暂无好友 + 添加好友 CTA', (tester) async {
    await tester.pumpWidget(_wrap(const ContactsView()));
    await tester.pumpAndSettle();

    expect(find.text('暂无好友'), findsOneWidget);
    expect(find.text('添加好友，开启你的联系人圈'), findsOneWidget);
    expect(find.text('添加好友'), findsOneWidget);
  });

  testWidgets('好友条目两行结构：在线胶囊 + 个性签名（走查 7 轮照稿 .f-st/.f-sub）', (tester) async {
    logic.friendList.value = [
      Friend(
        friendId: 'u1',
        friendName: 'Amy',
        personSign: '今天也要元气满满',
        online: true,
      ),
      Friend(friendId: 'u2', friendName: 'Bob', online: false),
    ];
    await tester.pumpWidget(_wrap(const ContactsView()));
    await tester.pumpAndSettle();

    // 在线好友：胶囊 + 签名
    expect(find.text('在线'), findsOneWidget);
    expect(find.text('今天也要元气满满'), findsOneWidget);
    // 离线好友：无胶囊；签名空显示默认灰字
    expect(find.text('这个家伙很懒，什么都没留下'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CH7W-062 列表头像 48 档：与最近会话列表同档统一', (tester) async {
    logic.friendList.value = [Friend(friendId: 'u1', friendName: 'Amy')];
    await tester.pumpWidget(_wrap(const ContactsView()));
    await tester.pumpAndSettle();

    final avatars =
        tester.widgetList<OkAvatar>(find.byType(OkAvatar));
    expect(avatars, isNotEmpty, reason: '好友条目应有头像');
    for (final a in avatars) {
      expect(a.size, 48,
          reason: '通讯录列表头像必须 48，与会话列表同档'
              '（旧 40 是「最近会话偏大」观感的对照来源）');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('好友状态展示组合（user-status-sync）：手动状态文案优先，默认走 online 判定',
      (tester) async {
    // 服务端 friend/list 已归一化：连接离线 → 5；连接在线 → 原始手动状态（null 按 0）。
    // 全部同字母开头（A 组一屏内渲染，避免 SliverList 懒加载截断）
    logic.friendList.value = [
      // u1 学习中 + 连接在线 → 状态文案「学习中」
      Friend(friendId: 'u1', friendName: 'Alice', online: true, userStatus: 4),
      // u2 手动离线 + 连接在线 → 手动离线覆盖，显示「离线」（非「在线」胶囊）
      Friend(friendId: 'u2', friendName: 'Alex', online: true, userStatus: 5),
      // u3 默认在线 + 连接在线 → 现有在线胶囊
      Friend(friendId: 'u3', friendName: 'Amy', online: true, userStatus: 0),
      // u4 默认在线 + 连接离线（归一为 5）→ 「离线」文案
      Friend(friendId: 'u4', friendName: 'Andy', online: false, userStatus: 5),
      // u5 老服务端无 userStatus 字段 → online 判定兜底（在线胶囊）
      Friend(friendId: 'u5', friendName: 'Aaron', online: true, userStatus: null),
      // u6 老服务端无字段 + 连接离线 → 无胶囊
      Friend(friendId: 'u6', friendName: 'Anna', online: false, userStatus: null),
    ];
    await tester.pumpWidget(_wrap(const ContactsView()));
    await tester.pumpAndSettle();

    // 手动状态文案（u1 学习中 1 处；u2/u4 离线 2 处）
    expect(find.text('学习中'), findsOneWidget);
    expect(find.text('离线'), findsNWidgets(2));
    // 在线胶囊（u3 默认在线 1 处；u5 老数据 online 兜底 1 处）
    expect(find.text('在线'), findsNWidgets(2));
    expect(find.text('忙碌'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
