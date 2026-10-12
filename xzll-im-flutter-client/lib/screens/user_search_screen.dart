import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/models/domain/user_search_result.dart';
import 'package:xzll_im_flutter_client/models/request/friend_request_send_request.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/friend_service.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_page_states.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_sheet.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

import '../models/domain/conversation.dart';

/// 搜索结果的三种去向（PP-034）。
enum SearchOutcome { results, notFound, failed }

/// 把「搜索响应」分类为「有结果 / 真的没找到 / 失败」（纯函数便于钉测）。
///
/// **契约**：`success == false` 一律是**失败**，不是「未找到」——
/// 服务层 `friend_service.quickSearchUsers` 把网络异常 catch 成
/// `ApiResponse.error` 返回（不抛出），所以调用方的 catch 收不到；
/// 若按「响应非成功 → 未找到」处理，断网就会被伪装成「未找到该用户」。
/// 真正的空结果走 `success == true && resultCount == 0`。
SearchOutcome classifySearchResponse({
  required bool success,
  required int resultCount,
}) {
  if (!success) return SearchOutcome.failed;
  return resultCount == 0 ? SearchOutcome.notFound : SearchOutcome.results;
}

/// 添加好友页（照稿 s-addfriend：白卡搜索框 + 提示语 + 快捷 chips +
/// 搜索结果卡（添加 → 已发送 disabled）+ 搜索空态）。
class UserSearchScreen extends StatefulWidget {
  const UserSearchScreen({super.key});

  @override
  State<UserSearchScreen> createState() => _UserSearchScreenState();
}

class _UserSearchScreenState extends State<UserSearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FriendService _friendService = FriendService();
  final AppData _authService = Get.find();

  List<UserSearchResult> _searchResults = [];
  bool _isLoading = false;
  bool _hasSearched = false;
  bool _searchError = false; // 走查9轮：网络异常 ≠ 无结果
  /// 已发送申请的 userId（按钮转「已发送」disabled，照稿 afAdd.disabled）
  final Set<String> _sentUserIds = {};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// 执行搜索
  Future<void> _performSearch() async {
    final keyword = _searchController.text.trim();
    if (keyword.isEmpty) {
      OkToast.showToast('先输入点什么吧'.tr, showIcon: false);
      return;
    }

    if (keyword.length < 2) {
      OkToast.showToast('搜索关键词至少需要2个字符'.tr, showIcon: false);
      return;
    }

    setState(() {
      _isLoading = true;
      _hasSearched = true;
      _searchError = false;
    });

    try {
      final currentUser = _authService.user.value;

      final response = await _friendService.quickSearchUsers(
        keyword,
        currentUser.id,
      );

      setState(() {
        _isLoading = false;
        // PP-034：用纯函数分类，不再依赖「catch 能否触发」——
        // 服务层把异常 catch 成 ApiResponse.error 返回、**不抛出**，
        // 原先那条 catch 分支永远不可达，断网会被渲染成「未找到该用户」。
        switch (classifySearchResponse(
          success: response.success,
          resultCount: response.data?.length ?? 0,
        )) {
          case SearchOutcome.results:
            _searchResults = response.data ?? [];
            _searchError = false;
          case SearchOutcome.notFound:
            _searchResults = [];
            _searchError = false;
          case SearchOutcome.failed:
            _searchResults = [];
            _searchError = true;
        }
      });
    } catch (e) {
      setState(() {
        _isLoading = false;
        _searchResults = [];
        // 走查9轮：网络异常 ≠ 未找到——区分空态，避免误导
        _searchError = true;
      });
    }
  }

  /// 发送好友申请（照稿：成功后按钮「已发送」disabled + toast）
  Future<void> _sendFriendRequest(UserSearchResult user) async {
    final currentUser = _authService.user.value;

    final requestMessage = await _showRequestMessageSheet();
    if (requestMessage == null) return; // 用户取消了

    try {
      final request = FriendRequestSendRequest(
        fromUserId: currentUser.id,
        toUserId: user.userId,
        requestMessage: requestMessage,
      );

      final response = await _friendService.sendFriendRequest(request);

      if (response.success) {
        setState(() => _sentUserIds.add(user.userId));
        OkToast.showToast('好友申请已发送，等待对方验证'.tr);
      } else {
        OkToast.showToast(
          '发送失败: @message'.trParams({'message': response.message ?? ''}),
          err: true,
        );
      }
    } catch (e) {
      OkToast.showToast('发送出错'.tr, err: true);
    }
  }

  /// 申请消息输入（照稿 showInputSheet 语义：40px 输入 + 取消/确定）
  Future<String?> _showRequestMessageSheet() {
    return OkSheet.showInput(
      context,
      title: '发送好友申请'.tr,
      hint: '输入申请消息…'.tr,
      initialValue: '你好，我想添加你为好友'.tr,
    );
  }

  /// 开始聊天
  void _startChat(UserSearchResult user) {
    final conversation = Conversation(
      name: user.displayName,
      headImage: user.headImage ?? 'assets/other_headImage.png',
      lastMessage: '',
      timestamp: '',
      userId: _authService.user.value.id,
      unreadCount: 0,
      targetUserId: user.userId,
      targetUserName: user.displayName,
      targetUserAvatar: user.headImage,
      chatId: null, // 由 ChatLogic 生成
    );
    Get.toNamed(RouterName.chat, arguments: conversation);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('添加好友'.tr, style: OkTextStyles.title),
        centerTitle: true,
        backgroundColor: OkColors.bgNav,
      ),
      body: Column(
        children: [
          // 白卡搜索区（照稿 .af-box：搜索框 + 搜索按钮 + 提示语 + 快捷 chips）
          Container(
            color: OkColors.surface,
            padding: const EdgeInsets.all(OkSpacing.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 微信式：搜索框独占一行全宽（48 胶囊，走查 4/5/6 轮持续抱怨
                // 44/16px 太小），回车/失焦触发搜索，聚焦主色描边，不再放右侧按钮
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: TextField(
                    controller: _searchController,
                    onSubmitted: (_) => _performSearch(),
                    textInputAction: TextInputAction.search,
                    style: OkTextStyles.secondary.copyWith(
                      color: OkColors.textPrimary,
                      fontSize: 15,
                    ),
                    decoration: InputDecoration(
                      hintText: '搜索 OkIM 号 / 手机号 / 昵称'.tr,
                      hintStyle: OkTextStyles.secondary.copyWith(
                        color: OkColors.textTertiary,
                        fontSize: 15,
                      ),
                      prefixIcon: const Icon(
                        Icons.search,
                        size: 22,
                        color: OkColors.textSecondary,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 22,
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 13),
                      filled: true,
                      fillColor: OkColors.bgPage,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.pill),
                        borderSide: const BorderSide(
                          color: OkColors.dividerStrong,
                          width: 1,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.pill),
                        borderSide: const BorderSide(
                          color: OkColors.dividerStrong,
                          width: 1,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(OkRadius.pill),
                        borderSide: const BorderSide(
                          color: OkColors.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: OkSpacing.s12 - 2),
                Text(
                  '对方搜索到你时，需要发送验证申请，通过后才能成为好友。'.tr,
                  style: OkTextStyles.caption.copyWith(
                    color: OkColors.textTertiary,
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: OkSpacing.s12 - 2),
                // 快捷 chips（走查 4/5/6 轮：26 高 12px 太小；改为 36 高 14px
                // 带图标、主色浅底胶囊——「扫一扫/我的二维码」是加好友高频入口。
                // 走查 8 轮：s8 间距两 chip 几乎贴住，拉开到 s12）
                Wrap(
                  spacing: OkSpacing.s12,
                  runSpacing: OkSpacing.s8,
                  children: [
                    _QuickChip(
                      icon: Icons.qr_code_scanner_outlined,
                      label: '扫一扫'.tr,
                      onTap: () => Get.toNamed(RouterName.scan),
                    ),
                    _QuickChip(
                      icon: Icons.qr_code_2,
                      label: '我的二维码'.tr,
                      onTap: () => Get.toNamed(RouterName.myQrcode),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(child: _buildSearchResults()),
        ],
      ),
    );
  }

  Widget _buildSearchResults() {
    if (!_hasSearched || _isLoading) {
      return OkPageStates(
        state: _isLoading ? OkPageState.loading : OkPageState.normal,
        skeletonRows: 4,
        child: const SizedBox.shrink(),
      );
    }

    if (_searchResults.isEmpty) {
      // 走查9轮：网络异常显示失败态，不伪装成「未找到」
      // PP-034：补「重试」主按钮与 danger 图标（设计系统 §2.11 页面级失败态）
      if (_searchError) {
        return OkStateView(
          icon: Icons.wifi_off,
          iconColor: OkColors.danger,
          title: '搜索失败'.tr,
          subtitle: '网络异常，请检查网络后重试'.tr,
          ctaLabel: '重试'.tr,
          onCta: _performSearch,
        );
      }
      // 搜索空态（照稿 ok-empty search：未找到该用户）
      return OkStateView(
        icon: Icons.search,
        title: '未找到该用户'.tr,
        subtitle: '检查 OkIM 号或换个关键词试试'.tr,
      );
    }

    return ListView.builder(
      itemCount: _searchResults.length,
      itemBuilder: (context, index) => _buildResultCard(_searchResults[index]),
    );
  }

  /// 搜索结果卡（照稿 .af-result：48 方头像 + 名字 + OkIM 号/来源 + 右侧按钮）
  Widget _buildResultCard(UserSearchResult user) {
    final sent = _sentUserIds.contains(user.userId) || user.hasPendingRequest;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: OkSpacing.s16,
        vertical: OkSpacing.s12 + 2,
      ),
      decoration: const BoxDecoration(
        color: OkColors.surface,
        border: Border(top: BorderSide(color: OkColors.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          OkAvatar(
            name: user.displayName,
            imageUrl: user.headImage,
            size: OkAvatarSize.xl,
            square: true,
          ),
          const SizedBox(width: OkSpacing.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OkTextStyles.title,
                ),
                const SizedBox(height: 2),
                Text(
                  'OkIM 号：@id · @source'.trParams({
                    'id': user.userName ?? user.userId,
                    'source': _sourceText(user),
                  }),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OkTextStyles.caption.copyWith(
                    color: OkColors.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          _buildActionButton(user, sent),
        ],
      ),
    );
  }

  String _sourceText(UserSearchResult user) {
    if (user.phoneHidden?.isNotEmpty == true) return '通过手机号搜索'.tr;
    return '通过昵称搜索'.tr;
  }

  Widget _buildActionButton(UserSearchResult user, bool sent) {
    if (sent) {
      // 已发送（照稿 add.disabled=true + '已发送'）
      return Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: OkColors.bgChat,
          borderRadius: BorderRadius.circular(OkRadius.r6),
        ),
        child: Text(
          '已发送'.tr,
          style: OkTextStyles.secondary.copyWith(
            fontSize: 13,
            color: OkColors.textSecondary,
          ),
        ),
      );
    }
    if (user.isFriend) {
      return _AddButton(label: '发消息'.tr, onTap: () => _startChat(user));
    }
    if (user.isBlocked) {
      return Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        child: Text(
          '已拉黑'.tr,
          style: OkTextStyles.secondary.copyWith(
            fontSize: 13,
            color: OkColors.danger,
          ),
        ),
      );
    }
    if (!user.canSendRequest) {
      return Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        child: Text(
          '无法添加'.tr,
          style: OkTextStyles.secondary.copyWith(
            fontSize: 13,
            color: OkColors.textTertiary,
          ),
        ),
      );
    }
    return _AddButton(label: '添加'.tr, onTap: () => _sendFriendRequest(user));
  }
}

/// 快捷 chip（走查 4/5/6 轮：36 高胶囊、带图标、主色浅底主色文字）
class _QuickChip extends StatelessWidget {
  const _QuickChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(OkRadius.pill),
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: OkColors.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(OkRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: OkColors.primaryInk),
            const SizedBox(width: 6),
            Text(
              label,
              style: OkTextStyles.secondary.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: OkColors.primaryInk,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 添加/发消息按钮（照稿 .ok-btn.m.primary）
class _AddButton extends StatelessWidget {
  const _AddButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: OkColors.primary,
      borderRadius: BorderRadius.circular(OkRadius.r8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(OkRadius.r8),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: OkSpacing.s16),
          alignment: Alignment.center,
          child: Text(
            label,
            style: OkTextStyles.secondary.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: OkColors.textInverse,
            ),
          ),
        ),
      ),
    );
  }
}
