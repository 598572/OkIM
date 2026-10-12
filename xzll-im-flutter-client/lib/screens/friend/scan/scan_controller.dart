import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/user_search_result.dart';
import 'package:xzll_im_flutter_client/models/request/friend_request_send_request.dart';
import 'package:xzll_im_flutter_client/models/request/user_search_request.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/services/user_info_service.dart';
import 'package:xzll_im_flutter_client/utils/qr_payload.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';

/// 搜人执行器（供单测注入）
typedef ScanSearchExecutor = Future<UserSearchResult?> Function({
  required String keyword,
  required int searchType,
});

/// 接口报错文案是否为「已经是好友」（服务端不同版本文案不一，模糊匹配）
bool isAlreadyFriendError(String? message) {
  if (message == null) return false;
  return message.contains('已经是好友') || message.contains('已是好友');
}

/// 扫一扫控制器：解析二维码 → 本协议精确查人 → 页内底部结果卡（加好友/重新扫描）
class ScanController extends GetxController {
  ScanController({ScanSearchExecutor? searchExecutor})
      : _searchExecutor = searchExecutor ?? _defaultSearch;

  final ScanSearchExecutor _searchExecutor;
  final FriendService _friendService = FriendService();

  /// 识别出的用户（null = 未识别，取景扫描中）
  final Rx<UserSearchResult?> result = Rx<UserSearchResult?>(null);

  /// 结果卡上的申请是否已发送（按钮转「已发送」disabled）
  final RxBool requestSent = false.obs;

  /// 已是好友（搜索结果 friendStatus=1 或接口报「已经是好友」）：
  /// 按钮转「发消息」直达聊天，不再走添加流程
  final RxBool alreadyFriend = false.obs;

  /// 处理中防抖（相机 onDetect 会连发）
  bool _processing = false;

  /// 处理扫码内容：xzllim://user/{id} → 精确查人 → 结果卡；其他 → toast 原文
  Future<void> handleContent(String content) async {
    final text = content.trim();
    if (text.isEmpty || _processing) return;
    _processing = true;
    try {
      final userId = parseQrPayload(text);
      if (userId == null) {
        _toast('扫描结果：@text'.trParams({'text': text}));
        return;
      }
      final user = await _searchExecutor(keyword: userId, searchType: 1);
      if (user == null) {
        _toast('未找到该用户'.tr);
        return;
      }
      if (user.userId == AppData.to.currentUserId) {
        _toast('这是你自己的二维码'.tr);
        return;
      }
      result.value = user;
      requestSent.value = user.hasPendingRequest;
      alreadyFriend.value = user.isFriend;
    } finally {
      _processing = false;
    }
  }

  /// 重新扫描（照稿 srCancel：清结果卡恢复取景）
  void rescan() {
    result.value = null;
    requestSent.value = false;
    alreadyFriend.value = false;
  }

  /// 结果卡上添加好友（照稿 srAdd）：走已有申请接口，成功转「已发送」
  Future<void> sendFriendRequest() async {
    final user = result.value;
    if (user == null || requestSent.value) return;
    final message = await _askRequestMessage();
    if (message == null) return;
    try {
      final response = await _friendService.sendFriendRequest(
        FriendRequestSendRequest(
          fromUserId: AppData.to.currentUserId,
          toUserId: user.userId,
          requestMessage: message,
        ),
      );
      if (response.success) {
        requestSent.value = true;
        _toast('好友申请已发送，等待对方验证'.tr);
      } else if (isAlreadyFriendError(response.message)) {
        // 已是好友：不再裸报错，转「发消息」入口
        alreadyFriend.value = true;
        _toast('你们已经是好友了'.tr);
      } else {
        _toast(response.message ?? '发送失败'.tr);
      }
    } catch (_) {
      _toast('网络异常，发送失败'.tr);
    }
  }

  /// 申请消息输入（OkSheet.showInput；无上下文环境用默认文案直接发）
  Future<String?> _askRequestMessage() async {
    final ctx = Get.context;
    if (ctx == null) return '你好，我想添加你为好友'.tr;
    return OkSheet.showInput(
      ctx,
      title: '发送好友申请'.tr,
      hint: '输入申请消息…'.tr,
      initialValue: '你好，我想添加你为好友'.tr,
    );
  }

  /// 结果卡上发消息（照稿：进入与该用户的聊天）
  void startChat() {
    final user = result.value;
    if (user == null) return;
    final conversation = Conversation(
      name: user.displayName,
      headImage: user.headImage ?? 'assets/other_headImage.png',
      lastMessage: '',
      timestamp: '',
      userId: AppData.to.currentUserId,
      unreadCount: 0,
      targetUserId: user.userId,
      targetUserName: user.displayName,
      targetUserAvatar: user.headImage,
      chatId: null,
    );
    Get.toNamed(RouterName.chat, arguments: conversation);
  }

  void _toast(String message) {
    // 单测环境（Get.testMode）无上下文，跳过展示
    if (Get.testMode) return;
    OkToast.showToast(message, showIcon: false);
  }

  static Future<UserSearchResult?> _defaultSearch({
    required String keyword,
    required int searchType,
  }) async {
    final result = await FriendService().searchUsers(
      UserSearchRequest(
        keyword: keyword,
        searchType: searchType,
        currentUserId: AppData.to.currentUserId,
      ),
    );
    if (result.success && result.data != null && result.data!.isNotEmpty) {
      return result.data!.first;
    }
    // 兜底：search 未命中（服务端 S4 未部署、userId 未进匹配列）→
    // 按 userId 走 batchInfo 精确查（单查 1 个，上限 50 以内）
    return _lookupByUserId(keyword);
  }

  /// 按 userId 批量查用户信息（batchInfo），命中转 UserSearchResult（陌生态）。
  /// 纯兜底链路，不依赖 search 的匹配列；查不到/异常返回 null。
  static Future<UserSearchResult?> _lookupByUserId(String userId) async {
    try {
      final infos = await UserInfoService.batchGetUserInfo([userId]);
      final info = infos[userId];
      if (info == null || info.userName.isEmpty) return null;
      return UserSearchResult(
        userId: info.userId,
        userName: info.userName,
        userFullName: info.userFullName,
        headImage: info.headImage,
        sex: info.sex,
        friendStatus: 0,
        canSendRequest: true,
      );
    } catch (_) {
      return null;
    }
  }
}
