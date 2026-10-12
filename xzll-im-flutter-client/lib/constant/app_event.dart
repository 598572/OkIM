import 'package:rxdart/rxdart.dart';
import 'package:xzll_im_flutter_client/models/domain/call_offer_message.dart';
import 'package:xzll_im_flutter_client/models/domain/chat_message.dart';
import 'package:xzll_im_flutter_client/models/domain/conversation.dart';
import 'package:xzll_im_flutter_client/models/domain/friend_request_push_message.dart';
import 'package:xzll_im_flutter_client/models/domain/message_status_changed_model.dart';
import 'package:xzll_im_flutter_client/models/enum/connectivity_status.dart';
import 'package:xzll_im_flutter_client/models/enum/web_socket_status.dart';

///事件通知总线
sealed class AppEvent {
  ///网络连接状态
  static BehaviorSubject<ConnectivityStatus> networkStatus =
      BehaviorSubject<ConnectivityStatus>.seeded(ConnectivityStatus.none);

  ///WebSocket连接状态
  static BehaviorSubject<WebSocketStatus> webSocketStatus = BehaviorSubject<WebSocketStatus>.seeded(
    WebSocketStatus.disconnected,
  );

  ///消息状态变化事件
  ///[MessageStatusChangedModel] 消息状态变化时的数据模型
  ///通过订阅[onMessageStatusChanged]来监听消息状态变化事件
  static PublishSubject<MessageStatusChangedModel> onMessageStatusChanged =
      PublishSubject<MessageStatusChangedModel>();

  /// 群聊撤回结果事件（仅请求方收到，治假成功）
  /// [Map<String, dynamic>] 包含 msgId(String)、success(bool)、reason(String)
  /// 通过订阅[onGroupWithdrawResult]监听群聊撤回被服务端拒绝
  static PublishSubject<Map<String, dynamic>> onGroupWithdrawResult =
      PublishSubject<Map<String, dynamic>>();

  ///收到新消息事件
  ///[ChatMessage] 收到的新消息
  ///通过订阅[onMessageReceived]来监听收到新消息事件
  static PublishSubject<ChatMessage> onMessageReceived = PublishSubject<ChatMessage>();

  ///会话列表更新事件
  ///[List<Conversation>] 更新后的会话列表
  ///通过订阅[onConversationsUpdated]来监听会话列表更新事件
  static PublishSubject<List<Conversation>> onConversationsUpdated =
      PublishSubject<List<Conversation>>();

  ///单个会话更新事件
  ///[Conversation] 更新后的会话
  ///通过订阅[onConversationUpdated]来监听单个会话更新事件
  static PublishSubject<Conversation> onConversationUpdated = PublishSubject<Conversation>();

  /// 单聊消息撤回事件（接收端：对方撤回了一条消息）
  /// [Map<String, dynamic>] 包含 chatId(String)、msgId(String)
  /// 通过订阅[onMessageWithdrawn]监听，用于实时更新会话列表的 lastMessage
  static PublishSubject<Map<String, dynamic>> onMessageWithdrawn =
      PublishSubject<Map<String, dynamic>>();

  /// 群系统消息（msgFormat=9，如"群名称已更新/群公告已更新/全员禁言"）到达事件。
  /// 会话列表监听后刷新，保证对端改群名/公告后无需手动下拉也能更新展示。
  static PublishSubject<void> onGroupSystemMessage = PublishSubject<void>();

  /// 好友申请推送回调
  static PublishSubject<FriendRequestPushMessage> onFriendRequestPush =
      PublishSubject<FriendRequestPushMessage>();

  /// 收到的消息ID列表
  /// [List<String>] 收到的消息ID列表
  /// 通过订阅[onMsgIdsReceived]来监听收到的消息ID列表
  static PublishSubject<List<String>> onMsgIdsReceived = PublishSubject<List<String>>();

  /// 当前打开的会话ID（用于上下文感知的ACK）
  /// [String] 当前打开的会话ID，空字符串表示没有打开的会话
  /// 通过设置[currentOpenChatId]来通知当前会话状态
  static BehaviorSubject<String> currentOpenChatId = BehaviorSubject<String>.seeded('');

  /// 会话列表更新完成事件（ConversationLogic更新完成后触发，供HomeLogic计算未读数）
  static PublishSubject<void> onConversationListChanged =
      PublishSubject<void>();

  /// 离线消息同步完成事件（参数为当前打开的chatId）
  static PublishSubject<String> onOfflineSyncComplete =
      PublishSubject<String>();

  /// 好友列表刷新事件
  /// [bool] true表示需要刷新好友列表
  /// 通过订阅[onFriendListRefresh]来监听好友列表刷新事件
  static PublishSubject<bool> onFriendListRefresh = PublishSubject<bool>();

  // ==================== 输入状态事件 ====================

  /// 对方输入状态变化事件
  /// [Map<String, dynamic>] 包含 fromUserId, typingType
  static PublishSubject<Map<String, dynamic>> onTypingStatusChanged =
      PublishSubject<Map<String, dynamic>>();

  // ==================== 已读回执事件 ====================

  /// 已读回执收到事件
  /// [Map<String, dynamic>] 包含 chatId, fromUserId, lastReadMsgId, chatType
  static PublishSubject<Map<String, dynamic>> onReadReceiptReceived =
      PublishSubject<Map<String, dynamic>>();

  // ==================== 好友在线状态事件 ====================

  /// 好友在线状态变更事件（CH7W-057 实时推送）
  /// [Map<String, dynamic>] 包含 fromUserId, online
  static PublishSubject<Map<String, dynamic>> onFriendPresenceChanged =
      PublishSubject<Map<String, dynamic>>();

  // ==================== 音视频通话事件 ====================

  /// 收到通话邀请事件
  /// [CallOfferMessage] 通话邀请数据
  static PublishSubject<CallOfferMessage> onCallOffer = PublishSubject<CallOfferMessage>();

  /// 通话被接听事件
  /// [Map<String, dynamic>] 包含 sessionId, from, to
  static PublishSubject<Map<String, dynamic>> onCallAnswer = PublishSubject<Map<String, dynamic>>();

  /// 通话被拒绝事件
  /// [Map<String, dynamic>] 包含 sessionId, from, to, reason
  static PublishSubject<Map<String, dynamic>> onCallReject = PublishSubject<Map<String, dynamic>>();

  /// 通话结束事件
  /// [Map<String, dynamic>] 包含 sessionId, from, to, duration
  static PublishSubject<Map<String, dynamic>> onCallEnd = PublishSubject<Map<String, dynamic>>();
}
