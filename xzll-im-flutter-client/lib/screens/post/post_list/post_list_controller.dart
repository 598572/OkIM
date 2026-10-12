import 'dart:async';

import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/social/post.dart';
import 'package:xzll_im_flutter_client/router/router_name.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';
import 'package:xzll_im_flutter_client/screens/post/widgets/moments_logic.dart';
import 'package:xzll_im_flutter_client/widgets/ok/ok_feedback.dart';

/// 朋友圈列表控制器（片 3 照稿 renderMoments）：
/// - 全量模式（发现页进）/「我的动态」模式（arguments = 'mine'，我的页进，长按可删）
/// - 点赞走已有 likePost 接口；快速发布走已有 publishPost 接口；删除走已有 deletePost 接口
class PostListController extends GetxController {
  PostListController({SocialService? service})
      : _service = service ?? SocialService();

  final SocialService _service;

  final RxList<Post> posts = <Post>[].obs;
  final RxBool isLoading = false.obs;
  final RxInt currentPage = 1.obs;
  final RxBool hasMore = true.obs;
  final Rx<String?> circleId = Rx<String?>(null);
  /// 首屏加载失败（列表为空且请求失败）：驱动失败态+重试（设计系统 §2.11）
  final RxBool loadFailed = false.obs;
  /// 「我的动态」模式（照稿 renderMoments(onlyMine)）
  final RxBool onlyMine = false.obs;

  /// 进行中的删除流程（真撤销：乐观删除 + 失败回滚），null = 无
  PendingDelete? _pendingDelete;
  /// 删除成功后的「再留 2 秒撤销窗口」计时器
  Timer? _deleteGraceTimer;
  /// 最近一次删除是否已完成（grace 到期置 true，供 snackbar 未熄灭期间
  /// 点撤销给出「已删除，无法撤销」反馈，新删除重置）
  bool _deleteCompleted = false;

  /// 加载世代号（CH7W-054）：刷新/切分类时自增，作废在途加载响应——
  /// 否则「第 N 页在途 → 下拉刷新重置页码 → 在途响应按重置后语义落盘」，
  /// 再次触底重复请求同一页 → 动态重复显示
  int _generation = 0;

  AppData? _appData;

  @override
  void onInit() {
    super.onInit();
    final args = Get.arguments;
    if (args == 'mine') onlyMine(true);
    if (args is String && args != 'mine') circleId.value = args;
    _appData = Get.isRegistered<AppData>() ? Get.find<AppData>() : null;
    loadPosts();
  }

  /// 当前用户 id（无登录态时为空 → 不过滤）
  String get currentUserId => _appData?.currentUserId ?? '';

  /// 展示列表：我的动态模式下过滤为当前用户发布（照稿 momData.filter(u==='阿航')）
  List<Post> get displayPosts =>
      onlyMine.value ? filterMine(posts, currentUserId, userIdOf: (p) => p.userId) : posts;

  /// 当前正在跑的请求属于哪一代（-1 = 无；CH7W-054 残余修复）
  int _loadingGeneration = -1;

  Future<void> loadPosts() async {
    final gen = _generation;
    // CH7W-054 残余：只有**同一代次内**的重复触发才拦（触底会重复触发，去重必需）；
    // 刷新开启的新代次必须放行——否则刷新请求被守卫吞掉（一次都不发），
    // 而页码已被重置为 1，下次触底走「第 1 页整表替换」→ 第 2..N 页整段丢失。
    if (isLoading.value && _loadingGeneration == gen) return;
    if (!hasMore.value) return;
    _loadingGeneration = gen;
    isLoading(true);
    loadFailed(false);
    try {
      final result = await _service.getPostList(
        circleId: circleId.value,
        page: currentPage.value,
      );
      if (result.success && result.data != null) {
        // CH7W-054：期间发生过刷新/切分类 → 本响应已过期，丢弃
        if (gen != _generation) return;
        final list = result.data!['records'] as List<dynamic>? ?? [];
        final newPosts = list.map((e) => Post.fromJson(e)).toList();
        // CH7W-058：真机取证日志——下拉重复复现时据此定位 page/条数
        info('📄 朋友圈第 ${currentPage.value} 页返回 ${newPosts.length} 条, '
            '列表当前 ${posts.length} 条');
        if (newPosts.isEmpty) {
          hasMore(false);
        } else if (currentPage.value == 1) {
          // 刷新（第 1 页）：整表替换，避免与旧数据重复/错位
          posts.assignAll(newPosts);
          currentPage(currentPage.value + 1);
        } else {
          // CH7W-058：防御性去重——服务端分页边界/异常返回重复时，
          // 同 id 不再重复追加（真机复验下拉重复仍现，追加安全网）
          final existingIds = posts.map((p) => p.id).toSet();
          final fresh =
              newPosts.where((p) => !existingIds.contains(p.id)).toList();
          if (fresh.isNotEmpty) {
            posts.addAll(fresh);
          }
          currentPage(currentPage.value + 1);
        }
      } else if (posts.isEmpty) {
        loadFailed(true);
      } else {
        // 走查 ch7w-027：非首屏失败不再静默——toast 提示；hasMore 保持 true，
        // 再次滚动可重试（失败分支不动 currentPage/hasMore）
        OkToast.showToast('加载失败，请重试'.tr, err: true);
      }
    } catch (e) {
      if (posts.isEmpty) {
        loadFailed(true);
      } else {
        OkToast.showToast('加载失败，请重试'.tr, err: true);
      }
    } finally {
      // CH7W-054 残余：过期请求不得关掉新一代的 loading
      if (gen == _generation) isLoading(false);
    }
  }

  @override
  Future<void> refresh() async {
    // CH7W-054：作废在途加载响应，防止旧页数据落盘/页码错乱
    _generation++;
    currentPage(1);
    hasMore(true);
    // 走查9轮：不清空列表再加载——下拉刷新保持列表 + 顶部转圈（微信语义），
    // 否则整页闪骨架屏；loadPosts 末尾 assignAll 完成替换
    await loadPosts();
  }

  Future<void> likePost(int index) async {
    final post = posts[index];
    // PP-085：服务端是 toggleLike，同一条动态在途连点会「点赞→取消」抵消；
    // 按 id 挡（挡住的只是同一条，给别的动态点赞照常）。
    if (_likingIds.contains(post.id)) return;
    _likingIds.add(post.id);
    try {
      await _likePostOnce(index);
    } finally {
      _likingIds.remove(post.id);
    }
  }

  final Set<String> _likingIds = <String>{};

  Future<void> _likePostOnce(int index) async {
    final post = posts[index];
    final result = await _service.likePost(post.id);
    if (result.success) {
      // PP-088：await 期间列表可能已被改动——长按删除的乐观 removeAt 会让后续下标
      // 整体前移，下拉刷新的 assignAll 会整表替换（新动态插到最前）。继续按旧下标写
      // 会把赞翻到**另一条动态**头上，列表缩短到不足 index 时还会越界崩溃。
      // 按 id 重新定位；已被移除就丢弃这次回写。
      final idx = posts.indexWhere((e) => e.id == post.id);
      if (idx < 0) return;
      final current = posts[idx];
      posts[idx] = current.copyWith(
        likeCount:
            current.isLiked ? current.likeCount - 1 : current.likeCount + 1,
        isLiked: !current.isLiked,
      );
      posts.refresh();
    } else {
      // 走查 ch7w-026：点赞失败不再静默——toast 提示
      OkToast.showToast('操作失败，请重试'.tr, err: true);
    }
  }

  /// 打开动态详情。CH7W-095：详情页删除成功会 `Get.back(result: true)`，
  /// 这里接收返回值并按 postId 乐观移除，与列表长按删除（deleteAt）口径一致，
  /// 不再残留到下拉刷新。
  /// 注意：不能用 `Get.toNamed<bool>(...)`——本仓库 GetX 版本下泛型 cast 会抛
  /// `GetPageRoute<dynamic> is not a subtype of Route<bool?>`，release 被吞后
  /// 表现为「点卡片零响应」（B-R5-8 真机回归实锤，widget 测试钉住）。
  Future<void> goToDetail(String postId) async {
    final deleted = await Get.toNamed(RouterName.postDetail, arguments: postId);
    if (deleted == true) {
      onDetailDeleted(postId);
    }
  }

  /// CH7W-095：详情页删除成功后的列表同步——按 postId 乐观移除（幂等：
  /// postId 不在列表中时安全 no-op，例如经话题广场进入详情的场景）。
  void onDetailDeleted(String postId) {
    final idx = posts.indexWhere((e) => e.id == postId);
    if (idx < 0) return;
    posts.removeAt(idx);
    posts.refresh();
  }

  /// 长按删除我的动态（ch7w-045 真撤销：乐观删除 + 失败回滚）。
  ///
  /// 流程：确认弹窗后调用（view 层）→ 本地乐观移除 + snackbar「删除中…撤销」
  /// → 请求返回前点撤销：本地恢复 + 忽略请求结果；
  /// 请求失败：自动回滚恢复 + toast 失败；请求成功：再留 2 秒撤销窗口
  /// （窗口内点撤销 → toast「已删除，无法撤销」），窗口结束 toast「已删除」，
  /// 列表不回插。
  Future<bool> deleteAt(int displayIndex) async {
    final list = displayPosts;
    if (displayIndex < 0 || displayIndex >= list.length) return false;
    if (_pendingDelete != null) return false; // 已有进行中删除，防重入
    _deleteCompleted = false; // 新删除重置「最近完成」标记
    final post = list[displayIndex];
    final postsIndex = posts.indexOf(post);
    if (postsIndex < 0) return false;

    final pending = PendingDelete(
      post: post,
      postsIndex: postsIndex,
      nextId: postsIndex + 1 < posts.length ? posts[postsIndex + 1].id : null,
    );
    _pendingDelete = pending;
    posts.removeAt(postsIndex); // 乐观移除（体验好）

    // 请求进行中：snackbar「删除中…撤销」
    OkSnackbar.show('删除中…'.tr, '撤销'.tr, undoDelete);

    ApiResponse<bool> result;
    try {
      result = await _service.deletePost(post.id);
    } catch (_) {
      result = ApiResponse.error('删除失败');
    }

    if (result.success) {
      // 已被撤销（本地已恢复）：忽略请求结果
      if (_pendingDelete != pending) return true;
      pending.requestDone = true;
      // 成功后再留 2 秒撤销窗口：窗口内点撤销 → 「已删除，无法撤销」
      _deleteGraceTimer = Timer(const Duration(seconds: 2), () {
        final p = _pendingDelete;
        if (p == null || p.undone) return;
        // 复核1-P2：grace 到期置完成标记而非静默置 null——snackbar 3.5s
        // 未熄灭期间点撤销给「已删除，无法撤销」反馈（不再静默 no-op）
        _deleteCompleted = true;
        _pendingDelete = null;
        OkToast.showToast('已删除'.tr);
      });
    } else {
      // 失败：自动回滚恢复 + toast
      if (_pendingDelete != pending) return true; // 已撤销，忽略
      _pendingDelete = null;
      _restorePost(pending);
      OkToast.showToast('删除失败，请稍后重试'.tr, err: true);
    }
    return true;
  }

  /// 撤销删除（ch7w-045 真撤销）：
  /// - 请求未返回：本地恢复 + 标记忽略请求结果
  /// - 请求已成功（撤销窗口内）：toast「已删除，无法撤销」
  void undoDelete() {
    final pending = _pendingDelete;
    if (pending == null) {
      // 复核1-P2：grace 到期后、snackbar 熄灭前（约 1.5s 窗口）——按钮还在
      // 树上但请求已完成，给「已删除，无法撤销」反馈而非静默 no-op
      if (_deleteCompleted) OkToast.showToast('已删除，无法撤销'.tr);
      return;
    }
    if (pending.requestDone) {
      _deleteGraceTimer?.cancel();
      _pendingDelete = null;
      OkToast.showToast('已删除，无法撤销'.tr);
      return;
    }
    pending.undone = true;
    _pendingDelete = null;
    _restorePost(pending);
  }

  void _restorePost(PendingDelete pending) {
    // 复核1-P2：在途删除期间用户下拉刷新（assignAll 整表替换）后回滚——
    // 先查重防同一帖子出现两条
    if (posts.any((p) => p.id == pending.post.id)) return;
    // CH7W-054 次生缺陷：列表可能已被刷新整表替换，旧下标已失效，
    // clamp 只防越界、保不住顺序。按删除时记录的「原后继」锚定：
    // 后继还在 → 插到它前面（保序）；后继也没了 → 追加到末尾。
    final anchor = pending.nextId == null
        ? -1
        : posts.indexWhere((p) => p.id == pending.nextId);
    if (anchor >= 0) {
      posts.insert(anchor, pending.post);
    } else {
      posts.add(pending.post);
    }
  }

  @override
  void onClose() {
    _deleteGraceTimer?.cancel();
    super.onClose();
  }
}

/// 进行中的删除流程状态（ch7w-045 真撤销竞态标记）
class PendingDelete {
  PendingDelete({required this.post, required this.postsIndex, this.nextId});

  final Post post;
  final int postsIndex;

  /// 删除位置原本的下一条动态 id（CH7W-054 次生缺陷：回滚按它锚定插入位置，
  /// 旧下标在列表被刷新整表替换后已失效）
  final String? nextId;

  /// 删除请求是否已返回（成功后才置 true，失败直接回滚）
  bool requestDone = false;
  /// 用户是否已撤销（置 true 后忽略请求结果）
  bool undone = false;
}
