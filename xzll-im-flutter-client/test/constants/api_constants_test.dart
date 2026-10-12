import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/constant/app_config.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/request/social/handle_greeting_request.dart';

/// 社交 API 路径常量单测。
///
/// 锚定服务端路由（im-social 各 Controller 的 @RequestMapping 映射），
/// 防止客户端路径多拼/少拼段导致 404（删帖、处理招呼同款缺陷）。
void main() {
  group('ApiConstants.postDelete', () {
    test('删帖路径为 /social/post，不带 /delete 段（服务端 @DeleteMapping("/{id}")）', () {
      expect(
        ApiConstants.postDelete,
        '${AppConfig.baseUrl}/im-social/social/post',
      );
    });
  });

  group('ApiConstants.greetingHandle', () {
    test('处理招呼路径带 /handle/{greetingId}（服务端 @PostMapping("/handle/{id}")）', () {
      expect(
        ApiConstants.greetingHandle('12345'),
        '${AppConfig.baseUrl}/im-social/social/greeting/handle/12345',
      );
    });
  });

  group('HandleGreetingRequest.action', () {
    test('accept 映射为 0（服务端 0-接受）', () {
      expect(HandleGreetingRequest.actionCodeOf('accept'), 0);
    });

    test('reject 映射为 1（服务端 1-忽略）', () {
      expect(HandleGreetingRequest.actionCodeOf('reject'), 1);
    });

    test('toJson 的 action 是 int 而非字符串', () {
      final request = HandleGreetingRequest(greetingId: '1', action: 0);
      final json = request.toJson();
      expect(json['action'], isA<int>());
      expect(json['action'], 0);
    });
  });

  group('ApiConstants.getFullAvatarUrl 防御', () {
    test('JSON 数组字符串原样返回，不再拼前缀（防双包装 400）', () {
      const raw = '["http://a.com/1.png"]';
      expect(ApiConstants.getFullAvatarUrl(raw), raw);
    });

    test('带引号的串原样返回', () {
      const raw = '"http://a.com/1.png"';
      expect(ApiConstants.getFullAvatarUrl(raw), raw);
    });

    test('完整 URL 原样返回', () {
      expect(
        ApiConstants.getFullAvatarUrl('http://a.com/1.png'),
        'http://a.com/1.png',
      );
    });

    test('相对路径走网关白名单 s/<base64> 格式（不带换行）', () {
      const path = 'avatar/2026/08/abc.png';
      final encoded = base64Encode(utf8.encode(path));
      expect(encoded.contains('\n'), isFalse);
      expect(
        ApiConstants.getFullAvatarUrl(path),
        '${AppConfig.baseUrl}/im-business/api/file/s/$encoded',
      );
    });

    test('已是 s/<base64> 格式的原样拼接，避免二次编码', () {
      const path = 's/YXZhdGFyLzEucG5n';
      expect(
        ApiConstants.getFullAvatarUrl(path),
        '${AppConfig.baseUrl}/im-business/api/file/$path',
      );
    });

    test('base64 往返可还原出原始相对路径', () {
      const path = 'upload/img/头像 test.png';
      final url = ApiConstants.getFullAvatarUrl(path);
      final b64 = url.substring(url.lastIndexOf('/s/') + 3);
      expect(utf8.decode(base64Decode(b64)), path);
    });
  });

  group('ApiConstants.resolveMediaUrl（CH7W-050 媒体 URL 根修）', () {
    test('bucket 相对路径必须转 s/<base64> 短码（直拼被网关 200+JSON code=-13 假成功）',
        () {
      const path = '148047210496/avatar/a0daf6ac-a7e8-4027-a42f-90da617db491.jpg';
      final encoded = base64Encode(utf8.encode(path));
      expect(
        ApiConstants.resolveMediaUrl(path),
        '${AppConfig.baseUrl}/im-business/api/file/s/$encoded',
      );
    });

    test('语音 files/ 相对路径同样短码化', () {
      const path = '148047210496/files/voice_x.m4a';
      final encoded = base64Encode(utf8.encode(path));
      expect(
        ApiConstants.resolveMediaUrl(path),
        '${AppConfig.baseUrl}/im-business/api/file/s/$encoded',
      );
    });

    test('s/<base64> 开头原样拼文件接口，避免二次编码', () {
      const raw = 's/YXZhdGFyLzEucG5n';
      expect(
        ApiConstants.resolveMediaUrl(raw),
        '${AppConfig.baseUrl}/im-business/api/file/$raw',
      );
    });

    test('带首斜杠的相对路径等价处理', () {
      const path = 'avatar/x.jpg';
      final encoded = base64Encode(utf8.encode(path));
      expect(
        ApiConstants.resolveMediaUrl('/$path'),
        '${AppConfig.baseUrl}/im-business/api/file/s/$encoded',
      );
    });

    test('api/ 开头的业务相对路径拼 baseUrl/im-business，不走短码', () {
      expect(
        ApiConstants.resolveMediaUrl('api/user/profile/me'),
        '${AppConfig.baseUrl}/im-business/api/user/profile/me',
      );
    });

    test('完整 URL 缺 /im-business 前缀时补全（服务端历史 fileBaseUrl 配置）', () {
      expect(
        ApiConstants.resolveMediaUrl('http://otherhost/api/file/s/YWJj'),
        'http://otherhost/im-business/api/file/s/YWJj',
      );
    });

    test('规范完整 URL 原样返回', () {
      final url = '${AppConfig.baseUrl}/im-business/api/file/s/YWJj';
      expect(ApiConstants.resolveMediaUrl(url), url);
    });

    test('空输入返回空串', () {
      expect(ApiConstants.resolveMediaUrl(null), '');
      expect(ApiConstants.resolveMediaUrl(''), '');
    });
  });
}
