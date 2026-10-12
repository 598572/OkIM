import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';
import '../models/user_info.dart';
import '../config/api_config.dart';

/// 用户相关API
class UserApi {
  /// 统一请求超时时长
  static const Duration _timeout = Duration(seconds: 15);

  /// 统一请求头
  static Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer ${ApiConfig.token}',
  };

  /// 统一 GET 请求（带超时）
  static Future<http.Response> _getRequest(String url) {
    info('🌐 GET $url', tag: 'api', fields: {'method': 'GET', 'url': url});
    return http.get(Uri.parse(url), headers: _headers).timeout(_timeout);
  }

  /// 统一 POST 请求（带超时）
  static Future<http.Response> _postRequest(String url, {Object? body}) {
    info('🌐 POST $url', tag: 'api', fields: {'method': 'POST', 'url': url});
    info(
      '🔐 Authorization token prefix: ${_maskToken(ApiConfig.token)}',
      tag: 'api',
      fields: {'url': url},
    );
    return http
        .post(Uri.parse(url), headers: _headers, body: jsonEncode(body))
        .timeout(_timeout);
  }

  static String _maskToken(String? token) {
    if (token == null) return 'null';
    if (token.isEmpty) return 'empty';
    final prefix = token.length > 20 ? token.substring(0, 20) : token;
    return '$prefix... (len=${token.length})';
  }

  /// 统一 PUT 请求（带超时）
  static Future<http.Response> _putRequest(String url, {Object? body}) {
    info('🌐 PUT $url', tag: 'api', fields: {'method': 'PUT', 'url': url});
    return http
        .put(Uri.parse(url), headers: _headers, body: jsonEncode(body))
        .timeout(_timeout);
  }

  /// 统一 DELETE 请求（带超时）
  static Future<http.Response> _deleteRequest(String url) {
    info(
      '🌐 DELETE $url',
      tag: 'api',
      fields: {'method': 'DELETE', 'url': url},
    );
    return http.delete(Uri.parse(url), headers: _headers).timeout(_timeout);
  }

  /// 获取我的个人信息
  static Future<UserInfo?> getMyUserInfo() async {
    try {
      final response = await _getRequest(
        '${ApiConfig.baseUrl}/api/user/profile/me',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);

        // 适配API响应格式: { "code": 1, "msg": "响应成功", "data": {...} }
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final data = responseData['data'];
          info('Fetched my user info from /me endpoint: ${data['userName']}');

          // 转换为UserInfo格式
          return UserInfo(
            userId: data['userId']?.toString() ?? '',
            userName: data['userName']?.toString() ?? '',
            userFullName: data['userFullName']?.toString(),
            headImage: data['headImage']?.toString(),
            sex: data['sex'] != null
                ? int.tryParse(data['sex'].toString())
                : null,
          );
        }
        return null;
      } else {
        error('Failed to fetch my user info: ${response.statusCode}');
        return null;
      }
    } catch (e, s) {
      error('Error fetching my user info: $e', s);
      return null;
    }
  }

  /// 批量查询用户信息
  static Future<List<UserInfo>> batchGetUserInfo(List<String> userIds) async {
    if (userIds.isEmpty) return [];

    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/user/batchInfo',
        body: {'userIds': userIds, 'onlyBasicInfo': true},
      );

      if (response.statusCode == 200) {
        // REQ-FIX-006：先判业务 code；服务端结构 {code, msg, data: {users: [...]}}
        final parsed = parseWebBaseResponse(jsonDecode(response.body));
        if (!parsed.ok) {
          error('Failed to batch fetch users: ${parsed.msg}');
          return [];
        }

        // 处理返回结果（REQ-FIX-006：读 data.users，原实现读顶层 users 恒空）
        final users = <UserInfo>[];
        final data = parsed.data;
        if (data is Map && data['users'] is List) {
          for (final userJson in data['users'] as List) {
            users.add(UserInfo.fromJson(userJson));
          }
        }

        info('Batch fetched ${users.length} users from server');
        return users;
      } else {
        error('Failed to batch fetch users: ${response.statusCode}');
        return [];
      }
    } catch (e, s) {
      error('Error batch fetching users: $e', s);
      return [];
    }
  }

  /// 获取好友列表
  static Future<List<UserInfo>> getFriendList({
    int currentPage = 1,
    int pageSize = 100,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/friend/list',
        body: {
          'userId': ApiConfig.currentUserId,
          'currentPage': currentPage,
          'pageSize': pageSize,
        },
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);

        final friends = <UserInfo>[];
        // 适配API响应格式: { "code": 1, "msg": "...", "data": [...] }
        final listData =
            (responseData != null &&
                responseData['code'] == 1 &&
                responseData['data'] != null)
            ? responseData['data']
            : (responseData is List ? responseData : null);

        if (listData is List) {
          for (final friendJson in listData) {
            friends.add(
              UserInfo(
                // REQ-FIX-007：好友字段 null/类型兜底，不用强转（缺失会抛异常）
                userId: friendJson['friendId']?.toString() ?? '',
                userName: friendJson['friendName']?.toString() ?? '',
                userFullName: friendJson['friendFullName']?.toString(),
                headImage: friendJson['friendAvatar']?.toString(),
                sex: int.tryParse(friendJson['friendSex']?.toString() ?? ''),
              ),
            );
          }
        }

        info('Fetched ${friends.length} friends from server');
        return friends;
      } else {
        error('Failed to fetch friends: ${response.statusCode}');
        return [];
      }
    } catch (e, s) {
      error('Error fetching friends: $e', s);
      return [];
    }
  }

  /// 上传图片文件（群头像等通用用途，不更新当前用户头像）
  ///
  /// 注意：不能用 uploadAvatar（会改当前用户头像，导致群头像=群主头像）。
  static Future<String?> uploadChatImage(String filePath) async {
    try {
      final uri = Uri.parse('${ApiConfig.baseUrl}/api/file/uploadImage');
      final request = http.MultipartRequest('POST', uri);
      request.headers['Authorization'] = 'Bearer ${ApiConfig.token}';
      // 显式 Content-Type：服务端 uploadImage 校验 isImageFile，缺失会拒绝
      final ext = filePath.split('.').last.toLowerCase();
      final contentType = (ext == 'png' || ext == 'webp' || ext == 'gif' || ext == 'bmp')
          ? MediaType('image', ext == 'jpg' ? 'jpeg' : ext)
          : MediaType('image', 'jpeg');
      final fileBytes = await File(filePath).readAsBytes();
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        fileBytes,
        filename: 'group_avatar_${DateTime.now().millisecondsSinceEpoch}.$ext',
        contentType: contentType,
      ));
      final response = await request.send().timeout(_timeout);
      final body = await response.stream.bytesToString();
      if (response.statusCode == 200) {
        final data = jsonDecode(body);
        if (data is Map<String, dynamic> &&
            data['code'] == 1 &&
            data['data'] is Map<String, dynamic>) {
          final d = data['data'] as Map<String, dynamic>;
          final url = d['url']?.toString();
          if (url != null && url.isNotEmpty) {
            return ApiConstants.normalizeFileUrl(url);
          }
        }
        error('❌ 上传图片失败: ${data['msg'] ?? '未知错误'}');
      } else {
        error('❌ 上传图片请求失败: ${response.statusCode}');
      }
      return null;
    } catch (e, s) {
      error('❌ 上传图片异常: $e', s);
      return null;
    }
  }

  /// 根据会话ID查询C2C聊天记录（用于同步服务器消息）
  static Future<List<Map<String, dynamic>>> getChatMessages({
    required String chatId,
    required String userId,
    String? lastMsgId,
    int pageSize = 50,
    bool reverse = true,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/chat/c2c/history',
        body: {
          'chatId': chatId,
          'userId': userId,
          if (lastMsgId != null) 'lastMsgId': lastMsgId,
          'pageSize': pageSize,
          'reverse': reverse,
        },
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);

        // 适配API响应格式: { "code": 1, "msg": "响应成功", "data": { "messages": [...] } }
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final data = responseData['data'];
          final messages = data['messages'] as List<dynamic>? ?? [];

          info(
            'Fetched ${messages.length} messages from server for chatId: $chatId',
          );
          return messages.cast<Map<String, dynamic>>();
        }
        return [];
      } else {
        error('Failed to fetch chat messages: ${response.statusCode}');
        return [];
      }
    } catch (e, s) {
      error('Error fetching chat messages: $e', s);
      return [];
    }
  }

  /// 获取会话列表
  static Future<List<ChatItem>> getChatList({
    int currentPage = 1,
    int pageSize = 50,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/chat/lastChatList',
        body: {
          'userId': ApiConfig.currentUserId,
          'currentPage': currentPage,
          'pageSize': pageSize,
        },
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);

        final chatList = <ChatItem>[];
        // 适配API响应格式: { "code": 1, "msg": "...", "data": [...] }
        final listData =
            (responseData != null &&
                responseData['code'] == 1 &&
                responseData['data'] != null)
            ? responseData['data']
            : (responseData is List ? responseData : null);

        if (listData is List) {
          for (final chatJson in listData) {
            chatList.add(ChatItem.fromJson(chatJson));
          }
        }

        info('Fetched ${chatList.length} chats from server');
        return chatList;
      } else {
        error('Failed to fetch chat list: ${response.statusCode}');
        return [];
      }
    } catch (e, s) {
      error('Error fetching chat list: $e', s);
      return [];
    }
  }

  /// 删除会话（服务端持久化）
  ///
  /// [chatId] 会话ID
  ///
  /// 返回是否成功。成功后服务端清空 Redis 会话列表元数据，
  /// 重进会话列表时该会话不再自动出现（新消息到达会按既有链路重新建立）。
  static Future<bool> deleteConversation({required String chatId}) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/chat/delete',
        body: {'chatId': chatId},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 删除会话成功: $chatId');
          return true;
        } else {
          error('❌ 删除会话失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 删除会话请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 删除会话异常: $e', s);
      return false;
    }
  }

  /// 根据chatId获取C2C聊天历史记录（用于卸载重装后恢复聊天记录）
  ///
  /// [chatId] 会话ID，格式：100-1-123729160192-124948567040
  ///
  /// 返回消息列表，如果失败返回空列表
  static Future<List<Map<String, dynamic>>> getC2CChatHistory({
    required String chatId,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/chat/c2c/history',
        body: {'chatId': chatId},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);

        // 适配API响应格式: { "code": 1, "msg": "响应成功", "data": { "messages": [...] } }
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final data = responseData['data'];
          final messages = data['messages'] as List<dynamic>? ?? [];

          info(
            'Fetched ${messages.length} C2C chat history messages from server for chatId: $chatId',
          );
          return messages.cast<Map<String, dynamic>>();
        } else {
          error(
            'Failed to fetch C2C chat history: ${responseData['msg'] ?? 'Unknown error'}',
          );
          return [];
        }
      } else {
        error('Failed to fetch C2C chat history: ${response.statusCode}');
        return [];
      }
    } catch (e, s) {
      error('Error fetching C2C chat history: $e', s);
      return [];
    }
  }

  // ==================== 群组相关API ====================

  /// 创建群组
  ///
  /// [groupName] 群组名称
  /// [memberIds] 群成员ID列表（不含创建者自己）
  ///
  /// 返回创建的群组信息，失败返回null
  static Future<Map<String, dynamic>?> createGroup({
    required String groupName,
    required List<String> memberIds,
    String? groupAvatar,
    String? notice,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/group/create',
        body: {
          'groupName': groupName,
          'memberIds': memberIds,
          if (groupAvatar != null) 'groupAvatar': groupAvatar,
          if (notice != null) 'notice': notice,
        },
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final data = responseData['data'];
          if (data is Map<String, dynamic>) {
            info('✅ 创建群组成功(map): ${data['groupId']}');
            return data;
          }
          if (data is String) {
            info('✅ 创建群组成功(string): $data');
            return {'groupId': data, 'groupAvatar': groupAvatar ?? ''};
          }
          error('❌ 创建群组返回了未知成功结构: body=${logPreview(response.body)}');
          return null;
        } else {
          error(
            '❌ 创建群组失败: ${responseData['msg'] ?? 'Unknown error'}, body=${logPreview(response.body)}',
          );
          return null;
        }
      } else {
        error(
          '❌ 创建群组请求失败: ${response.statusCode}, body=${logPreview(response.body)}',
        );
        return null;
      }
    } catch (e, s) {
      error('❌ 创建群组异常: $e', s);
      return null;
    }
  }

  /// 获取群组信息
  ///
  /// [groupId] 群组ID
  ///
  /// 返回群组信息，失败返回null
  static Future<Map<String, dynamic>?> getGroupInfo({
    required String groupId,
  }) async {
    try {
      final response = await _getRequest(
        '${ApiConfig.baseUrl}/api/group/info/$groupId',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          info('✅ 获取群组信息成功: $groupId');
          return responseData['data'] as Map<String, dynamic>;
        } else {
          error('❌ 获取群组信息失败: ${responseData['msg'] ?? 'Unknown error'}');
          return null;
        }
      } else {
        error('❌ 获取群组信息请求失败: ${response.statusCode}');
        return null;
      }
    } catch (e, s) {
      error('❌ 获取群组信息异常: $e', s);
      return null;
    }
  }

  /// 获取群组成员列表
  ///
  /// [groupId] 群组ID
  ///
  /// 返回成员列表，失败返回空列表
  static Future<List<Map<String, dynamic>>> getGroupMembers({
    required String groupId,
  }) async {
    try {
      final response = await _getRequest(
        '${ApiConfig.baseUrl}/api/group/members/$groupId',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final data = responseData['data'];
          final members = data is List ? data : <dynamic>[];
          // PP-080：结构非 List 时原先照样打「✅ 成功…共0人」，把契约漂移伪装成正常空
          if (data is! List) {
            error('⚠️ 群成员响应结构非 List（${data.runtimeType}），按空处理: groupId=$groupId');
          }
          info('✅ 获取群组成员成功: $groupId, 共${members.length}人');
          return members.cast<Map<String, dynamic>>();
        } else {
          error('❌ 获取群组成员失败: ${responseData['msg'] ?? 'Unknown error'}');
          return [];
        }
      } else {
        error('❌ 获取群组成员请求失败: ${response.statusCode}');
        return [];
      }
    } catch (e, s) {
      error('❌ 获取群组成员异常: $e', s);
      return [];
    }
  }

  /// 获取群组列表
  ///
  /// 返回当前用户加入的所有群组列表，失败返回空列表
  static Future<List<Map<String, dynamic>>> getGroupList() async {
    try {
      final response = await _getRequest('${ApiConfig.baseUrl}/api/group/list');

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final data = responseData['data'];
          final groups = data is List ? data : <dynamic>[];
          // PP-080：同上——结构非 List 不能当正常空
          if (data is! List) {
            error('⚠️ 群列表响应结构非 List（${data.runtimeType}），按空处理');
          }
          info('✅ 获取群组列表成功，共${groups.length}个群');
          return groups.cast<Map<String, dynamic>>();
        } else {
          error('❌ 获取群组列表失败: ${responseData['msg'] ?? 'Unknown error'}');
          return [];
        }
      } else {
        error('❌ 获取群组列表请求失败: ${response.statusCode}');
        return [];
      }
    } catch (e, s) {
      error('❌ 获取群组列表异常: $e', s);
      return [];
    }
  }

  /// 获取群聊历史消息
  ///
  /// [chatId] 群聊chatId，格式: 100-2-*
  /// [lastMsgId] 分页游标，上一页最后一条消息ID
  /// [pageSize] 每页消息数量，默认50
  ///
  /// 后端使用@RequestParam接收参数，返回消息列表，失败返回空列表
  static Future<List<Map<String, dynamic>>> getGroupChatHistory({
    required String chatId,
    String? lastMsgId,
    int pageSize = 50,
  }) async {
    try {
      // 后端 @PostMapping("/group/history") + @RequestParam，需拼接查询参数
      final queryParams = {
        'chatId': chatId,
        'pageSize': pageSize.toString(),
        if (lastMsgId != null) 'lastMsgId': lastMsgId,
      };
      final queryString = queryParams.entries
          .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
          .join('&');

      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/chat/group/history?$queryString',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final data = responseData['data'];
          final messages = data['messages'] as List<dynamic>? ?? [];
          info('✅ 获取群聊历史消息成功: chatId=$chatId, 共${messages.length}条');
          return messages.cast<Map<String, dynamic>>();
        } else {
          error('❌ 获取群聊历史消息失败: ${responseData['msg'] ?? 'Unknown error'}');
          return [];
        }
      } else {
        error('❌ 获取群聊历史消息请求失败: ${response.statusCode}');
        return [];
      }
    } catch (e, s) {
      error('❌ 获取群聊历史消息异常: $e', s);
      return [];
    }
  }

  /// 解散群组（仅群主可调用）
  ///
  /// [groupId] 群组ID
  ///
  /// 返回是否成功
  static Future<bool> dissolveGroup({required String groupId}) async {
    try {
      final response = await _deleteRequest(
        '${ApiConfig.baseUrl}/api/group/dissolve/$groupId',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 解散群组成功: $groupId');
          return true;
        } else {
          error('❌ 解散群组失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 解散群组请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 解散群组异常: $e', s);
      return false;
    }
  }

  /// 退出群组
  ///
  /// [groupId] 群组ID
  ///
  /// 返回是否成功
  static Future<bool> quitGroup({required String groupId}) async {
    try {
      final response = await _deleteRequest(
        '${ApiConfig.baseUrl}/api/group/quit/$groupId',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 退出群组成功: $groupId');
          return true;
        } else {
          error('❌ 退出群组失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 退出群组请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 退出群组异常: $e', s);
      return false;
    }
  }

  /// 移除群成员（踢人，仅群主可调用）
  ///
  /// [groupId] 群组ID
  /// [memberIds] 要移除的成员ID列表
  ///
  /// 返回成功移除的成员数量
  static Future<int> removeGroupMembers({
    required String groupId,
    required List<String> memberIds,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/group/members/remove',
        body: {'groupId': groupId, 'memberIds': memberIds},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final count = responseData['data'] as int;
          info('✅ 移除群成员成功: $groupId, 移除$count人');
          return count;
        } else {
          error('❌ 移除群成员失败: ${responseData['msg'] ?? 'Unknown error'}');
          return 0;
        }
      } else {
        error('❌ 移除群成员请求失败: ${response.statusCode}');
        return 0;
      }
    } catch (e, s) {
      error('❌ 移除群成员异常: $e', s);
      return 0;
    }
  }

  /// 添加群成员
  ///
  /// [groupId] 群组ID
  /// [memberIds] 要添加的用户ID列表
  ///
  /// 返回成功添加的成员数量
  /// 添加群成员（CH7W-033：返回 (count, message)，失败时透传服务端 msg，
  /// 供调用方给明确反馈——原实现只返回 int，服务端「群成员数量已达上限」等
  /// 文案被丢弃，UI 只能统一提示「添加群成员失败」）
  static Future<({int count, String message})> addGroupMembers({
    required String groupId,
    required List<String> memberIds,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/group/members/add',
        body: {'groupId': groupId, 'memberIds': memberIds},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          final count = responseData['data'] as int;
          info('✅ 添加群成员成功: $groupId, 添加$count人');
          return (count: count, message: '');
        } else {
          final message =
              responseData != null && responseData['msg'] is String
                  ? responseData['msg'] as String
                  : '';
          error('❌ 添加群成员失败: ${message.isEmpty ? 'Unknown error' : message}');
          return (count: 0, message: message);
        }
      } else {
        error('❌ 添加群成员请求失败: ${response.statusCode}');
        return (count: 0, message: '');
      }
    } catch (e, s) {
      error('❌ 添加群成员异常: $e', s);
      return (count: 0, message: '');
    }
  }

  /// 更新群成员角色（设置/取消管理员，仅群主可调用）
  ///
  /// [groupId] 群组ID
  /// [userId] 目标用户ID
  /// [role] 角色: 'owner'群主, 'admin'管理员, 'member'普通成员
  ///
  /// 返回是否成功
  static Future<bool> updateMemberRole({
    required String groupId,
    required String userId,
    required String role,
  }) async {
    try {
      final response = await _putRequest(
        '${ApiConfig.baseUrl}/api/group/member/role',
        body: {'groupId': groupId, 'userId': userId, 'role': role},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 更新群成员角色成功: $groupId, userId=$userId, role=$role');
          return true;
        } else {
          error('❌ 更新群成员角色失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 更新群成员角色请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 更新群成员角色异常: $e', s);
      return false;
    }
  }

  /// 单人禁言/解禁（feat-group-permissions）
  ///
  /// [groupId] 群组ID
  /// [userId] 目标用户ID
  /// [muteFlag] 0=解禁, 1=禁言
  ///
  /// 返回是否成功
  static Future<bool> muteMember({
    required String groupId,
    required String userId,
    required int muteFlag,
  }) async {
    try {
      final response = await _putRequest(
        '${ApiConfig.baseUrl}/api/group/member/mute',
        body: {'groupId': groupId, 'userId': userId, 'muteFlag': muteFlag},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 群成员禁言设置成功: $groupId, userId=$userId, muteFlag=$muteFlag');
          return true;
        } else {
          error('❌ 群成员禁言设置失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 群成员禁言请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 群成员禁言异常: $e', s);
      return false;
    }
  }

  /// 全员禁言开关（feat-group-permissions）
  ///
  /// [groupId] 群组ID
  /// [allMuted] 0=关闭全员禁言, 1=开启全员禁言
  ///
  /// 返回是否成功
  static Future<bool> muteAll({
    required String groupId,
    required int allMuted,
  }) async {
    try {
      final response = await _putRequest(
        '${ApiConfig.baseUrl}/api/group/mute-all',
        body: {'groupId': groupId, 'allMuted': allMuted},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 全员禁言设置成功: $groupId, allMuted=$allMuted');
          return true;
        } else {
          error('❌ 全员禁言设置失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 全员禁言请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 全员禁言异常: $e', s);
      return false;
    }
  }

  /// 转让群主（feat-group-permissions，仅群主可调用）
  ///
  /// [groupId] 群组ID
  /// [targetUserId] 目标新群主ID（不能是自己）
  ///
  /// 返回是否成功
  static Future<bool> transferOwner({
    required String groupId,
    required String targetUserId,
  }) async {
    try {
      final response = await _putRequest(
        '${ApiConfig.baseUrl}/api/group/transfer',
        body: {'groupId': groupId, 'targetUserId': targetUserId},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 转让群主成功: $groupId, targetUserId=$targetUserId');
          return true;
        } else {
          error('❌ 转让群主失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 转让群主请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 转让群主异常: $e', s);
      return false;
    }
  }

  /// 修改群组信息（名称、头像、公告、描述等）
  ///
  /// [groupId] 群组ID
  /// [groupName] 群组名称（可选）
  /// [groupAvatar] 群组头像（可选）
  /// [notice] 群公告（可选）
  /// [groupDesc] 群描述（可选，服务端 UpdateGroupAO 已支持）
  ///
  /// 返回是否成功
  static Future<bool> updateGroupInfo({
    required String groupId,
    String? groupName,
    String? groupAvatar,
    String? notice,
    String? groupDesc,
  }) async {
    try {
      final body = buildGroupUpdateBody(
        groupId: groupId,
        groupName: groupName,
        groupAvatar: groupAvatar,
        notice: notice,
        groupDesc: groupDesc,
      );

      final response = await _putRequest(
        '${ApiConfig.baseUrl}/api/group/update',
        body: body,
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 修改群组信息成功: $groupId');
          return true;
        } else {
          error('❌ 修改群组信息失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 修改群组信息请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 修改群组信息异常: $e', s);
      return false;
    }
  }

  // ==================== 通知设置API ====================

  /// 获取通知设置
  ///
  /// 返回通知设置Map，失败返回null
  static Future<Map<String, dynamic>?> getNotificationSettings() async {
    try {
      final response = await _getRequest(
        '${ApiConfig.baseUrl}/api/notification/settings',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          info('✅ 获取通知设置成功');
          return responseData['data'] as Map<String, dynamic>;
        } else {
          error('❌ 获取通知设置失败: ${responseData['msg'] ?? 'Unknown error'}');
          return null;
        }
      } else {
        error('❌ 获取通知设置请求失败: ${response.statusCode}');
        return null;
      }
    } catch (e, s) {
      error('❌ 获取通知设置异常: $e', s);
      return null;
    }
  }

  /// 更新通知设置
  ///
  /// [settings] 通知设置Map，字段契约对齐服务端 NotificationSettingsAO：
  /// - pushEnabled: 总通知开关
  /// - groupPushEnabled: 群聊通知开关
  /// - c2cPushEnabled: C2C通知开关
  /// - quietHoursStart/quietHoursEnd: 免打扰时段（关闭免打扰时为 null）
  /// - showPreview: 是否显示消息预览
  /// 字段映射见 pages/notification_settings_mapper.dart
  ///
  /// 返回是否成功
  static Future<bool> updateNotificationSettings(
    Map<String, dynamic> settings,
  ) async {
    try {
      final response = await _putRequest(
        '${ApiConfig.baseUrl}/api/notification/settings',
        body: settings,
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 更新通知设置成功');
          return true;
        } else {
          error('❌ 更新通知设置失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 更新通知设置请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 更新通知设置异常: $e', s);
      return false;
    }
  }

  // ==================== 消息搜索API ====================

  /// 全局搜索消息
  ///
  /// [keyword] 搜索关键词
  /// [page] 页码（从1开始），默认1
  /// [size] 每页数量，默认20
  ///
  /// 返回搜索结果Map，包含 total、messages、groupByChatId、hasMore
  /// 失败返回null
  static Future<Map<String, dynamic>?> searchMessages({
    required String keyword,
    int page = 1,
    int size = 20,
  }) async {
    try {
      final response = await _getRequest(
        '${ApiConfig.baseUrl}/api/message/search?keyword=${Uri.encodeComponent(keyword)}&page=$page&size=$size',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          info('✅ 消息搜索成功: keyword=$keyword, page=$page');
          return responseData['data'] as Map<String, dynamic>;
        } else {
          error('❌ 消息搜索失败: ${responseData['msg'] ?? 'Unknown error'}');
          return null;
        }
      } else {
        error('❌ 消息搜索请求失败: ${response.statusCode}');
        return null;
      }
    } catch (e, s) {
      error('❌ 消息搜索异常: $e', s);
      return null;
    }
  }

  /// 在指定会话中搜索消息
  ///
  /// [chatId] 会话ID
  /// [keyword] 搜索关键词
  /// [page] 页码
  /// [size] 每页数量
  ///
  /// 返回搜索结果Map，失败返回null
  static Future<Map<String, dynamic>?> searchMessagesInChat({
    required String chatId,
    required String keyword,
    int page = 1,
    int size = 20,
  }) async {
    try {
      final response = await _getRequest(
        '${ApiConfig.baseUrl}/api/message/search/in-chat?chatId=${Uri.encodeComponent(chatId)}&keyword=${Uri.encodeComponent(keyword)}&page=$page&size=$size',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          info('✅ 会话内消息搜索成功: chatId=$chatId, keyword=$keyword');
          return responseData['data'] as Map<String, dynamic>;
        } else {
          error('❌ 会话内消息搜索失败: ${responseData['msg'] ?? 'Unknown error'}');
          return null;
        }
      } else {
        error('❌ 会话内消息搜索请求失败: ${response.statusCode}');
        return null;
      }
    } catch (e, s) {
      error('❌ 会话内消息搜索异常: $e', s);
      return null;
    }
  }

  // ==================== 消息操作API ====================

  /// 转发消息
  ///
  /// [msgId] 原始消息ID
  /// [targetChatId] 目标会话ID
  /// [chatType] 会话类型 (1=C2C, 2=群聊)
  static Future<bool> forwardMessage({
    required int? msgId,
    required String targetChatId,
    int chatType = 1,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/message/forward',
        body: {
          // 雪花ID超过 2^53，JSON number 会被服务端按 double 转成科学计数法
          // （实测 "2.0870121169578476E18" 导致“源消息不存在”），必须显式字符串传输。
          'msgId': msgId?.toString(),
          'targetChatId': targetChatId,
          'chatType': chatType,
        },
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 消息转发成功');
          return true;
        } else {
          error('❌ 消息转发失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 消息转发请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 消息转发异常: $e', s);
      return false;
    }
  }

  /// 收藏消息
  ///
  /// [msgId] 消息ID（客户端消息唯一标识）
  /// [fromUserId] 消息发送者ID
  /// [toUserId] 消息接收者ID/群ID
  /// [chatId] 会话ID
  /// [msgType] 消息类型
  /// [msgContent] 消息内容
  /// [groupId] 群组ID（群聊消息可选）
  static Future<bool> addFavorite({
    required String msgId,
    String? fromUserId,
    String? toUserId,
    String? chatId,
    int msgType = 1,
    String? msgContent,
    String? groupId,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/msg/favorite/add',
        body: {
          'msgId': msgId,
          if (fromUserId != null) 'fromUserId': fromUserId,
          if (toUserId != null) 'toUserId': toUserId,
          if (chatId != null) 'chatId': chatId,
          'msgType': msgType,
          if (msgContent != null) 'msgContent': msgContent,
          if (groupId != null) 'groupId': groupId,
        },
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 消息收藏成功');
          return true;
        } else {
          error('❌ 消息收藏失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 消息收藏请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 消息收藏异常: $e', s);
      return false;
    }
  }

  /// 取消收藏消息
  static Future<bool> removeFavorite({required String msgId}) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/msg/favorite/remove',
        body: {'msgId': msgId},
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 取消收藏成功');
          return true;
        } else {
          error('❌ 取消收藏失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 取消收藏请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 取消收藏异常: $e', s);
      return false;
    }
  }

  /// 合并转发消息
  ///
  /// [sourceChatId] 源会话ID
  /// [targetChatId] 目标会话ID
  /// [msgIds] 选中消息ID列表
  /// [userId] 当前用户ID
  static Future<bool> mergeForwardMessage({
    required String sourceChatId,
    required String targetChatId,
    required List<String> msgIds,
    required String userId,
  }) async {
    try {
      final response = await _postRequest(
        '${ApiConfig.baseUrl}/api/message/merge-forward',
        body: {
          'sourceChatId': sourceChatId,
          'targetChatId': targetChatId,
          'msgIds': msgIds,
          'userId': userId,
        },
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null && responseData['code'] == 1) {
          info('✅ 合并转发成功');
          return true;
        } else {
          error('❌ 合并转发失败: ${responseData['msg'] ?? 'Unknown error'}');
          return false;
        }
      } else {
        error('❌ 合并转发请求失败: ${response.statusCode}');
        return false;
      }
    } catch (e, s) {
      error('❌ 合并转发异常: $e', s);
      return false;
    }
  }

  /// 获取收藏列表（服务端持久化，支持多设备同步）
  static Future<Map<String, dynamic>?> getFavorites({
    int? lastId,
    int pageSize = 50,
  }) async {
    try {
      final queryString =
          'pageSize=$pageSize${lastId != null ? '&lastId=$lastId' : ''}';
      final response = await _getRequest(
        '${ApiConfig.baseUrl}/api/msg/favorite/list?$queryString',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData != null &&
            responseData['code'] == 1 &&
            responseData['data'] != null) {
          info('✅ 获取收藏列表成功');
          return responseData['data'] as Map<String, dynamic>;
        } else {
          error('❌ 获取收藏列表失败: ${responseData['msg'] ?? 'Unknown error'}');
          return null;
        }
      } else {
        error('❌ 获取收藏列表请求失败: ${response.statusCode}');
        return null;
      }
    } catch (e, s) {
      error('❌ 获取收藏列表异常: $e', s);
      return null;
    }
  }
}

/// 构造群信息更新请求体（纯函数，抽出便于单测钉住 groupDesc 接线）。
///
/// 只携带非 null 字段：字段为 null 表示「不修改」，请求体不出该键，
/// 避免误覆盖服务端原值。
Map<String, dynamic> buildGroupUpdateBody({
  required String groupId,
  String? groupName,
  String? groupAvatar,
  String? notice,
  String? groupDesc,
}) {
  return <String, dynamic>{
    'groupId': groupId,
    if (groupName != null) 'groupName': groupName,
    if (groupAvatar != null) 'groupAvatar': groupAvatar,
    if (notice != null) 'notice': notice,
    if (groupDesc != null) 'groupDesc': groupDesc,
  };
}
