import 'package:flutter/painting.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:xzll_im_flutter_client/constant/app_data.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/models/domain/user.dart';
import 'package:xzll_im_flutter_client/network/web_base_response_parser.dart';
import 'package:xzll_im_flutter_client/services/data_base_service.dart';
import '../models/user_info.dart';
import '../services/user_service.dart';
import '../services/user_cache_service.dart';
import '../constants/api_constants.dart';

/// 个人信息控制器
class ProfileController extends GetxController {
  // 响应式用户信息
  var userInfo = Rxn<UserInfo>();

  // 测试用的普通变量
  UserInfo? testUserInfo;

  // 专门用于昵称显示的响应式变量
  var displayUserFullName = Rxn<String>();
  var isLoading = false.obs;

  /// PP-078：资料加载失败标记（原先失败被兜底数据掩盖，视图失败态不可达）
  final RxBool loadFailed = false.obs;
  var isUploading = false.obs;

  final ImagePicker _picker = ImagePicker();
  final DataBaseService _dbService = Get.find<DataBaseService>();

  @override
  void onInit() {
    super.onInit();
    loadUserProfile();

    // ✅ 监听全局用户信息变化
    _setupUserInfoListener();
  }

  /// 设置用户信息监听器
  void _setupUserInfoListener() {
    final AppData appData = Get.find<AppData>();

    // 监听全局用户信息变化 - 暂时禁用以调试
    /*
    ever(appData.user, (User user) {
      info('🔄 检测到全局用户信息变化，同步更新ProfileController');
      info('📋 新用户信息: ${user.userName} (头像: ${user.avatar})');
      
      // 同步更新本地userInfo，但只更新头像和用户名，保持userFullName不变
      final currentUserInfo = userInfo.value;
      if (currentUserInfo != null) {
        final originalUserFullName = currentUserInfo.userFullName;
        info('🔍 调试 - 监听器触发前userFullName: $originalUserFullName');
        
        userInfo.value = currentUserInfo.copyWith(
          headImage: user.avatar,
          userName: user.userName,
          // ✅ 保持原有的userFullName，不要被user.userName覆盖
          // userFullName: user.userName, // 注释掉，避免昵称被用户名覆盖
        );
        info('✅ ProfileController用户信息已同步更新: 头像=${user.avatar}, 用户名=${user.userName}');
        info('🔍 调试 - 监听器执行后userFullName: ${userInfo.value?.userFullName} (原值: $originalUserFullName)');
        
        // ✅ 强制刷新界面
        userInfo.refresh();
        update();
        
        // ✅ 延迟再次刷新确保完全更新
        Future.delayed(Duration(milliseconds: 50), () {
          userInfo.refresh();
          update();
          info('🔄 监听器延迟刷新完成');
        });
        
      } else {
        info('⚠️ 当前userInfo.value为null，无法同步更新');
        
        // 如果当前没有用户信息，创建一个基础的
        userInfo.value = UserInfo(
          userId: user.id,
          userName: user.userName,
          userFullName: null, // 初始为null，等待服务器数据
          phone: user.phone, // ✅ 添加手机号
          headImage: user.avatar,
          sex: user.sex ?? -1,
        );
        info('✅ ProfileController用户信息已同步更新: 头像=${user.avatar}, 用户名=${user.userName}');
        
        // ✅ 强制刷新界面
        userInfo.refresh();
        update();
      }
    });
    */
    info(' 调试 - 监听器已暂时禁用');
  }

  /// 加载用户资料（仅从本地数据库加载，不调用服务器接口）
  Future<void> loadUserProfile() async {
    loadFailed.value = false;
    try {
      isLoading.value = true;

      final AppData appData = Get.find<AppData>();
      final User currentUser = appData.user.value;

      info(' 从本地数据库加载用户资料...');
      info(' 当前用户: ${currentUser.userName} (ID: ${currentUser.id})');

      // 确保数据库已初始化
      await _dbService.initDatabase(userId: currentUser.id);
      info(' 数据库初始化完成');

      // 优先从本地数据库加载用户信息
      UserInfo? localUserInfo = await _dbService.getUserInfo(currentUser.id);
      if (localUserInfo != null) {
        info(' 调试 - loadUserProfile准备赋值本地数据: ${localUserInfo.userFullName}');
        userInfo.value = localUserInfo;
        testUserInfo = localUserInfo;
        displayUserFullName.value = localUserInfo.userFullName; // 初始化昵称显示
        info(
          '✅ 从本地数据库加载用户信息成功: ${localUserInfo.userFullName ?? "未设置"} (${localUserInfo.userName})',
        );

        // ✅ 有本地数据时，也尝试从服务器同步最新信息
        info('🔄 从服务器同步最新用户信息...');
        await syncUserInfoFromServer();
      } else {
        // 如果本地没有，使用基础信息创建
        userInfo.value = UserInfo(
          userId: currentUser.id,
          userName: currentUser.userName,
          userFullName: null, // 昵称为空
          phone: currentUser.phone,
          headImage: currentUser.avatar,
          sex: currentUser.sex ?? -1,
        );
        testUserInfo = userInfo.value;
        displayUserFullName.value = null; // 初始化昵称显示
        info('使用全局用户信息初始化完成');

        // 保存基础信息到本地数据库
        await _dbService.saveUserInfo(userInfo.value!);
        info('基础用户信息已保存到本地数据库');

        // 重新安装后需要从服务器同步完整用户信息
        info('检测到本地无用户信息，开始从服务器同步...');
        await syncUserInfoFromServer();
      }
    } catch (e, stackTrace) {
      error('加载用户资料失败: $e', stackTrace);
      error('堆栈跟踪: $stackTrace');
      // PP-078：标记失败。原先 catch 只弹提示 + 写兜底 UserInfo，
      // 导致 mine_view 里 `userInfo.value == null` 恒假 —— 失败态分支永远不可达。
      loadFailed.value = true;
      Get.snackbar('错误'.tr, '加载用户信息失败: @e'.trParams({'e': e.toString()}));

      // 设置默认用户信息以便界面显示
      final AppData appData = Get.find<AppData>();
      final User currentUser = appData.user.value;

      userInfo.value = UserInfo(
        userId: currentUser.id.isNotEmpty ? currentUser.id : 'unknown',
        userName: currentUser.userName.isNotEmpty
            ? currentUser.userName
            : '未知用户',
        userFullName: null, // 保持为null，让界面显示phone
        phone: currentUser.phone, // ✅ 添加手机号
        headImage: currentUser.avatar,
        sex: -1,
      );
    } finally {
      isLoading.value = false;
      info('📋 用户资料加载完成');
    }
  }

  /// 从服务器同步用户信息（仅在更新操作后调用）
  Future<void> syncUserInfoFromServer() async {
    // 检查控制器是否已销毁
    if (isClosed) return;

    try {
      final AppData appData = Get.find<AppData>();
      final String token = appData.token.value;

      if (token.isEmpty) {
        error('❌ Token为空，无法同步服务器数据');
        return;
      }

      info('📤 从服务器同步用户信息...');
      final response = await http.get(
        Uri.parse(ApiConstants.getUserProfile),
        headers: appData.getAuthHeaders(),
      );

      info('📥 服务器响应状态: ${response.statusCode}');
      info('📥 服务器响应内容: ${logPreview(response.body)}');

      if (response.statusCode == 200) {
        final responseData = json.decode(response.body);

        if (responseData is Map<String, dynamic>) {
          // ✅ 统一的标准API响应格式 {"code": 1, "msg": "响应成功", "data": {...}}
          if (responseData['code'] == 1 && responseData['data'] != null) {
            final Map<String, dynamic> userData =
                responseData['data'] as Map<String, dynamic>;
            info('🔍 调试 - 服务器返回的userData: $userData');
            info(
              '🔍 调试 - userData中的userFullName字段: ${userData['userFullName']}',
            );
            info('🔍 调试 - userData的所有键: ${userData.keys.toList()}');

            final serverUserInfo = UserInfo.fromJson(userData);
            info('✅ 从服务器解析用户信息: ${serverUserInfo.userFullName ?? "未设置"}');

            // 使用普通变量替代响应式变量
            testUserInfo = serverUserInfo;
            // 同时更新昵称显示变量
            displayUserFullName.value = serverUserInfo.userFullName;
            // 暂时不使用响应式变量，直接赋值给普通变量
            // userInfo.value = serverUserInfo;

            info('✅ 用户信息已更新到显示变量');

            // ✅ 保存到本地数据库
            await _dbService.saveUserInfo(serverUserInfo);
            info('💾 同步的用户信息已保存到本地数据库');

            // ✅ 无需调用update()，displayUserFullName会自动更新界面
            info('🔄 昵称显示已自动更新: ${displayUserFullName.value}');
          } else {
            error('❌ 服务器返回错误: ${responseData['msg'] ?? '未知错误'}');
          }
        } else {
          error('❌ 服务器返回数据格式不正确');
        }
      } else {
        error('❌ 服务器请求失败，状态码: ${response.statusCode}');
      }
    } catch (e, stackTrace) {
      error('❌ 同步服务器用户信息失败: $e', stackTrace);
      error('❌ 堆栈跟踪: $stackTrace');
    }
  }

  /// 上传头像（由UI层调用，传入ImageSource）
  Future<void> uploadAvatar(ImageSource source) async {
    try {
      // ✅ 获取当前用户信息
      final AppData appData = Get.find<AppData>();
      final String currentUserId = appData.user.value.id;

      info('📷 开始头像上传流程...');
      info('📋 当前用户ID: $currentUserId');
      info('📋 用户信息状态: ${userInfo.value?.toString() ?? "null"}');

      if (currentUserId.isEmpty) {
        error('❌ 当前用户ID为空，无法上传头像');
        Get.snackbar('错误'.tr, '用户未登录，请重新登录'.tr);
        return;
      }

      // 选择图片
      info('📷 打开图片选择器...');
      final XFile? image = await _picker.pickImage(
        source: source,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 80,
      );

      if (image == null) {
        info('📷 用户取消图片选择');
        return;
      }

      info('📷 图片选择成功: ${image.path}');
      info('📋 图片名称: ${image.name}');

      // 上传头像
      isUploading.value = true;
      info('📤 开始上传头像文件...');

      final String? avatarUrl = await UserService.uploadAvatar(
        File(image.path), // 只传文件，用户ID从Token自动获取
      );

      if (avatarUrl != null && avatarUrl.isNotEmpty) {
        final normalizedAvatarUrl = ApiConstants.normalizeFileUrl(avatarUrl);
        info('头像上传成功，URL: $normalizedAvatarUrl');

        // 第一步：立即更新本地用户信息
        // （CH7W-060：testUserInfo 必须在触发 Rx 前同步，见下方注释）
        applyUploadedAvatar(normalizedAvatarUrl);
        info('本地UserInfo已更新: ${userInfo.value?.headImage}');
        // 走查8轮：ImageCache 按 URL 缓存——头像 URL 未变（或命中旧条目）时
        // 「我的」页仍显示旧头像。上传成功即清图片缓存，强制下次拉新图。
        PaintingBinding.instance.imageCache.clear();

        // 第二步：同步更新全局用户信息
        final currentUser = appData.user.value;
        appData.user.value = User(
          id: currentUser.id,
          userName: currentUser.userName,
          phone: currentUser.phone,
          sex: currentUser.sex,
          avatar: normalizedAvatarUrl, // 更新头像URL
          createTime: currentUser.createTime,
        );
        await appData.saveAuthState();
        info('全局User已更新: ${appData.user.value.avatar}');

        // 第三步：多重刷新确保界面更新
        userInfo.refresh(); // 强制触发Obx更新
        update(); // 强制触发GetBuilder更新

        // ✅ 第四步：保存到本地数据库
        if (userInfo.value != null) {
          await _dbService.saveUserInfo(userInfo.value!);
          info('💾 头像更新已保存到本地数据库');

          // ✅ CH7W-052：同步进 UserCacheService 缓存（内存+DB），
          // 否则会话/聊天等走 batchGetUserInfo 缓存优先的路径继续命中旧头像
          await UserCacheService.instance
              .updateUserInfo(userInfo.value!.userId, userInfo.value!);
          info('✅ 头像已同步到 UserCacheService 缓存');
        }

        // ✅ 第五步：从服务器同步最新用户信息
        await syncUserInfoFromServer();

        Get.snackbar('成功'.tr, '头像上传成功'.tr);
        info('✅ 头像更新流程完成');

        // CH7W-060 第二实例：这里原先有个 Get.back()，注释写「关闭选择
        // 头像界面」，但入口（me_info_view）的选择对话框已在 onTap 里
        // 自关。此刻栈顶是个人信息页本身——这一下把
        // 用户踹回上一页。微信基准是留在本页看头像原地换新，故删去。
      } else {
        error('头像上传返回空URL');
        Get.snackbar('失败'.tr, '头像上传失败，请重试'.tr);
      }
    } catch (e, stackTrace) {
      error('上传头像异常: $e', stackTrace);
      error('堆栈跟踪: $stackTrace');
      error('❌ 堆栈跟踪: $stackTrace');
      Get.snackbar('错误'.tr, '上传头像失败: @e'.trParams({'e': e.toString()}));
    } finally {
      isUploading.value = false;
      info('📤 头像上传流程结束');
    }
  }

  /// 上传头像成功后同步两份用户信息（CH7W-060）。
  ///
  /// 「我」页 me-card（mine_view.dart:82）读的是
  /// `controller.testUserInfo ?? userInfo.value`——testUserInfo 是普通变量
  /// 不参与 Obx 依赖，却排在响应式字段前面。若只更新 Rx、事后才写
  /// testUserInfo：Rx 触发重建时读到的仍是旧 testUserInfo，之后写它又
  /// 不发通知 → 「我」页头像一直挂旧图直到重启。必须先写 testUserInfo，
  /// 再用 _setUserInfo 强制通知，保证监听方收到通知时读到新头像。
  void applyUploadedAvatar(String avatarUrl) {
    final cur = userInfo.value;
    if (cur == null) return;
    final updated = cur.copyWith(headImage: avatarUrl);
    testUserInfo = updated;
    _setUserInfo(updated);
  }

  /// 赋值用户信息并强制 Rx 通知。
  ///
  /// CH7W-049：UserInfo.== 只比较 userId，`cur.copyWith(...)` 产生的新实例
  /// userId 相同 → Rx setter 判定「相等」丢弃新值 → sex/headImage/userFullName
  /// 等业务字段永不更新（UI 靠 setState/testUserInfo 兜底掩盖）。先置 null
  /// 打破相等性，强制通知 Obx 监听方。
  void _setUserInfo(UserInfo? v) {
    userInfo.value = null;
    userInfo.value = v;
  }

  /// 更新用户信息
  /// 更新性别（走查9轮：原 UI 只弹 toast 假成功零持久化）。
  /// 服务端 UpdateUserProfileAO.sex（0女/1男/-1未知），成功更新本地 userInfo + AppData。
  Future<bool> updateSex(int sex) async {
    try {
      final appData = Get.find<AppData>();
      final response = await http.put(
        Uri.parse(ApiConstants.updateUserProfile),
        headers: {
          ...appData.getAuthHeaders(),
          'Content-Type': 'application/json',
        },
        body: json.encode({'sex': sex}),
      );
      if (response.statusCode == 200 &&
          parseWebBaseResponse(json.decode(response.body)).ok) {
        final cur = userInfo.value;
        if (cur != null) {
          _setUserInfo(cur.copyWith(sex: sex));
        }
        testUserInfo = testUserInfo?.copyWith(sex: sex);
        final u = appData.user.value;
        appData.user.value = User(
          id: u.id,
          userName: u.userName,
          phone: u.phone,
          sex: sex,
          avatar: u.avatar,
          createTime: u.createTime,
        );
        await appData.saveAuthState();
        info('✅ 性别已更新: sex=$sex');
        return true;
      }
      error('❌ 更新性别失败: ${response.body}');
      return false;
    } catch (e) {
      error('❌ 更新性别异常: $e');
      return false;
    }
  }

  Future<void> updateUserInfo(String userName, String userFullName) async {
    try {
      isLoading.value = true;

      // ✅ 获取认证信息
      final AppData appData = Get.find<AppData>();
      final String token = appData.token.value;

      if (token.isEmpty) {
        throw Exception('用户未登录，请重新登录');
      }

      // 构建请求数据（不需要userId，服务器从Token获取）
      final updateData = {'userName': userName, 'userFullName': userFullName};

      // 调用更新用户信息API（带Token认证）
      final response = await http.put(
        Uri.parse(ApiConstants.updateUserProfile),
        headers: {
          ...appData.getAuthHeaders(),
          'Content-Type': 'application/json',
        },
        body: json.encode(updateData),
      );

      if (response.statusCode == 200) {
        try {
          final responseText = response.body;

          // ✅ REQ-FIX-006：先解析并判定业务 code，成功才更新 UI
          // （原实现 statusCode==200 后无条件更新 UI，是乐观更新的假成功）
          final parsed = parseWebBaseResponse(json.decode(responseText));
          if (!parsed.ok) {
            error(
              '❌ 更新用户信息失败: ${parsed.msg}, 响应内容: ${logPreview(responseText)}',
            );
            Get.snackbar('失败'.tr, parsed.msg ?? '更新失败'.tr);
            return;
          }
          info('✅ 更新用户信息成功，响应内容: $responseText');

          // ✅ 第一步：更新昵称显示（服务端已确认成功）
          displayUserFullName.value = userFullName;
          info('✅ 昵称显示已更新: ${displayUserFullName.value}');

          // 同时更新testUserInfo作为备份
          final currentUserInfo = testUserInfo ?? userInfo.value;
          if (currentUserInfo != null) {
            testUserInfo = currentUserInfo.copyWith(
              userName: userName,
              userFullName: userFullName,
            );
          }

          // ✅ 第二步：检查服务器是否返回了完整的用户数据
          try {
            final updatedUserData = parsed.data;
            info('✅ 解析后的JSON数据: $updatedUserData');

            // ✅ 统一的标准API响应格式 {"code": 1, "msg": "响应成功", "data": {...}}
            if (updatedUserData is Map<String, dynamic> &&
                updatedUserData.containsKey('userFullName')) {
              // 只有当服务器返回了完整用户信息时才使用服务器数据
              _setUserInfo(UserInfo.fromJson(updatedUserData));
              info('✅ 使用服务器返回的完整用户信息: ${userInfo.value?.userFullName}');
            } else {
              info('⚠️ 服务器未返回完整用户数据，保持本地更新的数据');
            }
          } catch (e, s) {
            info('⚠️ 服务器响应解析失败，使用本地更新: $e');
          }

          // ✅ 第三步：同步更新全局用户信息
          final currentUser = appData.user.value;
          appData.user.value = User(
            id: currentUser.id,
            userName: userName, // 更新用户名
            phone: currentUser.phone,
            sex: currentUser.sex,
            avatar: currentUser.avatar,
            createTime: currentUser.createTime,
          );
          await appData.saveAuthState();
          info('✅ 全局User已更新: ${appData.user.value.userName}');

          // ✅ 第四步：保存到本地数据库
          if (testUserInfo != null) {
            await _dbService.saveUserInfo(testUserInfo!);
            info('💾 昵称更新已保存到本地数据库');
          }

          // ✅ 第五步：后台同步服务器信息（不影响界面）
          // 延迟执行，避免影响用户体验
          Future.delayed(Duration(milliseconds: 100), () async {
            // 检查控制器是否已销毁
            if (!isClosed) {
              await syncUserInfoFromServer();
            }
          });

          // 移除成功提示，避免界面变化
          info('✅ 昵称更新流程完成');
        } catch (e, stackTrace) {
          error('❌ 处理更新响应时出错: $e', stackTrace);
          error('❌ 堆栈跟踪: $stackTrace');
          Get.snackbar('错误'.tr, '处理响应数据失败: @e'.trParams({'e': e.toString()}));
        }
      } else {
        error('❌ 更新用户信息失败，状态码: ${response.statusCode}');
        error('❌ 响应内容: ${logPreview(response.body)}');
        throw Exception('更新失败: ${response.statusCode}');
      }
    } catch (e, s) {
      Get.snackbar('错误'.tr, '更新失败: @e'.trParams({'e': e.toString()}));
    } finally {
      isLoading.value = false;
    }
  }
}
