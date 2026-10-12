import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/screens/auth/login/login_binding.dart';
import 'package:xzll_im_flutter_client/screens/auth/login/login_view.dart';
import 'package:xzll_im_flutter_client/screens/auth/register/register_binding.dart';
import 'package:xzll_im_flutter_client/screens/auth/register/register_view.dart';
import 'package:xzll_im_flutter_client/screens/auth/reset_password/reset_password_binding.dart';
import 'package:xzll_im_flutter_client/screens/auth/reset_password/reset_password_view.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_binding.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_view.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_todo_page.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_universal_page.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_binding.dart';
import 'package:xzll_im_flutter_client/screens/chat/chat_view.dart';
import 'package:xzll_im_flutter_client/screens/home/home_binding.dart';
import 'package:xzll_im_flutter_client/screens/home/home_page.dart';
import 'package:xzll_im_flutter_client/screens/splash/splash_binding.dart';
import 'package:xzll_im_flutter_client/screens/splash/splash_page.dart';
import 'package:xzll_im_flutter_client/screens/user_search_screen.dart';
import 'package:xzll_im_flutter_client/screens/friend_request_screen.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_view.dart';
import 'package:xzll_im_flutter_client/screens/contacts/contacts_binding.dart';
import 'package:xzll_im_flutter_client/screens/contacts/friend_profile_page.dart';
import '../pages/account_security_page.dart';
import '../pages/settings_page.dart';
import 'package:xzll_im_flutter_client/screens/mine/change_password/change_password_binding.dart';
import 'package:xzll_im_flutter_client/screens/mine/change_password/change_password_view.dart';
import '../pages/notification_settings_page.dart';
import '../controllers/profile_controller.dart';
// Social pages
import 'package:xzll_im_flutter_client/screens/circle/circle_list/circle_list_binding.dart';
import 'package:xzll_im_flutter_client/screens/circle/circle_list/circle_list_view.dart';
import 'package:xzll_im_flutter_client/screens/circle/circle_detail/circle_detail_binding.dart';
import 'package:xzll_im_flutter_client/screens/circle/circle_detail/circle_detail_view.dart';
import 'package:xzll_im_flutter_client/screens/circle/circle_create/circle_create_binding.dart';
import 'package:xzll_im_flutter_client/screens/circle/circle_create/circle_create_view.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_binding.dart';
import 'package:xzll_im_flutter_client/screens/post/post_list/post_list_view.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_binding.dart';
import 'package:xzll_im_flutter_client/screens/post/post_detail/post_detail_view.dart';
import 'package:xzll_im_flutter_client/screens/post/post_create/post_create_binding.dart';
import 'package:xzll_im_flutter_client/screens/post/post_create/post_create_view.dart';
import 'package:xzll_im_flutter_client/screens/activity/activity_list/activity_list_binding.dart';
import 'package:xzll_im_flutter_client/screens/activity/activity_list/activity_list_view.dart';
import 'package:xzll_im_flutter_client/screens/activity/activity_detail/activity_detail_binding.dart';
import 'package:xzll_im_flutter_client/screens/activity/activity_detail/activity_detail_view.dart';
import 'package:xzll_im_flutter_client/screens/activity/activity_create/activity_create_binding.dart';
import 'package:xzll_im_flutter_client/screens/activity/activity_create/activity_create_view.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_binding.dart';
import 'package:xzll_im_flutter_client/screens/discover/nearby/nearby_view.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_list/topic_list_binding.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_list/topic_list_view.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_detail/topic_detail_binding.dart';
import 'package:xzll_im_flutter_client/screens/discover/topic_detail/topic_detail_view.dart';
import 'package:xzll_im_flutter_client/screens/greeting/greeting_binding.dart';
import 'package:xzll_im_flutter_client/screens/greeting/greeting_view.dart';
// Discover ext pages (ch7 D2-D5)
import 'package:xzll_im_flutter_client/screens/discover/kankan/kankan_binding.dart';
import 'package:xzll_im_flutter_client/screens/discover/kankan/kankan_view.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_binding.dart';
import 'package:xzll_im_flutter_client/screens/discover/checkin/checkin_view.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_binding.dart';
import 'package:xzll_im_flutter_client/screens/discover/plaza/plaza_view.dart';
import 'package:xzll_im_flutter_client/screens/discover/deco/deco_view.dart';
import 'package:xzll_im_flutter_client/screens/video_call/video_call_binding.dart';
import 'package:xzll_im_flutter_client/screens/video_call/video_call_view.dart';
import 'package:xzll_im_flutter_client/screens/incoming_call/incoming_call_binding.dart';
import 'package:xzll_im_flutter_client/screens/incoming_call/incoming_call_view.dart';
import 'package:xzll_im_flutter_client/screens/call_history/call_history_binding.dart';
import 'package:xzll_im_flutter_client/screens/call_history/call_history_view.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_binding.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_view.dart';
import 'package:xzll_im_flutter_client/screens/chat/forward_message_page.dart';
import 'package:xzll_im_flutter_client/screens/favorite/favorite_list_view.dart';
// Group pages
import 'package:xzll_im_flutter_client/screens/group/group_create/group_create_binding.dart';
import 'package:xzll_im_flutter_client/screens/group/group_create/group_create_view.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_binding.dart';
import 'package:xzll_im_flutter_client/screens/group/group_info/group_info_view.dart';
import 'package:xzll_im_flutter_client/screens/group/group_join_requests/group_join_requests_binding.dart';
import 'package:xzll_im_flutter_client/screens/group/group_join_requests/group_join_requests_view.dart';
import 'package:xzll_im_flutter_client/screens/group/group_members/group_members_binding.dart';
import 'package:xzll_im_flutter_client/screens/group/group_members/group_members_view.dart';
import 'package:xzll_im_flutter_client/screens/group/group_list/group_list_binding.dart';
import 'package:xzll_im_flutter_client/screens/group/group_list/group_list_view.dart';
import 'package:xzll_im_flutter_client/screens/group/group_notice/group_notice_binding.dart';
import 'package:xzll_im_flutter_client/screens/group/group_notice/group_notice_view.dart';
import 'package:xzll_im_flutter_client/screens/friend/my_qrcode/my_qrcode_view.dart';
import 'package:xzll_im_flutter_client/screens/friend/scan/scan_view.dart';
import 'package:xzll_im_flutter_client/screens/mine/me_info/me_info_view.dart';
import 'package:xzll_im_flutter_client/screens/mine/devices/devices_controller.dart';
import 'package:xzll_im_flutter_client/screens/mine/devices/devices_view.dart';
import 'package:xzll_im_flutter_client/screens/mine/stickers/stickers_view.dart';

sealed class RouterPages {
  static List<GetPage> pages = [
    GetPage(name: RouterName.splash, page: () => const SplashPage(), binding: SplashBinding()),
    GetPage(name: RouterName.login, page: () => const LoginView(), binding: LoginBinding()),
    GetPage(
      name: RouterName.register,
      page: () => const RegisterView(),
      binding: RegisterBinding(),
    ),
    GetPage(name: RouterName.home, page: () => HomePage(), binding: HomeBinding()),
    GetPage(name: RouterName.chat, page: () => ChatView(), binding: ChatBinding()),
    GetPage(
      name: RouterName.assistantPanel,
      page: () => const AssistantPanelView(),
      binding: AssistantPanelBinding(),
    ),
    GetPage(
      name: RouterName.assistantTodoList,
      page: () => const AssistantTodoPage(),
    ),
    // M3 通用智能助手入口：跨会话聚合提问 + 全局待办
    GetPage(
      name: RouterName.assistantHome,
      page: () => const AssistantUniversalPage(),
    ),
    GetPage(name: RouterName.userSearch, page: () => const UserSearchScreen()),
    GetPage(name: RouterName.friendRequest, page: () => const FriendRequestScreen()),
    GetPage(name: RouterName.contacts, page: () => const ContactsView(), binding: ContactsBinding()),
    GetPage(
      name: RouterName.profile,
      page: () => const MeInfoView(),
      binding: BindingsBuilder(() {
        Get.lazyPut(() => ProfileController());
      }),
    ),
    GetPage(
      name: RouterName.meInfo,
      page: () => const MeInfoView(),
      binding: BindingsBuilder(() {
        Get.lazyPut(() => ProfileController());
      }),
    ),
    GetPage(
      name: RouterName.devices,
      page: () => const DevicesView(),
      binding: BindingsBuilder(() {
        Get.lazyPut(() => DevicesController());
      }),
    ),
    GetPage(name: RouterName.stickers, page: () => const StickersView()),
    GetPage(
      name: RouterName.settings,
      page: () => SettingsPage(),
    ),
    GetPage(
      name: RouterName.notificationSettings,
      page: () => NotificationSettingsPage(),
    ),
    GetPage(
      name: RouterName.friendProfile,
      page: () => const FriendProfilePage(),
    ),
    // ==================== 社交页面 ====================
    GetPage(name: RouterName.circleList, page: () => const CircleListView(), binding: CircleListBinding()),
    GetPage(name: RouterName.circleDetail, page: () => const CircleDetailView(), binding: CircleDetailBinding()),
    GetPage(name: RouterName.circleCreate, page: () => const CircleCreateView(), binding: CircleCreateBinding()),
    GetPage(name: RouterName.postList, page: () => const PostListView(), binding: PostListBinding()),
    GetPage(name: RouterName.postDetail, page: () => const PostDetailView(), binding: PostDetailBinding()),
    GetPage(name: RouterName.postCreate, page: () => const PostCreateView(), binding: PostCreateBinding()),
    GetPage(name: RouterName.nearbyUsers, page: () => const NearbyView(), binding: NearbyBinding()),
    GetPage(name: RouterName.topicList, page: () => const TopicListView(), binding: TopicListBinding()),
    GetPage(name: RouterName.topicDetail, page: () => const TopicDetailView(), binding: TopicDetailBinding()),
    GetPage(name: RouterName.activityList, page: () => const ActivityListView(), binding: ActivityListBinding()),
    GetPage(name: RouterName.activityDetail, page: () => const ActivityDetailView(), binding: ActivityDetailBinding()),
    GetPage(name: RouterName.activityCreate, page: () => const ActivityCreateView(), binding: ActivityCreateBinding()),
    GetPage(name: RouterName.greeting, page: () => const GreetingView(), binding: GreetingBinding()),
    GetPage(name: RouterName.myQrcode, page: () => const MyQrcodeView()),
    GetPage(name: RouterName.scan, page: () => const ScanView()),
    // ==================== 发现页扩展（ch7 D2-D5） ====================
    GetPage(name: RouterName.kankan, page: () => const KankanView(), binding: KankanBinding()),
    GetPage(name: RouterName.checkin, page: () => const CheckinView(), binding: CheckinBinding()),
    GetPage(name: RouterName.plaza, page: () => const PlazaView(), binding: PlazaBinding()),
    GetPage(name: RouterName.deco, page: () => const DecoView()),
    // ==================== 群聊 ====================
    GetPage(
      name: RouterName.groupChat,
      page: () => const ChatView(),
      binding: ChatBinding(),
    ),
    GetPage(
      name: RouterName.groupCreate,
      page: () => const GroupCreateView(),
      binding: GroupCreateBinding(),
    ),
    GetPage(
      name: RouterName.groupInfo,
      page: () => const GroupInfoView(),
      binding: GroupInfoBinding(),
    ),
    GetPage(
      name: RouterName.groupJoinRequests,
      page: () => const GroupJoinRequestsView(),
      binding: GroupJoinRequestsBinding(),
    ),
    GetPage(
      name: RouterName.groupMembers,
      page: () => const GroupMembersView(),
      binding: GroupMembersBinding(),
    ),
    GetPage(
      name: RouterName.groupList,
      page: () => const GroupListView(),
      binding: GroupListBinding(),
    ),
    GetPage(
      name: RouterName.groupNotice,
      page: () => const GroupNoticeView(),
      binding: GroupNoticeBinding(),
    ),
    // ==================== 消息搜索 ====================
    GetPage(name: RouterName.messageSearch, page: () => const GlobalSearchView(), binding: GlobalSearchBinding()),
    GetPage(name: RouterName.globalSearch, page: () => const GlobalSearchView(), binding: GlobalSearchBinding()),
    // ==================== 转发消息 ====================
    GetPage(name: RouterName.forwardMessage, page: () => const ForwardMessagePage()),
    // ==================== 收藏列表 ====================
    GetPage(name: RouterName.favoriteList, page: () => const FavoriteListView()),
    // ==================== 账号管理（ch7） ====================
    GetPage(
      name: RouterName.resetPassword,
      page: () => const ResetPasswordView(),
      binding: ResetPasswordBinding(),
    ),
    GetPage(name: RouterName.accountSecurity, page: () => const AccountSecurityPage()),
    GetPage(
      name: RouterName.changePassword,
      page: () => const ChangePasswordView(),
      binding: ChangePasswordBinding(),
    ),
    // ==================== 音视频通话 ====================
    GetPage(name: RouterName.videoCall, page: () => const VideoCallView(), binding: VideoCallBinding()),
    GetPage(name: RouterName.incomingCall, page: () => const IncomingCallView(), binding: IncomingCallBinding()),
    GetPage(name: RouterName.callHistory, page: () => const CallHistoryView(), binding: CallHistoryBinding()),
  ];
}
