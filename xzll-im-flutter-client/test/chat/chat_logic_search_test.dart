import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

class MockIMSDKManager extends Mock implements IMSDKManager {}

/// REQ-FIX-001 / fix-chat-write-feedback §4 会话内搜索 B-1
/// 根因(im-debug 2026-08-07)：chat_logic.dart 读 result['list']，
/// 服务端返回 result['messages']，结果恒空。本测试钉字段名契约。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ChatLogic logic;

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');
    final appData = AppData()..user.value = testUser();
    logic = ChatLogic(imSdkManager: MockIMSDKManager(), appData: appData);
    logic.conversation = c2cConversation();
  });
  tearDown(() => Get.reset());

  Map<String, dynamic> rawMsg(String msgId, {int createTime = 1000}) => {
    'msgId': msgId,
    'msgContent': '内容$msgId',
    'msgCreateTime': createTime,
    'msgFormat': 1,
    'msgStatus': 1,
    'fromUserId': '1001',
    'toUserId': '1002',
    'chatId': '100-1-1001-1002',
  };

  test('B1: 服务端返回 messages 字段时正确解析搜索结果', () {
    final result = {
      'messages': [
        rawMsg('s1', createTime: 1000),
        rawMsg('s2', createTime: 2000),
      ],
      'total': 2,
    };
    // 修复前读 result['list'] → 返回 0 (RED)；修复后读 messages → 返回 2 (GREEN)
    expect(logic.parseSearchResult(result).length, 2);
  });

  test('B1 回归保护: 旧字段 list 不再被误读', () {
    final result = {
      'list': [rawMsg('s1')],
      'messages': <Map<String, dynamic>>[],
    };
    // list 不应再被读取，应返回 0
    expect(logic.parseSearchResult(result).length, 0);
  });

  test('CH7W-020: 空关键词清空结果并复位搜索状态', () {
    logic.isSearching.value = true;
    logic.searchError.value = '搜索失败，请重试';
    logic.searchResults.assignAll([makeMessage()]);

    logic.searchMessages('   ');

    expect(logic.searchResults, isEmpty);
    expect(logic.isSearching.value, isFalse);
    expect(logic.searchError.value, isEmpty);
  });
}
