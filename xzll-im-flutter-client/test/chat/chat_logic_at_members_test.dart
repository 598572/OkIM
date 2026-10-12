import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_logic.dart';
import 'package:xzll_im_flutter_client/services/imsdk_manager.dart';

import '../helpers/chat_logic_test_helper.dart';

class MockIMSDKManager extends Mock implements IMSDKManager {}

/// CH7W-023：手动删除文本中的「@昵称」占位后，atMembers 必须同步移除对应条目
/// （此前 atMembers 仅在发送后清，删除 @ 后下一条消息仍携带旧 @）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ChatLogic logic;

  setUp(() {
    Get.testMode = true;
    registerFallbackValue(makeMessage());
    registerFallbackValue('');
    final appData = AppData()..user.value = testUser();
    logic = ChatLogic(imSdkManager: MockIMSDKManager(), appData: appData);
    logic.conversation = groupConversation();
  });
  tearDown(() => Get.reset());

  test('文本仍含「@昵称」占位时保留 atMembers', () {
    logic.atMembers['9002'] = '林哥';
    logic.syncAtMembersWithText('@林哥 你好');
    expect(logic.atMembers.containsKey('9002'), isTrue);
  });

  test('手动删除「@昵称」占位后同步移除 atMembers', () {
    logic.atMembers['9002'] = '林哥';
    logic.syncAtMembersWithText('你好');
    expect(logic.atMembers.containsKey('9002'), isFalse);
  });

  test('多人 @ 只移除被删除者', () {
    logic.atMembers['9002'] = '林哥';
    logic.atMembers['9003'] = '小美';
    logic.syncAtMembersWithText('@小美 走起');
    expect(logic.atMembers.containsKey('9003'), isTrue);
    expect(logic.atMembers.containsKey('9002'), isFalse);
  });

  test('同名昵称不同用户：文本占位存在即都保留', () {
    logic.atMembers['9002'] = '林哥';
    logic.atMembers['9003'] = '林哥';
    logic.syncAtMembersWithText('@林哥 你好');
    expect(logic.atMembers.length, 2);
  });
}
