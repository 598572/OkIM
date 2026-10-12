import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/network/dio_client.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';

/// MobPush 推送服务（MethodChannel桥接实现）
///
/// 通过MethodChannel与原生MobPush SDK通信，
/// 管理推送初始化、设备Token注册和推送消息处理
class MobPushService extends GetxService {
  static MobPushService get to => Get.find<MobPushService>();

  /// MethodChannel用于与原生MobPush SDK通信
  static const MethodChannel _channel = MethodChannel('com.xzll.im/mobpush');

  /// 推送SDK的registrationId
  String? _registrationId;
  String? get registrationId => _registrationId;

  /// 是否已初始化
  bool _isInitialized = false;

  @override
  void onInit() {
    super.onInit();
    _setupMethodCallHandler();
  }

  /// 设置MethodChannel消息处理器（接收原生端回调）
  void _setupMethodCallHandler() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onMessageReceived':
          // 原生端收到推送消息回调（App在前台）
          _handleForegroundMessage(
            Map<String, dynamic>.from(call.arguments as Map),
          );
          break;

        case 'onNotificationClicked':
          // 用户点击通知栏消息
          handlePushMessage(Map<String, dynamic>.from(call.arguments as Map));
          break;

        case 'onRegistrationIdReceived':
          // 原生SDK获取到registrationId
          final regId = call.arguments as String?;
          if (regId != null && regId.isNotEmpty) {
            _registrationId = regId;
            info('[MobPush] 收到registrationId: $regId');
            // 自动注册到服务端（如果用户已登录）
            _tryRegisterDeviceToken();
          }
          break;

        default:
          info('[MobPush] 未处理的MethodChannel方法: ${call.method}');
      }
    });
  }

  /// 初始化 MobPush SDK
  Future<void> init() async {
    if (_isInitialized) {
      info('[MobPush] 已经初始化，跳过');
      return;
    }

    try {
      info('[MobPush] 开始初始化（MethodChannel桥接）...');

      // 通过MethodChannel调用原生SDK初始化
      // 原生端初始化完成后会通过 'onRegistrationIdReceived' 回调返回registrationId
      final regId = await _channel.invokeMethod<String>('init');
      if (regId != null && regId.isNotEmpty) {
        _registrationId = regId;
        info('[MobPush] 初始化成功，registrationId: $regId');
      } else {
        info('[MobPush] 初始化成功，等待原生端异步返回registrationId');
      }

      _isInitialized = true;
      info('[MobPush] 初始化完成');
    } on PlatformException catch (e, s) {
      error('[MobPush] 初始化失败（平台异常）: ${e.message}', s);
      // 初始化失败不阻塞应用启动
    } catch (e, s) {
      error('[MobPush] 初始化失败: $e', s);
    }
  }

  /// 如果用户已登录，自动注册设备Token到服务端
  void _tryRegisterDeviceToken() {
    try {
      if (!Get.isRegistered<AppData>()) return;

      final userId = Get.find<AppData>().user.value.id;
      if (userId.isNotEmpty) {
        registerDeviceToken(userId);
      }
    } catch (e, s) {
      error('[MobPush] 自动注册设备Token失败: $e', s);
    }
  }

  /// 向服务端注册设备Token
  ///
  /// 登录成功后调用，将MobPush的registrationId绑定到当前用户
  /// 服务端使用此registrationId向该设备推送消息
  Future<bool> registerDeviceToken(String userId) async {
    if (_registrationId == null || _registrationId!.isEmpty) {
      info('[MobPush] registrationId为空，跳过注册');
      return false;
    }

    try {
      info('[MobPush] 注册设备Token: userId=$userId, regId=$_registrationId');

      final response = await DioClient.dio.post(
        ApiConstants.pushRegister,
        data: {
          'registrationId': _registrationId,
          'platform': Platform.isAndroid ? 'android' : 'ios',
          'userId': userId,
        },
      );

      final code = response.data['code'];
      if (code == 1) {
        info('[MobPush] 设备Token注册成功: userId=$userId');
        return true;
      } else {
        error('[MobPush] 设备Token注册失败: ${response.data['msg']}');
        return false;
      }
    } catch (e, s) {
      error('[MobPush] 设备Token注册异常: $e', s);
      return false;
    }
  }

  /// 处理推送消息点击（从通知栏点击打开App）
  ///
  /// 根据推送extras中的chatType跳转到对应的聊天页面
  void handlePushMessage(Map<String, dynamic> message) {
    try {
      info('[MobPush] 处理推送点击: $message');

      final extras = message['extras'] as Map<String, dynamic>? ?? message;

      final type = extras['type'] as String?;
      final chatId = extras['chatId'] as String?;
      final fromUserId = extras['fromUserId'] as String?;
      final chatType = extras['chatType'] as int?; // 1=C2C, 2=群聊

      switch (type) {
        case 'c2c_message':
        case 'message':
          // 跳转到C2C聊天页面
          if (fromUserId != null) {
            info('[MobPush] 点击C2C消息推送，跳转聊天: from=$fromUserId, chatId=$chatId');
            Get.toNamed(
              RouterName.chat,
              // 与 redial 同契约：ChatLogic.onInit 强转 Conversation，传 Map 必崩
              arguments: Conversation(
                name: fromUserId,
                headImage: '',
                lastMessage: '',
                timestamp: '',
                userId: Get.find<AppData>().user.value.id,
                unreadCount: 0,
                chatType: 1,
                targetUserId: fromUserId,
                chatId: chatId ?? '',
              ),
            );
          }
          break;

        case 'group_message':
          // 跳转到群聊页面
          if (chatId != null) {
            info('[MobPush] 点击群聊消息推送，跳转群聊: chatId=$chatId');
            Get.toNamed(
              RouterName.groupChat,
              // groupChat 同样走 ChatView/ChatLogic，契约同 c2c：传 Conversation
              arguments: Conversation(
                name: extras['groupName'] as String? ?? chatId,
                headImage: extras['groupAvatar'] as String? ?? '',
                lastMessage: '',
                timestamp: '',
                userId: Get.find<AppData>().user.value.id,
                unreadCount: 0,
                chatType: 2,
                groupId: extras['groupId'] as String? ?? '',
                chatId: chatId,
              ),
            );
          }
          break;

        case 'call_offer':
          // 跳转到来电页面
          info('[MobPush] 点击通话推送');
          final roomName = extras['roomName'] as String?;
          final callType = extras['callType'] as int?;
          if (roomName != null) {
            Get.toNamed(
              RouterName.videoCall,
              arguments: {
                'roomName': roomName,
                'callType': callType ?? 1,
                'isIncoming': true,
              },
            );
          }
          break;

        default:
          info('[MobPush] 未处理的推送类型: $type，跳转到首页');
          // 未知类型推送，跳转到首页
          Get.toNamed(RouterName.home);
      }
    } catch (e, s) {
      error('[MobPush] 处理推送消息失败: $e', s);
    }
  }

  /// App前台收到推送消息时的处理
  ///
  /// 在App前台时，推送消息不会显示在通知栏，
  /// 需要自行展示本地通知或在App内显示
  void _handleForegroundMessage(Map<String, dynamic> message) {
    try {
      info('[MobPush] 前台收到推送消息: $message');

      final extras = message['extras'] as Map<String, dynamic>? ?? message;
      final title =
          message['title'] as String? ?? extras['title'] as String? ?? '新消息';
      final content =
          message['content'] as String? ?? extras['content'] as String? ?? '';
      final type = extras['type'] as String?;

      // 根据通知设置决定是否展示本地通知
      // TODO: 可以检查 NotificationSettingsController 的设置
      showLocalNotification(title: title, body: content, extras: extras);
    } catch (e, s) {
      error('[MobPush] 处理前台推送消息失败: $e', s);
    }
  }

  /// 展示本地通知（App在前台时收到推送消息）
  ///
  /// [title] 通知标题
  /// [body] 通知内容
  /// [extras] 额外数据，用于点击通知后的跳转
  void showLocalNotification({
    required String title,
    required String body,
    Map<String, dynamic>? extras,
  }) {
    try {
      // 通过MethodChannel调用原生端展示本地通知
      _channel.invokeMethod<bool>('showLocalNotification', {
        'title': title,
        'body': body,
        'extras': extras != null ? jsonEncode(extras) : '{}',
      });
      info('[MobPush] 已请求展示本地通知: title=$title');
    } on PlatformException catch (e, s) {
      error('[MobPush] 展示本地通知失败（平台异常）: ${e.message}', s);
    } catch (e, s) {
      error('[MobPush] 展示本地通知失败: $e', s);
    }
  }

  /// 取消所有本地通知
  void cancelAllNotifications() {
    try {
      _channel.invokeMethod<bool>('cancelAllNotifications');
      info('[MobPush] 已取消所有本地通知');
    } catch (e, s) {
      error('[MobPush] 取消本地通知失败: $e', s);
    }
  }

  @override
  void onClose() {
    info('[MobPush] 服务关闭');
    super.onClose();
  }
}
