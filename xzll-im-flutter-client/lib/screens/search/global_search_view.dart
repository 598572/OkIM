import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/screens/search/global_search_logic.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/theme/app_tokens.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 全局消息搜索页（设计稿 s-messages 无搜索位，属有据偏差——
/// 走查第 7 轮新增入口：会话列表 appBar 放大镜）。
///
/// 照微信消息搜索范式：按会话分组，组标题=会话头像+名称+条数；
/// 消息行=发送者头像+昵称（群聊）+内容（关键词高亮）+时间；
/// 点击消息 → 聊天页定位高亮（jumpToMsgId + jumpToMessageRecord）。
class GlobalSearchView extends GetView<GlobalSearchLogic> {
  const GlobalSearchView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OkColors.bgPage,
      appBar: AppBar(
        title: Text('消息搜索'.tr),
        backgroundColor: OkColors.bgNav,
        foregroundColor: OkColors.textPrimary,
        elevation: 0,
        centerTitle: true,
      ),
      body: Column(
        children: [
          // 搜索框（通讯录同款：48 高胶囊，聚焦主色描边）
          Padding(
            padding: const EdgeInsets.fromLTRB(
                OkSpacing.s16, OkSpacing.s12 - 2, OkSpacing.s16, 6),
            child: SizedBox(
              height: 48,
              child: TextField(
                autofocus: true,
                onChanged: controller.debounceSearch,
                textInputAction: TextInputAction.search,
                onSubmitted: controller.search,
                style: OkTextStyles.secondary.copyWith(
                    color: OkColors.textPrimary, fontSize: 15),
                decoration: InputDecoration(
                  hintText: '搜索聊天记录'.tr,
                  hintStyle: OkTextStyles.secondary.copyWith(
                      fontSize: 15, color: OkColors.textTertiary),
                  prefixIcon: const Icon(Icons.search,
                      size: 20, color: OkColors.textSecondary),
                  prefixIconConstraints:
                      const BoxConstraints(minWidth: 44, minHeight: 20),
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                  filled: true,
                  fillColor: OkColors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(OkRadius.pill),
                    borderSide: const BorderSide(
                        color: OkColors.dividerStrong, width: 1),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(OkRadius.pill),
                    borderSide: const BorderSide(
                        color: OkColors.dividerStrong, width: 1),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(OkRadius.pill),
                    borderSide: const BorderSide(
                        color: OkColors.primary, width: 1.5),
                  ),
                  suffixIcon: Obx(() => controller.keyword.value.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear,
                              size: 20, color: OkColors.textTertiary),
                          onPressed: controller.clearSearch,
                        )
                      : const SizedBox.shrink()),
                ),
              ),
            ),
          ),
          // 搜索结果列表
          Expanded(child: _buildSearchResults()),
        ],
      ),
    );
  }

  /// 搜索结果列表
  Widget _buildSearchResults() {
    return Obx(() {
      // 正在搜索
      if (controller.isSearching.value && controller.searchGroups.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }

      // 无结果
      if (controller.searchGroups.isEmpty) {
        if (controller.keyword.value.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.search, size: 64, color: OkColors.textTertiary),
                SizedBox(height: 16),
                Text('搜索聊天记录'.tr,
                    style: TextStyle(color: OkColors.textTertiary)),
              ],
            ),
          );
        }
        // 走查9轮：网络异常显示失败态，不伪装成「未找到」；
        // NP-01（P1）：补「重试」入口——断网失败后无需清空重输
        if (controller.searchFailed.value) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.wifi_off, size: 64, color: OkColors.textTertiary),
                const SizedBox(height: 16),
                Text('搜索失败'.tr,
                    style: TextStyle(color: OkColors.textTertiary)),
                Text('网络异常，请检查网络后重试'.tr,
                    style: TextStyle(
                        fontSize: 12, color: OkColors.textTertiary)),
                const SizedBox(height: 16),
                TextButton.icon(
                  onPressed: () =>
                      controller.search(controller.keyword.value),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text('重试'.tr),
                ),
              ],
            ),
          );
        }
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.search_off, size: 64, color: OkColors.textTertiary),
              SizedBox(height: 16),
              Text('未找到相关消息'.tr,
                  style: TextStyle(color: OkColors.textTertiary)),
            ],
          ),
        );
      }

      final groups = controller.searchGroups;
      return NotificationListener<ScrollNotification>(
        // 走查9轮：>20 条结果看不到第二页——滚到底自动加载下一页
        onNotification: (notification) {
          if (notification is ScrollEndNotification &&
              notification.metrics.pixels >=
                  notification.metrics.maxScrollExtent - 80) {
            controller.loadMore();
          }
          return false;
        },
        child: ListView.builder(
          // CH7W-021：hasMore 且加载中时，列表底部追加一行小菊花 + 文案
          itemCount:
              groups.length +
              (controller.hasMore.value && controller.isSearching.value ? 1 : 0),
          itemBuilder: (context, groupIndex) {
            if (groupIndex >= groups.length) {
              return const _LoadMoreFooterWidget();
            }
            final group = groups[groupIndex];
            return _buildGroupSection(group, groupIndex);
          },
        ),
      );
    });
  }

  /// 构建分组区域：组标题（会话头像+名称+N条）+ 该会话下的消息行
  Widget _buildGroupSection(SearchGroupByChat group, int groupIndex) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 会话分组标题（照微信：浅灰底 + 头像 + 名称 + 条数）
        Obx(() {
          final name = controller.chatDisplayName(group);
          final avatar = controller.chatAvatars[group.chatId] ?? '';
          return Container(
            color: OkColors.bgPage,
            padding: const EdgeInsets.fromLTRB(OkSpacing.s16, 10, OkSpacing.s16, 10),
            child: Row(
              children: [
                OkAvatar(
                    name: name,
                    imageUrl: avatar,
                    size: OkAvatarSize.m,
                    square: true),
                const SizedBox(width: OkSpacing.s12),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: OkTextStyles.body.copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: OkColors.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '${group.totalCount}条',
                  style: OkTextStyles.caption
                      .copyWith(color: OkColors.textTertiary),
                ),
              ],
            ),
          );
        }),
        // 该会话下的消息列表
        ...group.messages.map((item) => _buildMessageItem(item, group)),
        const Divider(height: 1, color: OkColors.divider),
      ],
    );
  }

  /// 构建单条消息项（发送者头像 + 昵称 + 高亮内容 + 时间）
  Widget _buildMessageItem(SearchMessageItem item, SearchGroupByChat group) {
    final time = DateTime.fromMillisecondsSinceEpoch(item.timestamp);
    final timeStr = _formatTime(time);
    final keyword = controller.keyword.value;

    return Material(
      color: OkColors.surface,
      child: InkWell(
        onTap: () => controller.goToChat(group, item),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: OkSpacing.s16, vertical: 10),
          decoration: const BoxDecoration(
            border: Border(
                bottom: BorderSide(color: OkColors.divider, width: 0.5)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Obx(() => OkAvatar(
                    name: controller.senderDisplayName(item),
                    imageUrl: controller.senderAvatar(item),
                    size: OkAvatarSize.l,
                  )),
              const SizedBox(width: OkSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          // 发送者名：群聊=发送者昵称，c2c=对端/我；
                          // 行内 Obx 订阅（列表惰性构建，读外层 Obx 会漏）
                          child: Obx(
                            () => Text(
                              controller.sourceLabel(item),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: OkTextStyles.caption.copyWith(
                                fontSize: 12,
                                color: OkColors.textTertiary,
                              ),
                            ),
                          ),
                        ),
                        Text(timeStr,
                            style: OkTextStyles.caption.copyWith(
                                fontSize: 11,
                                color: OkColors.textTertiary)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    // 走查9轮：非文本消息有媒体字段时渲染真实形态——
                    // 图片/视频显示缩略图，语音显示时长，其余用高亮文本
                    if (item.mediaThumbUrl != null &&
                        item.mediaThumbUrl!.isNotEmpty)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.network(
                          ApiConstants.normalizeFileUrl(item.mediaThumbUrl),
                          width: 56,
                          height: 56,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              _buildHighlightedText(item.content, keyword),
                        ),
                      )
                    else if (item.mediaDuration != null &&
                        item.mediaDuration!.isNotEmpty)
                      Text(
                        '${item.mediaDuration}"',
                        style: OkTextStyles.body
                            .copyWith(color: OkColors.textTertiary),
                      )
                    else
                      _buildHighlightedText(item.content, keyword),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建高亮文本（关键词着色 + 浅蓝底）
  Widget _buildHighlightedText(String text, String keyword) {
    if (keyword.isEmpty) {
      return Text(text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: OkTextStyles.body.copyWith(fontSize: 15));
    }

    final lowerText = text.toLowerCase();
    final lowerKeyword = keyword.toLowerCase();
    final index = lowerText.indexOf(lowerKeyword);

    if (index == -1) {
      return Text(text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: OkTextStyles.body.copyWith(fontSize: 15));
    }

    final before = text.substring(0, index);
    final match = text.substring(index, index + keyword.length);
    final after = text.substring(index + keyword.length);

    return RichText(
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: OkTextStyles.body.copyWith(fontSize: 15),
        children: [
          TextSpan(text: before),
          TextSpan(
            text: match,
            style: const TextStyle(
              color: OkColors.blue,
              fontWeight: FontWeight.bold,
              backgroundColor: Color(0x332196F3),
            ),
          ),
          TextSpan(text: after),
        ],
      ),
    );
  }

  /// 时间格式：今天 HH:mm / 昨天 / 周X / M/d
  static String _formatTime(DateTime time) {
    final now = DateTime.now();
    final diff = now.difference(time);
    if (diff.inDays == 0) {
      return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    } else if (diff.inDays == 1) {
      return '昨天';
    } else if (diff.inDays < 7) {
      const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
      return weekdays[time.weekday - 1];
    }
    return '${time.month}/${time.day}';
  }
}

/// 列表底部加载行：小菊花（Ok 主色）+ 「加载中...」
class _LoadMoreFooterWidget extends StatelessWidget {
  const _LoadMoreFooterWidget();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: OkSpacing.s12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: OkColors.primary,
            ),
          ),
          SizedBox(width: OkSpacing.s8),
          Text(
            '加载中...',
            style: TextStyle(fontSize: 13, color: OkColors.textTertiary),
          ),
        ],
      ),
    );
  }
}
