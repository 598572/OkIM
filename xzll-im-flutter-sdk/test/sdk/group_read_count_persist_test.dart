import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xzll_im_sdk/src/config/xzll_im_config.dart';
import 'package:xzll_im_sdk/src/core/xzll_im_client.dart';

import '../fakes/sdk_test_harness.dart';

/// feat-group-read-count-refresh：群已读 readCount 增量拉取与本地持久化往返。
/// 对应 spec「进群增量加载群消息」「readCount 本地持久化与展示」——
/// 增量请求参数（lastMsgId/reverse）、服务端 readCount 解析、落库后本地读回。
void main() {
  late TestSandbox s;

  setUp(() async {
    s = bootstrap();
    await s.client.reset();
    s.client.init(XZLLIMConfig(
      baseUrl: 'http://test.local',
      wsBaseUrl: 'ws://test.local',
      appId: 'test',
    ));
    await s.connectAs('u1');
  });

  tearDown(() {
    XZLLIMClient.debugHttpClient = null;
  });

  test('fetchGroupHistory 增量请求携带 lastMsgId/reverse=false 且 readCount 落库后本地读回', () async {
    final capturedUrls = <Uri>[];
    XZLLIMClient.debugHttpClient = MockClient((request) async {
      capturedUrls.add(request.url);
      return http.Response(
        json.encode({
          'code': 200,
          'data': {
            'messages': [
              {
                'msgId': '100',
                'msgContent': '群消息',
                'msgFormat': 1,
                'fromUserId': 'u1',
                'msgStatus': 4,
                'createTime': 1700000000000,
                'readCount': 3,
              },
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final messages = await s.client.fetchGroupHistory(
      chatId: '100-2-g1',
      lastMsgId: '99',
      pageSize: 50,
      reverse: false,
    );

    // 增量请求参数：lastMsgId 游标 + reverse=false 显式下发
    expect(capturedUrls, isNotEmpty, reason: 'fetchGroupHistory 应发出 HTTP 请求');
    final query = capturedUrls.first.queryParameters;
    expect(query['lastMsgId'], '99');
    expect(query['reverse'], 'false');

    // 服务端 readCount 解析进返回消息
    expect(messages, hasLength(1));
    expect(messages.single.readCount, 3);

    // 落库后本地读回 readCount 非空（重进群直接展示，不闪 0/4）
    final local = await s.client.getMessagesByChatId('100-2-g1', limit: 50);
    expect(local, hasLength(1));
    expect(local.single.readCount, 3);
  });

  test('已存在消息 readCount 随增量重拉更新（重进群已读数前进）', () async {
    http.Response responseWith(int readCount) => http.Response(
          json.encode({
            'code': 200,
            'data': {
              'messages': [
                {
                  'msgId': '100',
                  'msgContent': '群消息',
                  'msgFormat': 1,
                  'fromUserId': 'u1',
                  'msgStatus': 4,
                  'createTime': 1700000000000,
                  'readCount': readCount,
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
    var round = 0;
    XZLLIMClient.debugHttpClient = MockClient((request) async {
      round += 1;
      return round == 1 ? responseWith(1) : responseWith(5);
    });

    await s.client.fetchGroupHistory(
        chatId: '100-2-g1', lastMsgId: null, pageSize: 50, reverse: true);
    expect((await s.client.getMessagesByChatId('100-2-g1', limit: 50)).single.readCount, 1);

    await s.client.fetchGroupHistory(
        chatId: '100-2-g1', lastMsgId: '100', pageSize: 50, reverse: false);
    final local = await s.client.getMessagesByChatId('100-2-g1', limit: 50);
    expect(local.single.readCount, 5, reason: '已存在消息的 readCount 应被增量结果覆盖');
  });

  test('fetchGroupReadCounts 请求区间参数并解析 readCounts', () async {
    final captured = <Uri>[];
    XZLLIMClient.debugHttpClient = MockClient((request) async {
      captured.add(request.url);
      return http.Response(
        json.encode({
          'code': 200,
          'data': {
            'readCounts': [
              {'msgId': '60', 'readCount': 2},
              {'msgId': '90', 'readCount': 1},
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final result = await s.client.fetchGroupReadCounts(
      chatId: '100-2-g1',
      fromMsgId: '60',
      toMsgId: '100',
    );

    expect(captured, hasLength(1));
    expect(captured.single.path, contains('/group/read-counts'));
    final query = captured.single.queryParameters;
    expect(query['chatId'], '100-2-g1');
    expect(query['fromMsgId'], '60');
    expect(query['toMsgId'], '100');
    expect(result, hasLength(2));
    expect(result.first['msgId'], '60');
    expect(result.first['readCount'], 2);
    expect(result.last['readCount'], 1);
  });

  test('updateMessageReadCount 落库后本地读回（重进会话不闪烁）', () async {
    XZLLIMClient.debugHttpClient = MockClient((request) async {
      return http.Response(
        json.encode({
          'code': 200,
          'data': {
            'messages': [
              {
                'msgId': '100',
                'msgContent': '落库测试',
                'msgFormat': 1,
                'fromUserId': 'u1',
                'msgStatus': 4,
                'createTime': 1700000000000,
                'readCount': 1,
              },
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    await s.client.fetchGroupHistory(
        chatId: '100-2-g1', lastMsgId: null, pageSize: 50, reverse: true);

    await s.client.updateMessageReadCount('100-2-g1', '100', 7);

    final local = await s.client.getMessagesByChatId('100-2-g1', limit: 50);
    expect(local.single.readCount, 7,
        reason: '增量对齐落库后重进会话应直接读到持久化 readCount');
  });

  test('群成员缓存写入后读回（进群首帧直接渲染头像昵称）', () async {
    await s.client.saveGroupMembers('g1', [
      {'userId': 'u1', 'nickname': '小明', 'headImage': 'http://a/1.png', 'memberRole': 1},
      {'userId': 'u2', 'nickname': '小红', 'headImage': '', 'memberRole': 3},
    ]);

    final cached = await s.client.getCachedGroupMembers('g1');

    expect(cached, hasLength(2));
    final u1 = cached.firstWhere((m) => m['userId'] == 'u1');
    expect(u1['nickname'], '小明');
    expect(u1['headImage'], 'http://a/1.png');
    expect(u1['memberRole'], 1);
    // 覆盖写（同 userId 更新）不产生重复；名单里消失的成员同步剪除
    // （走查回归：原「只增不删」语义让已退群成员永久残留缓存，
    //  成员数在新旧名单间来回跳——「已读 0/4」↔「已读 0/5」）
    await s.client.saveGroupMembers('g1', [
      {'userId': 'u1', 'nickname': '小明2', 'headImage': 'http://a/2.png', 'memberRole': 1},
    ]);
    final again = await s.client.getCachedGroupMembers('g1');
    expect(again, hasLength(1));
    expect(again.firstWhere((m) => m['userId'] == 'u1')['nickname'], '小明2');
    expect(again.any((m) => m['userId'] == 'u2'), isFalse);
  });

  test('fetchGroupHistory 携带 fromNickname 落库后本地读回（首帧渲染昵称）', () async {
    XZLLIMClient.debugHttpClient = MockClient((request) async {
      return http.Response(
        json.encode({
          'code': 200,
          'data': {
            'messages': [
              {
                'msgId': '100',
                'msgContent': '昵称测试',
                'msgFormat': 1,
                'fromUserId': '147982419968',
                'fromNickname': '18211068791',
                'fromAvatar': 'http://a/k70.png',
                'msgStatus': 4,
                'createTime': 1700000000000,
              },
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    await s.client.fetchGroupHistory(
        chatId: '100-2-g1', lastMsgId: null, pageSize: 50, reverse: true);

    final local = await s.client.getMessagesByChatId('100-2-g1', limit: 50);
    expect(local.single.fromNickname, '18211068791',
        reason: '服务端昵称应落库，重进会话首帧直接渲染不闪烁');
    expect(local.single.fromAvatar, 'http://a/k70.png');
  });
}
