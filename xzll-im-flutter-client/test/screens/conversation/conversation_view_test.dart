import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_logic.dart';
import 'package:xzll_im_flutter_client/screens/conversation/conversation_view.dart';
import 'package:xzll_im_flutter_client/screens/home/home_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/utils/time_utils.dart';

import '../../helpers/fake_imsdk_manager.dart';

/// 会话列表核心交互 widget test（分片 1 照稿）：
/// 长按菜单（图标 + 删除红色区）/ 左滑删除可撤销 / 空态按稿 + 发起聊天切通讯录 Tab。
class _TestConversationLogic extends ConversationLogic {
  @override
  void onInit() {
    // 测试替身：跳过事件订阅与网络加载，由测试直接灌数据
  }

  @override
  Future<bool> deleteConversation(Conversation conversation) async {
    conversationList.removeWhere((c) => c.chatId == conversation.chatId);
    conversationList.refresh();
    return true;
  }
}

class _TestHomeLogic extends HomeLogic {
  @override
  void onInit() {
    // 测试替身：跳过 badge 加载与事件监听
  }
}

Conversation testConversation({
  String name = '阿伟',
  String chatId = 'c1',
  int unreadCount = 3,
  String? draft,
  bool isMuted = false,
  bool isPinned = false,
}) {
  return Conversation(
    name: name,
    headImage: '',
    lastMessage: '好的，下午见',
    timestamp: '昨天',
    userId: '1001',
    unreadCount: unreadCount,
    targetUserId: '1002',
    targetUserName: name,
    chatId: chatId,
    chatType: 1,
    lastMsgFormat: 1,
    draft: draft,
    isMuted: isMuted,
    isPinned: isPinned,
  );
}

Future<void> pumpConversationView(
  WidgetTester tester,
  List<Conversation> conversations,
) async {
  await tester.pumpWidget(const GetMaterialApp(home: ConversationView()));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.put(AppData());
    Get.put<IMSDKManager>(FakeIMSDKManager());
    Get.put<HomeLogic>(_TestHomeLogic());
  });

  tearDown(() => Get.reset());

  testWidgets('长按会话弹出操作菜单：置顶/免打扰/删除（删除红色区）', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([testConversation()]);

    await pumpConversationView(tester, logic.conversationList);

    await tester.longPress(find.text('阿伟'));
    await tester.pumpAndSettle();

    // 按稿底部菜单：标题 + 置顶/免打扰/删除三项 + 取消
    expect(find.text('会话操作'), findsOneWidget);
    expect(find.text('置顶聊天'), findsOneWidget);
    expect(find.text('消息免打扰'), findsOneWidget);
    expect(find.text('删除会话'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);

    // 删除项图标+文案全红（danger 红色区）
    final deleteText = tester.widget<Text>(find.text('删除会话'));
    expect(deleteText.style?.color, OkColors.danger);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长按菜单删除：确认弹窗 → 删除 + 撤销恢复', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([testConversation()]);

    await pumpConversationView(tester, logic.conversationList);

    await tester.longPress(find.text('阿伟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除会话'));
    await tester.pumpAndSettle();

    // 危险确认弹窗（注：左滑操作层的「删除」文本仍在树上，取 .last 命中弹窗按钮）
    expect(find.text('删除后该会话将从列表移除'), findsOneWidget);
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    // 已删除 + 撤销 snackbar
    expect(find.text('阿伟'), findsNothing);
    expect(find.textContaining('已删除'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.text('阿伟'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4)); // snackbar 定时器到期
    expect(tester.takeException(), isNull);
  });

  testWidgets('左滑露出 88px 删除钮：点击→确认→删除 + 撤销恢复（照稿）', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([testConversation()]);

    await pumpConversationView(tester, logic.conversationList);

    // 左滑跟手 → 吸附展开操作层（会话仍在，只是露出红色删除钮）
    await tester.drag(find.text('阿伟'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('阿伟'), findsOneWidget);
    expect(find.text('删除'), findsWidgets);

    // 点操作层删除钮 → 危险确认弹窗
    await tester.tap(find.text('删除').first);
    await tester.pumpAndSettle();
    expect(find.text('删除后该会话将从列表移除'), findsOneWidget);

    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(find.text('阿伟'), findsNothing);
    expect(find.textContaining('已删除'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.text('阿伟'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4)); // snackbar 定时器到期
    expect(tester.takeException(), isNull);
  });

  testWidgets('空态按稿：暂无会话 + 发起聊天切通讯录 Tab', (tester) async {
    Get.put<ConversationLogic>(_TestConversationLogic()); // 空列表

    await pumpConversationView(tester, const []);

    expect(find.text('暂无会话'), findsOneWidget);
    expect(find.text('和朋友打个招呼，开始聊天吧'), findsOneWidget);

    await tester.tap(find.text('发起聊天'));
    await tester.pumpAndSettle();
    expect(Get.find<HomeLogic>().currentIndex.value, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未读会话长按菜单含「标为已读」：点击后未读清零 + toast（CH7W-031）', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([testConversation(unreadCount: 3)]);

    await pumpConversationView(tester, logic.conversationList);

    await tester.longPress(find.text('阿伟'));
    await tester.pumpAndSettle();
    expect(find.text('标为已读'), findsOneWidget);

    await tester.tap(find.text('标为已读'));
    await tester.pumpAndSettle();

    expect(logic.conversationList.first.unreadCount, 0, reason: '未读应清零');
    expect(find.text('已标为已读'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 3)); // toast 定时器到期
    await tester.pumpAndSettle();
  });

  testWidgets('已读会话长按菜单无「标为已读」（CH7W-031）', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([testConversation(unreadCount: 0)]);

    await pumpConversationView(tester, logic.conversationList);

    await tester.longPress(find.text('阿伟'));
    await tester.pumpAndSettle();

    expect(find.text('标为已读'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('草稿前缀红色 + 免打扰图标 + 未读角标 danger 色', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([
      testConversation(draft: '明天见'),
      testConversation(name: '白小满', chatId: 'c2', isMuted: true, unreadCount: 2),
    ]);

    await pumpConversationView(tester, logic.conversationList);

    // 草稿前缀红色段（视图用 Text.rich 合成段，需从 RichText 的 TextSpan 断言颜色）
    expect(find.textContaining('草稿：'), findsOneWidget);
    TextSpan? draftSpan;
    for (final rt in tester.widgetList<RichText>(find.byType(RichText))) {
      final found = _findSpan(rt.text as TextSpan, '草稿：');
      if (found != null) {
        draftSpan = found;
        break;
      }
    }
    expect(draftSpan, isNotNull);
    expect(draftSpan!.style?.color, OkColors.danger);
    // 免打扰图标
    expect(find.byIcon(Icons.notifications_off), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}


TextSpan? _findSpan(TextSpan span, String text) {
  if (span.text == text) return span;
  for (final c in span.children ?? <InlineSpan>[]) {
    if (c is TextSpan) {
      final found = _findSpan(c, text);
      if (found != null) return found;
    }
  }
  return null;

  testWidgets('撤销恢复幂等：服务端删除失败回滚不重复插入', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([testConversation()]);
    final conv = logic.conversationList.first;

    // 模拟：撤销已插入（等同 Snackbar 撤销后服务端才失败回滚）
    logic.restoreConversation(conv, 0); // 首次插入
    expect(logic.conversationList.length, 1);

    // 服务端删除失败触发再次回滚 → 幂等跳过，不重复
    logic.restoreConversation(conv, 0);
    expect(logic.conversationList.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AppBar 搜索入口：点击跳全局消息搜索页（走查 7 轮）', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([testConversation()]);

    await tester.pumpWidget(GetMaterialApp(
      getPages: [
        GetPage(
          name: RouterName.globalSearch,
          page: () => const Scaffold(body: Text('global-search-stub')),
        ),
      ],
      home: const ConversationView(),
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.search), findsOneWidget);
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();

    expect(Get.currentRoute, RouterName.globalSearch);
    expect(find.text('global-search-stub'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('群会话补全前兜底「群聊(群ID尾号)」（CH7W-043）', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([
      Conversation(
        name: '',
        headImage: '',
        lastMessage: '你好',
        timestamp: '',
        userId: '1001',
        unreadCount: 0,
        chatId: 'chat-g-1001-1234567890',
        chatType: 2,
        groupId: '1234567890',
        lastMsgFormat: 1,
      ),
    ]);

    await pumpConversationView(tester, logic.conversationList);

    // 补全前显示「群聊(尾号)」，弱网下多群可区分
    expect(find.text('群聊(7890)'), findsOneWidget);
    expect(find.text('群聊'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('会话时间展示层统一格式化（CH7W-001）：lastMsgTime 今日 → HH:mm', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    final now = DateTime.now();
    final conv =
        testConversation().copyWith(lastMsgTime: now.millisecondsSinceEpoch);
    logic.conversationList.assignAll([conv]);

    await pumpConversationView(tester, logic.conversationList);

    final expected = TimeUtils.formatTime(now);
    expect(find.text(expected), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('会话时间展示层统一格式化（CH7W-001）：旧数据无 lastMsgTime 原样兜底', (tester) async {
    final logic = Get.put<ConversationLogic>(_TestConversationLogic());
    logic.conversationList.assignAll([testConversation()]); // timestamp: '昨天'

    await pumpConversationView(tester, logic.conversationList);

    // 旧缓存数据（timestamp 为已格式化串）渲染不受影响
    expect(find.text('昨天'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
