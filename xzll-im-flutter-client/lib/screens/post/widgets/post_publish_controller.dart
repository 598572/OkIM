import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:xzll_im_flutter_client/models/domain/api_response.dart';
import 'package:xzll_im_flutter_client/models/request/social/create_post_request.dart';
import 'package:xzll_im_flutter_client/services/social_service.dart';

/// 上传单张图片的回调（测试注入用；默认走 SocialService.uploadImage）
typedef UploadImageFn = Future<ApiResponse<String>> Function(File file);
/// 发布帖子的回调（测试注入用；默认走 SocialService.publishPost）
typedef PublishPostFn =
    Future<ApiResponse<dynamic>> Function(CreatePostRequest request);

/// 朋友圈发布（微信级 §3.1）：文本 + 图片 ≤9 张，逐张上传 → publish。
///
/// 上传失败中断并提示重试（留在 sheet，已上传成功的 URL 保留）；
/// 全部成功后返回 true（由 UI 关 sheet + 刷新列表 + toast）。
class PostPublishController extends GetxController {
  PostPublishController({
    SocialService? service,
    UploadImageFn? onUpload,
    PublishPostFn? onPublish,
  })  : _service = service ?? SocialService(),
        _onUpload = onUpload,
        _onPublish = onPublish;

  final SocialService _service;
  final UploadImageFn? _onUpload;
  final PublishPostFn? _onPublish;

  static const int maxImages = 9;

  final contentController = TextEditingController();
  /// 本地待上传图片（九宫格缩略预览）
  final RxList<File> images = <File>[].obs;
  /// 上传中（逐张）
  final RxBool uploading = false.obs;
  /// 发布中
  final RxBool publishing = false.obs;
  /// 当前上传第几张（1-based，提示「正在上传 i/9」）
  final RxInt uploadIndex = 0.obs;
  /// 流程错误提示（红字展示 + toast）
  final RxString error = ''.obs;

  /// 可见性：0=仅好友可见(默认)/1=公开/2=仅自己可见
  final RxInt visibility = 0.obs;

  bool get busy => uploading.value || publishing.value;

  /// 相册多选（≤9）或拍照
  Future<void> pickImages({ImageSource source = ImageSource.gallery}) async {
    if (busy) return;
    final remaining = maxImages - images.length;
    if (remaining <= 0) return;
    final picker = ImagePicker();
    try {
      if (source == ImageSource.camera) {
        final picked =
            await picker.pickImage(source: ImageSource.camera, imageQuality: 85);
        if (picked != null) addFiles([File(picked.path)]);
      } else {
        final picked = await picker.pickMultiImage(imageQuality: 85);
        if (picked.isEmpty) return;
        addFiles([for (final p in picked.take(remaining)) File(p.path)]);
      }
    } catch (_) {
      // 相册/相机不可用（无权限等）：静默，用户仍可发纯文本
    }
  }

  /// 追加本地图片（截断到 ≤9）
  void addFiles(List<File> files) {
    final room = maxImages - images.length;
    if (room <= 0) return;
    images.addAll(files.take(room));
    error('');
  }

  void removeImage(int index) {
    if (index < 0 || index >= images.length) return;
    images.removeAt(index);
    error('');
  }

  Future<bool>? _inFlightSubmit;

  /// 正在进行的发布（PP-086）。
  ///
  /// 面板被**拖关/点遮罩**关闭时不会带值 pop，而发布可能仍在途；sheet 关闭后
  /// 要靠这个句柄等出结果，才能决定要不要让调用方刷新列表
  /// （否则用户看到「已发布」toast、列表里却找不到新动态）。
  Future<bool>? get inFlightSubmit => _inFlightSubmit;

  /// 逐张上传全部图片 → publish。成功返回 true；失败中断返回 false。
  Future<bool> submit() {
    final future = _submitOnce();
    _inFlightSubmit = future;
    return future.whenComplete(() {
      if (identical(_inFlightSubmit, future)) _inFlightSubmit = null;
    });
  }

  Future<bool> _submitOnce() async {
    if (busy) return false;
    final content = contentController.text.trim();
    if (content.isEmpty && images.isEmpty) {
      error('请输入内容或添加图片'.tr);
      return false;
    }
    error('');
    final urls = <String>[];
    if (images.isNotEmpty) {
      uploading(true);
      try {
        for (var i = 0; i < images.length; i++) {
          uploadIndex(i + 1);
          final result = await _upload(images[i]);
          if (!result.success || (result.data ?? '').isEmpty) {
            error(result.message ?? '图片上传失败，请重试'.tr);
            return false;
          }
          urls.add(result.data!);
        }
      } finally {
        uploading(false);
        uploadIndex(0);
      }
    }
    publishing(true);
    try {
      final result = await _publish(CreatePostRequest(
        content: content,
        mediaUrls: urls.isEmpty ? null : urls,
        visibility: visibility.value,
      ));
      if (result.success) return true;
      error(result.message ?? '发布失败，请稍后重试'.tr);
      return false;
    } finally {
      publishing(false);
    }
  }

  Future<ApiResponse<String>> _upload(File file) =>
      _onUpload != null ? _onUpload(file) : _service.uploadImage(file);

  Future<ApiResponse<dynamic>> _publish(CreatePostRequest request) =>
      _onPublish != null ? _onPublish(request) : _service.publishPost(request);

  @override
  void onClose() {
    contentController.dispose();
    super.onClose();
  }
}
