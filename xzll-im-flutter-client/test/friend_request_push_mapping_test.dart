import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request_push_message.dart';

String bytesToUuidString(List<int> bytes) {
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  if (hex.length != 32) {
    return hex;
  }
  return '${hex.substring(0, 8)}-'
      '${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-'
      '${hex.substring(20, 32)}';
}

void main() {
  test('bytesToUuidString converts 16-byte payload to uuid format', () {
    final bytes = <int>[
      0x12, 0x34, 0x56, 0x78,
      0x9a, 0xbc,
      0xde, 0xf0,
      0x12, 0x34,
      0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0,
    ];

    expect(bytesToUuidString(bytes), '12345678-9abc-def0-1234-56789abcdef0');
  });

  test('friend request push message marks new request by pushType', () {
    final push = FriendRequestPushMessage(
      pushType: 1,
      requestId: '12345678-9abc-def0-1234-56789abcdef0',
      fromUserId: '1001',
      toUserId: '1002',
      status: 0,
      createTime: DateTime(2026, 4, 18),
      pushTitle: '新的好友申请',
      pushContent: '张三请求添加你为好友',
    );

    expect(push.isNewRequest, isTrue);
    expect(push.isHandleResult, isFalse);
  });
}
