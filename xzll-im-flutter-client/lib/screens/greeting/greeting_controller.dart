import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/request/friend_request_send_request.dart';
import 'package:xzll_im_flutter_client/models/social/greeting.dart';
import 'package:xzll_im_flutter_client/models/request/social/send_greeting_request.dart';
import 'package:xzll_im_flutter_client/models/request/social/handle_greeting_request.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// 打招呼处理注入签名（单测替换网络 IO，与 NearbyController 注入风格一致）
typedef GreetingHandleFn =
    Future<ApiResponse<bool>> Function(HandleGreetingRequest request);
typedef FriendRequestSendFn =
    Future<ApiResponse<String>> Function(FriendRequestSendRequest request);

/// 招呼列表加载注入签名（PP-013 补钉：业务错误也进失败态，单测可注入错误响应）
typedef GreetingListFn =
    Future<ApiResponse<Map<String, dynamic>>> Function({int? page});

class GreetingController extends GetxController {
  GreetingController({
    GreetingHandleFn? handleGreetingImpl,
    FriendRequestSendFn? sendFriendRequestImpl,
    GreetingListFn? loadGreetingsImpl,
  }) : _handleGreetingImpl = handleGreetingImpl ?? _defaultHandleGreeting,
       _sendFriendRequestImpl =
           sendFriendRequestImpl ?? _defaultSendFriendRequest,
       _loadGreetingsImpl = loadGreetingsImpl ?? _defaultLoadGreetings;

  final GreetingHandleFn _handleGreetingImpl;
  final FriendRequestSendFn _sendFriendRequestImpl;
  final GreetingListFn _loadGreetingsImpl;

  static Future<ApiResponse<Map<String, dynamic>>> _defaultLoadGreetings({
    int? page,
  }) {
    return SocialService().getReceivedGreetings(page: page ?? 1);
  }

  static Future<ApiResponse<bool>> _defaultHandleGreeting(
    HandleGreetingRequest request,
  ) => SocialService().handleGreeting(request);

  static Future<ApiResponse<String>> _defaultSendFriendRequest(
    FriendRequestSendRequest request,
  ) => FriendService().sendFriendRequest(request);

  final RxList<Greeting> greetings = <Greeting>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool isSending = false.obs;
  final RxInt currentPage = 1.obs;
  final RxBool hasMore = true.obs;

  /// PP-013：加载失败标记（原先 catch 静默 → 失败被渲染成空态「还没有收到招呼」）
  final RxBool loadFailed = false.obs;
  final contentController = TextEditingController();

  static const List<String> presetGreetings = [
    '你好，很高兴认识你！',
    '你好呀，可以交个朋友吗？',
    '你好，你的主页很有趣！',
    '嗨，一起聊天吧！',
  ];

  @override
  void onInit() {
    super.onInit();
    loadGreetings();
  }

  @override
  void onClose() {
    contentController.dispose();
    super.onClose();
  }

  Future<void> loadGreetings() async {
    if (isLoading.value || !hasMore.value) return;
    isLoading(true);
    loadFailed(false);
    try {
      final result = await _loadGreetingsImpl(page: currentPage.value);
      if (result.success && result.data != null) {
        final list = result.data!['records'] as List<dynamic>? ?? [];
        if (list.isEmpty) {
          hasMore(false);
        } else {
          greetings.addAll(list.map((e) => Greeting.fromJson(e)));
          currentPage(currentPage.value + 1);
        }
      } else {
        // PP-013 补钉（2026-09-20）：业务错误（success=false，如会话被踢的 -23）
        // 此前既不加载数据也不置失败 → 首屏被渲染成「还没有收到招呼」假空态。
        // 与 catch 分支同口径：首屏（无旧数据可保留）置失败态驱动重试；
        // 已有数据时保留旧列表不打断。
        if (greetings.isEmpty) {
          loadFailed(true);
        }
      }
    } catch (_) {
      // PP-013：不再静默——首屏（无旧数据可保留）失败要驱动失败态+重试。
      // 已有数据时保留旧列表，只做非阻断提示。
      if (greetings.isEmpty) {
        loadFailed(true);
      }
    } finally {
      isLoading(false);
    }
  }

  Future<void> refresh() async {
    currentPage(1);
    hasMore(true);
    greetings.clear();
    await loadGreetings();
  }

  Future<void> sendGreeting(String toUserId, String content) async {
    isSending(true);
    try {
      final result = await SocialService().sendGreeting(
        SendGreetingRequest(toUserId: toUserId, content: content),
      );
      if (result.success) {
        Get.snackbar(
          '成功'.tr,
          '招呼已发送'.tr,
          backgroundColor: Colors.green,
          colorText: Colors.white,
        );
        Get.back();
      } else {
        Get.snackbar(
          '提示'.tr,
          result.message ?? '发送失败'.tr,
          backgroundColor: Colors.orange,
          colorText: Colors.white,
        );
      }
    } catch (e, s) {
      Get.snackbar(
        '错误'.tr,
        '网络异常'.tr,
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    } finally {
      isSending(false);
    }
  }

  /// 处理打招呼。接受后产品闭环（作者拍板 A 方案）：
  /// 自动以招呼内容发起好友申请（接受方→打招呼方），对方在新朋友页
  /// 同意后双向成好友（im-business 申请-同意链路含系统消息+会话）。
  Future<void> handleGreeting(Greeting greeting, String action) async {
    // PP-013：in-flight 守卫——原先接受/拒绝无防重入，连点两次会重复提交
    if (isSending.value) return;
    isSending(true);
    try {
      await _handleGreetingInner(greeting, action);
    } finally {
      isSending(false);
    }
  }

  Future<void> _handleGreetingInner(Greeting greeting, String action) async {
    final result = await _handleGreetingImpl(
      HandleGreetingRequest(
        greetingId: greeting.id,
        action: HandleGreetingRequest.actionCodeOf(action),
      ),
    );
    if (result.success) {
      var tipShown = false;
      if (action == 'accept') {
        tipShown = await _sendFriendRequest(greeting);
      }
      refresh();
      if (!tipShown) {
        Get.snackbar(
          '成功'.tr,
          action == 'accept' ? '已接受，好友申请已发送'.tr : '已拒绝'.tr,
          backgroundColor: Colors.green,
          colorText: Colors.white,
        );
      }
    } else {
      Get.snackbar(
        '提示'.tr,
        result.message ?? '操作失败'.tr,
        backgroundColor: Colors.orange,
        colorText: Colors.white,
      );
    }
  }

  /// 接受招呼后向对方发起好友申请（验证语=招呼内容）。
  /// 失败不阻塞主流程（招呼已接受；对方仍可在新朋友页收到后续申请）。
  /// 已是好友/已发过申请等服务端友好文案会提示用户（走查 7 轮：不再静默）。
  /// 返回是否已弹提示（true 时调用方不再弹成功 snackbar，避免叠加）。
  Future<bool> _sendFriendRequest(Greeting greeting) async {
    try {
      final currentUser = Get.find<AppData>().user.value;
      final result = await _sendFriendRequestImpl(
        FriendRequestSendRequest(
          fromUserId: currentUser.id,
          toUserId: greeting.fromUserId,
          requestMessage: greeting.content,
        ),
      );
      final tip = friendRequestBlockedTip(result);
      if (tip != null) {
        Get.snackbar(
          '提示'.tr,
          tip,
          backgroundColor: Colors.orange,
          colorText: Colors.white,
        );
        return true;
      }
    } catch (_) {
      // 网络等其他异常静默：申请失败可重试/下次进入新朋友页处理
    }
    return false;
  }

  /// 纯函数：好友申请响应 → 用户可读提示（null=成功或无需提示）。
  /// 服务端业务校验文案（ImFriendServiceImpl）：
  /// - "你们已经是好友了"
  /// - "已发送过好友申请，请等待对方处理"
  static String? friendRequestBlockedTip(ApiResponse<String> result) {
    if (result.success) return null;
    final msg = result.message ?? '';
    if (msg.contains('已经是好友')) return '对方已是你的好友，去聊天吧'.tr;
    if (msg.contains('已发送过好友申请')) return '已发送过好友申请，请等待对方处理'.tr;
    return null;
  }
}
