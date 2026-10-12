import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/enum/message_status.dart';
import 'package:xzll_im_flutter_client/utils/server_msg_status.dart';

void main() {
  group('mapServerMsgStatus', () {
    test('撤回码 5 映射为 withdraw', () {
      expect(mapServerMsgStatus(5), MessageStatus.withdraw);
    });

    test('标准状态码映射正确', () {
      expect(mapServerMsgStatus(1), MessageStatus.serverReceived);
      expect(mapServerMsgStatus(2), MessageStatus.offLine);
      expect(mapServerMsgStatus(3), MessageStatus.unRead);
      expect(mapServerMsgStatus(4), MessageStatus.readed);
    });

    test('未知码回退为 serverReceived', () {
      expect(mapServerMsgStatus(999), MessageStatus.serverReceived);
      expect(mapServerMsgStatus(0), MessageStatus.serverReceived);
      expect(mapServerMsgStatus(-1), MessageStatus.serverReceived);
    });
  });
}
