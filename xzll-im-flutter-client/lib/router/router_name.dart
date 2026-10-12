sealed class RouterName {
  ///启动页
  static const String splash = '/splash';

  ///登录页
  static const String login = '/login';

  ///注册页
  static const String register = '/register';

  ///首页
  static const String home = '/home';

  ///私聊
  static const String chat = '/chat';

  ///消息助手个人面板（第12章）
  static const String assistantPanel = '/assistantPanel';

  ///消息助手独立待办列表页（个人全局待办，会话列表 AppBar 直达）
  static const String assistantTodoList = '/assistantTodoList';

  /// M3 通用智能助手入口（跨会话聚合提问 + 全局待办）
  static const String assistantHome = '/assistantHome';

  ///搜索用户/添加好友
  static const String userSearch = '/userSearch';

  ///好友申请页面
  static const String friendRequest = '/friendRequest';

  ///个人资料页面
  static const String profile = '/profile';

  ///设置页面
  static const String settings = '/settings';


  ///好友资料页
  static const String friendProfile = '/friendProfile';

  ///新消息通知设置
  static const String notificationSettings = '/notificationSettings';

  ///通讯录
  static const String contacts = '/contacts';

  // ==================== 社交页面 ====================

  /// 圈子列表
  static const String circleList = '/circleList';

  /// 圈子详情
  static const String circleDetail = '/circleDetail';

  /// 创建圈子
  static const String circleCreate = '/circleCreate';

  /// 帖子列表
  static const String postList = '/postList';

  /// 帖子详情
  static const String postDetail = '/postDetail';

  /// 发帖
  static const String postCreate = '/postCreate';

  /// 附近的人
  static const String nearbyUsers = '/nearbyUsers';

  /// 话题列表
  static const String topicList = '/topicList';

  /// 话题详情
  static const String topicDetail = '/topicDetail';

  /// 话题帖子详情（s-postdetail 同构，客户端种子内容）

  /// 活动列表
  static const String activityList = '/activityList';

  /// 活动详情
  static const String activityDetail = '/activityDetail';

  /// 发起活动
  static const String activityCreate = '/activityCreate';

  /// 打招呼
  static const String greeting = '/greeting';

  // ==================== 好友 - 二维码（ch7 plan-polish） ====================

  /// 我的二维码
  static const String myQrcode = '/myQrcode';

  /// 扫一扫
  static const String scan = '/scan';

  // ==================== 发现页扩展（ch7 plan-discover-ext D2-D5） ====================

  /// 看一看（内容社区，客户端种子内容）
  static const String kankan = '/kankan';

  /// 文章阅读页（看一看卡片进入，客户端种子内容）

  /// 一起打卡
  static const String checkin = '/checkin';

  /// 群广场
  static const String plaza = '/plaza';

  /// 装扮中心（气泡皮肤 + 聊天背景）
  static const String deco = '/deco';

  // ==================== 群聊 ====================

  /// 群聊
  static const String groupChat = '/groupChat';

  /// 创建群组
  static const String groupCreate = '/groupCreate';

  /// 群组信息
  static const String groupInfo = '/groupInfo';

  /// 加入申请（群主审批，群信息页进入）
  static const String groupJoinRequests = '/groupJoinRequests';

  /// 群组成员
  static const String groupMembers = '/groupMembers';

  /// 群组列表（我加入的群）
  static const String groupList = '/groupList';

  // ==================== 我的（ch7d 片4） ====================

  /// 个人信息（s-meinfo，替换旧 profile 入口）
  static const String meInfo = '/meInfo';

  /// 我的设备（s-devices）
  static const String devices = '/devices';

  /// 表情商店（s-stickers）
  static const String stickers = '/stickers';

  /// 群公告独立展示页
  static const String groupNotice = '/groupNotice';

  /// 全局消息搜索
  static const String messageSearch = '/messageSearch';

  /// 全局搜索（新入口，支持搜索消息+联系人）
  static const String globalSearch = '/globalSearch';

  /// 转发消息页面
  static const String forwardMessage = '/forwardMessage';

  /// 收藏列表页面
  static const String favoriteList = '/favoriteList';

  // ==================== 账号管理（ch7） ====================

  /// 忘记密码（重置密码）页面
  static const String resetPassword = '/resetPassword';

  /// 账号与安全页面
  static const String accountSecurity = '/accountSecurity';

  /// 修改密码页面
  static const String changePassword = '/changePassword';

  // ==================== 音视频通话 ====================

  /// 视频通话
  static const String videoCall = '/videoCall';

  /// 来电页面
  static const String incomingCall = '/incomingCall';

  /// 通话记录
  static const String callHistory = '/callHistory';
}
