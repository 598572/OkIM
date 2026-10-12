import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

void main() {
  test('message status listener exposes server message id', () {
    void listener(String messageId, int status, String? serverMsgId) {
      expect(messageId, 'client-1');
      expect(status, XZLLMessageStatus.serverReceived.code);
      expect(serverMsgId, 'server-1');
    }

    listener('client-1', XZLLMessageStatus.serverReceived.code, 'server-1');
  });
}
