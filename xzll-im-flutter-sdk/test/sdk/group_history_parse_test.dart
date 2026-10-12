import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_sdk/src/utils/history_response.dart';

/// 回归测试：群历史接口响应的 data 结构兼容。
/// 服务端实际返回 data.messages（与 C2C 一致），旧 SDK 只认 data.data，
/// 导致 fetchGroupHistory 永远解析出空列表，readCount 永远拿不到。
void main() {
  group('historyMessagesFromData', () {
    test('兼容 data.data 列表', () {
      final list = [
        {'msgId': '1'},
      ];
      expect(historyMessagesFromData({'data': list}), same(list));
    });

    test('兼容服务端实际返回的 data.messages 列表（回归用例）', () {
      final list = [
        {'msgId': '1', 'readCount': 3},
      ];
      expect(historyMessagesFromData({'messages': list}), same(list));
    });

    test('data 下两个键都不是列表时返回 null', () {
      expect(historyMessagesFromData({'data': 'x', 'messages': 'y'}), isNull);
    });

    test('data 为 null 时返回 null', () {
      expect(historyMessagesFromData(null), isNull);
    });
  });

  group('groupHistoryQueryParams', () {
    test('reverse=false 必须显式下发（回归：缺省会被服务端当成 true）', () {
      final params = groupHistoryQueryParams(
        chatId: '100-2-1',
        pageSize: 50,
        reverse: false,
      );
      expect(params['reverse'], 'false');
    });

    test('reverse=true 显式下发', () {
      final params = groupHistoryQueryParams(
        chatId: '100-2-1',
        pageSize: 50,
        reverse: true,
      );
      expect(params['reverse'], 'true');
    });

    test('lastMsgId 为空时不携带，非空时携带', () {
      expect(
        groupHistoryQueryParams(
          chatId: '100-2-1',
          pageSize: 50,
          reverse: false,
        ).containsKey('lastMsgId'),
        isFalse,
      );
      expect(
        groupHistoryQueryParams(
          chatId: '100-2-1',
          lastMsgId: '123',
          pageSize: 50,
          reverse: false,
        )['lastMsgId'],
        '123',
      );
    });
  });

  group('historyMessageContent', () {
    test('服务端实际返回 msgContent 时取 msgContent（回归：空气泡）', () {
      expect(
        historyMessageContent({'msgContent': '群聊已创建', 'msgFormat': 9}),
        '群聊已创建',
      );
    });

    test('content 优先，msgContent 兜底', () {
      expect(
        historyMessageContent({'content': 'a', 'msgContent': 'b'}),
        'a',
      );
    });

    test('两个字段都没有时返回空串', () {
      expect(historyMessageContent({'msgId': '1'}), '');
    });
  });
}
