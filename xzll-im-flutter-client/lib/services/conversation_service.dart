import 'dart:convert';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_config.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/services/http_service.dart';
import 'package:xzll_im_sdk/xzll_im_sdk.dart';

// 会话列表请求模型
class ConversationListRequest {
  final String? msgId;
  final String? url;
  final int? msgCreateTime;
  final String? chatId;
  final int currentPage;
  final int pageSize;
  final String userId;

  ConversationListRequest({
    this.msgId,
    this.url,
    this.msgCreateTime,
    this.chatId,
    this.currentPage = 1,
    this.pageSize = 20,
    required this.userId,
  });

  Map<String, dynamic> toJson() {
    return {
      'msgId': msgId,
      'url': url,
      'msgCreateTime': msgCreateTime,
      'chatId': chatId,
      'currentPage': currentPage,
      'pageSize': pageSize,
      'userId': userId,
    };
  }
}

// 分页响应模型
class PageResponse<T> {
  final List<T> records;
  final int total;
  final int currentPage;
  final int pageSize;
  final bool hasNext;

  PageResponse({
    required this.records,
    required this.total,
    required this.currentPage,
    required this.pageSize,
    required this.hasNext,
  });

  factory PageResponse.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) fromJsonT,
  ) {
    return PageResponse<T>(
      records:
          (json['records'] as List<dynamic>?)
              ?.map((item) => fromJsonT(item as Map<String, dynamic>))
              .toList() ??
          [],
      total: json['total'] ?? 0,
      currentPage: json['currentPage'] ?? 1,
      pageSize: json['pageSize'] ?? 20,
      hasNext: json['hasNext'] ?? false,
    );
  }
}

/// 会话列表数据源（PP-067）：抽出接口以便控制器可注入替身做分页行为钉测。
/// `ConversationService` 是私有构造单例，无法继承。
abstract class ConversationListSource {
  Future<ApiResponse<List<Conversation>>> getConversationList({
    int currentPage,
    int pageSize,
  });
}

class ConversationService implements ConversationListSource {
  // 单例模式
  static final ConversationService _instance = ConversationService._internal();
  factory ConversationService() => _instance;
  ConversationService._internal();

  // API路径
  static const String _conversationPath = '/im-business/api/chat/lastChatList';

  AppData get _appData => Get.find<AppData>();
  final HttpService _httpService = HttpService();

  /// 获取会话列表
  @override
  Future<ApiResponse<List<Conversation>>> getConversationList({
    int currentPage = 1,
    int pageSize = 20,
  }) async {
    try {
      final url = Uri.parse('${AppConfig.baseUrl}$_conversationPath');
      final request = ConversationListRequest(
        userId: _appData.user.value.id,
        currentPage: currentPage,
        pageSize: pageSize,
      );

      info('📤 获取会话列表请求: ${jsonEncode(request.toJson())}');
      info('🔗 请求URL: $url');

      final response = await _httpService.post(
        url,
        body: jsonEncode(request.toJson()),
      );

      info('📥 会话列表响应状态: ${response.statusCode}');
      info('📥 会话列表响应头: ${response.headers}');
      info('📥 会话列表响应内容长度: ${response.body.length}');
      info('📥 会话列表响应内容: ${logPreview(response.body)}');

      if (response.statusCode == 200) {
        // 检查响应体是否为空
        if (response.body.isEmpty) {
          return ApiResponse.error('服务器返回空响应'.tr);
        }

        // 尝试解析JSON，捕获详细错误
        late final Map<String, dynamic> jsonData;
        try {
          jsonData = jsonDecode(response.body) as Map<String, dynamic>;
        } catch (e, s) {
          info('❌ JSON解析失败: $e');
          info(
            '❌ 响应体前100个字符: ${response.body.substring(0, response.body.length > 100 ? 100 : response.body.length)}',
          );
          return ApiResponse.error(
            '服务器返回数据格式错误: @error'.trParams({'error': e.toString()}),
          );
        }

        if (jsonData['code'] == 1) {
          final data = jsonData['data'];
          if (data is List) {
            final conversations = data
                .map((json) => _parseConversationFromJson(json))
                .toList();
            info('✅ 成功获取 ${conversations.length} 个会话');
            return ApiResponse.success(conversations);
          } else {
            return ApiResponse.error('数据格式不正确'.tr);
          }
        } else {
          return ApiResponse.error(jsonData['msg'] ?? '获取会话列表失败'.tr);
        }
      } else {
        try {
          final errorData = jsonDecode(response.body);
          final errorMsg =
              errorData['error'] ?? errorData['message'] ?? '获取会话列表失败';
          return ApiResponse.error(
            '服务器错误(@code): @msg'.trParams({
              'code': '${response.statusCode}',
              'msg': errorMsg,
            }),
          );
        } catch (e, s) {
          return ApiResponse.error(
            '获取会话列表失败(@code)'.trParams({'code': '${response.statusCode}'}),
          );
        }
      }
    } catch (e, s) {
      info('获取会话列表异常: $e');
      return ApiResponse.error('网络异常，请检查网络连接'.tr);
    }
  }

  /// 刷新会话列表（重新获取第一页）
  Future<ApiResponse<List<Conversation>>> refreshConversationList() async {
    return getConversationList(currentPage: 1, pageSize: 20);
  }

  /// 解析会话数据
  Conversation _parseConversationFromJson(Map<String, dynamic> json) {
    info('🔍 解析会话数据: $json');

    // 根据接口返回字段解析
    final chatId = json['chatId']?.toString() ?? '';
    final userId = json['userId']?.toString() ?? '';
    final chatType = _parseChatType(json, chatId);
    final groupId =
        json['groupId']?.toString() ?? _extractGroupIdFromChatId(chatId);
    final groupName = json['groupName']?.toString();
    final groupAvatar = json['groupAvatar']?.toString();
    final lastMsgFormat = json['lastMsgFormat'] ?? 0;
    final lastMessageContent = json['lastMessageContent'] ?? '';
    final lastMsgId = json['lastMsgId']?.toString();
    final lastMsgTime = json['lastMsgTime'];
    final unReadCount = json['unReadCount'] ?? 0;

    // ✅ 直接使用服务端返回的对方用户ID
    String? targetUserId = json['otherUserId']?.toString();
    info('🔍 解析otherUserId: ${json['otherUserId']} -> $targetUserId');

    // 🔄 如果没有otherUserId，尝试从fromId和toId推断
    if (targetUserId == null || targetUserId.isEmpty) {
      final fromId = json['fromId']?.toString();
      final toId = json['toId']?.toString();
      final currentUserId = userId; // 当前用户ID

      if (fromId != null && toId != null) {
        // 对方ID是不等于当前用户ID的那个
        targetUserId = fromId == currentUserId ? toId : fromId;
        info('🔄 从fromId($fromId)和toId($toId)推断出targetUserId: $targetUserId');
      } else {
        // 🔄 最后备用方案：从chatId解析
        targetUserId = _extractTargetUserIdFromChatId(chatId, userId);
        if (targetUserId != null) {
          info('🔄 从chatId($chatId)解析出targetUserId: $targetUserId');
        }
      }
    }

    // 格式化最后消息内容（根据消息类型）
    String formattedLastMessage = _formatLastMessage(
      lastMessageContent,
      lastMsgFormat,
    );

    info('💬 会话ID: $chatId');
    info('👤 目标用户ID: $targetUserId');
    info('💬 最后消息: $formattedLastMessage');
    info('⏰ 时间: $lastMsgTime');
    info('🔔 未读数: $unReadCount');

    return Conversation(
      name: targetUserId ?? '未知用户'.tr, // 暂时用ID，后续通过UserInfoService补充
      headImage: '', // 空字符串，避免NetworkImage加载本地资源错误
      lastMessage: formattedLastMessage,
      // CH7W-001：时间不再 service 层预格式化，存原始值由展示层统一格式化
      // （formatConversationTime），避免 push/加载双轨「HH:mm vs 昨天/星期X」割裂
      timestamp: lastMsgTime?.toString() ?? '',
      userId: userId,
      unreadCount: unReadCount as int,
      targetUserId: targetUserId,
      targetUserName: targetUserId, // 暂时用ID，后续通过UserInfoService补充
      targetUserAvatar: null, // 后续通过UserInfoService补充
      // 走查反馈：群头像右下角成员数角标（设计稿 .g-av .cnt，此前接口不下发
      // 该字段导致角标从不显示）
      memberCount: (json['memberCount'] as num?)?.toInt(),
      lastMsgFormat: lastMsgFormat,
      lastMsgId: lastMsgId,
      lastMsgTime: lastMsgTime,
      chatId: chatId, // 使用从服务端返回的chatId
      chatType: chatType,
      groupId: groupId,
      groupName: groupName,
      groupAvatar: groupAvatar,
      isPinned: json['pinned'] == 1,
      isMuted: json['muted'] == 1,
    );
  }

  int _parseChatType(Map<String, dynamic> json, String chatId) {
    final rawChatType = json['chatType'] ?? json['chatTypeCode'];
    if (rawChatType != null) {
      final parsed = int.tryParse(rawChatType.toString());
      if (parsed != null) return parsed;
    }
    final parsedFromChatId = ChatIdUtils.getChatTypeFromChatId(chatId);
    return parsedFromChatId > 0 ? parsedFromChatId : ChatIdUtils.chatTypeC2C;
  }

  String? _extractGroupIdFromChatId(String chatId) {
    final parts = chatId.split('-');
    if (parts.length >= 3 &&
        ChatIdUtils.getChatTypeFromChatId(chatId) ==
            ChatIdUtils.chatTypeGroup) {
      return parts[2];
    }
    return null;
  }

  /// 从chatId中提取目标用户ID（备用方案，现在优先使用otherUserId）
  String? _extractTargetUserIdFromChatId(String chatId, String currentUserId) {
    if (chatId.isEmpty) return null;

    // chatId格式: "100-1-1966369607918948352-1966479049087913984"
    // 需要提取不是当前用户的另一个用户ID
    List<String> parts = chatId.split('-');
    if (parts.length >= 4) {
      final userId1 = parts[2];
      final userId2 = parts[3];
      // 返回不是当前用户的那个ID
      return userId1 == currentUserId ? userId2 : userId1;
    }
    return null;
  }

  /// 格式化最后消息内容
  /// 根据后端 MsgFormatEnum: 1=文本消息, 2=语音消息, 3=位置消息
  String _formatLastMessage(String content, int format) {
    switch (format) {
      case 1: // TEXT_MSG - 文本消息
        return content.isEmpty ? '暂无消息'.tr : content;
      case 2: // VOICE_MSG - 语音消息
        return content.isEmpty ? '[语音]'.tr : '${'[语音]'.tr} $content';
      case 3: // LOCATION_MSG - 位置消息
        return content.isEmpty ? '[位置]'.tr : '${'[位置]'.tr} $content';
      default:
        return content.isEmpty ? '暂无消息'.tr : content;
    }
  }

  /// 解析时间戳
  DateTime _parseTimestamp(dynamic timestamp) {
    if (timestamp == null) return DateTime.now();

    if (timestamp is int) {
      // 如果是毫秒时间戳
      if (timestamp > 1000000000000) {
        return DateTime.fromMillisecondsSinceEpoch(timestamp);
      } else {
        // 如果是秒时间戳
        return DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
      }
    } else if (timestamp is String) {
      try {
        return DateTime.parse(timestamp);
      } catch (e, s) {
        return DateTime.now();
      }
    }

    return DateTime.now();
  }
}
