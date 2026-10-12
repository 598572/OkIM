import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 聊天背景管理服务
/// 使用 SharedPreferences 存储每个会话的自定义背景
class ChatBackgroundService extends GetxService {
  static const String _keyPrefix = 'chat_bg_';
  static const String _keyGlobalBg = 'chat_bg_global';

  /// 当前会话背景
  final Rx<Color> currentBgColor = Colors.white.obs;
  final RxString currentBgImage = ''.obs;

  /// SharedPreferences 实例
  SharedPreferences? _prefs;

  @override
  void onInit() {
    super.onInit();
    _loadGlobalBg();
  }

  /// 加载全局背景设置
  Future<void> _loadGlobalBg() async {
    _prefs ??= await SharedPreferences.getInstance();
    final bgType = _prefs!.getString('$_keyGlobalBg\_type') ?? 'color';
    if (bgType == 'color') {
      final colorValue = _prefs!.getInt('$_keyGlobalBg\_color') ?? Colors.white.value;
      currentBgColor.value = Color(colorValue);
      currentBgImage.value = '';
    } else {
      currentBgImage.value = _prefs!.getString('$_keyGlobalBg\_image') ?? '';
    }
  }

  /// 加载指定会话的背景设置
  Future<void> loadChatBackground(String chatId) async {
    _prefs ??= await SharedPreferences.getInstance();
    final chatBgKey = '$_keyPrefix$chatId';
    
    final hasCustomBg = _prefs!.getBool('$chatBgKey\_custom') ?? false;
    if (!hasCustomBg) {
      // 没有自定义背景，使用全局背景
      await _loadGlobalBg();
      return;
    }

    final bgType = _prefs!.getString('$chatBgKey\_type') ?? 'color';
    if (bgType == 'color') {
      final colorValue = _prefs!.getInt('$chatBgKey\_color') ?? Colors.white.value;
      currentBgColor.value = Color(colorValue);
      currentBgImage.value = '';
    } else {
      currentBgImage.value = _prefs!.getString('$chatBgKey\_image') ?? '';
    }
  }

  /// 设置会话背景颜色
  Future<void> setChatBgColor(String chatId, Color color) async {
    _prefs ??= await SharedPreferences.getInstance();
    final chatBgKey = '$_keyPrefix$chatId';
    
    await _prefs!.setBool('$chatBgKey\_custom', true);
    await _prefs!.setString('$chatBgKey\_type', 'color');
    await _prefs!.setInt('$chatBgKey\_color', color.value);
    
    currentBgColor.value = color;
    currentBgImage.value = '';
  }

  /// 设置会话背景图片路径
  Future<void> setChatBgImage(String chatId, String imagePath) async {
    _prefs ??= await SharedPreferences.getInstance();
    final chatBgKey = '$_keyPrefix$chatId';
    
    await _prefs!.setBool('$chatBgKey\_custom', true);
    await _prefs!.setString('$chatBgKey\_type', 'image');
    await _prefs!.setString('$chatBgKey\_image', imagePath);
    
    currentBgImage.value = imagePath;
  }

  /// 设置全局背景颜色
  Future<void> setGlobalBgColor(Color color) async {
    _prefs ??= await SharedPreferences.getInstance();
    
    await _prefs!.setString('$_keyGlobalBg\_type', 'color');
    await _prefs!.setInt('$_keyGlobalBg\_color', color.value);
    
    currentBgColor.value = color;
    currentBgImage.value = '';
  }

  /// 设置全局背景图片
  Future<void> setGlobalBgImage(String imagePath) async {
    _prefs ??= await SharedPreferences.getInstance();
    
    await _prefs!.setString('$_keyGlobalBg\_type', 'image');
    await _prefs!.setString('$_keyGlobalBg\_image', imagePath);
    
    currentBgImage.value = imagePath;
  }

  /// 重置会话背景为全局背景
  Future<void> resetChatBg(String chatId) async {
    _prefs ??= await SharedPreferences.getInstance();
    final chatBgKey = '$_keyPrefix$chatId';
    
    await _prefs!.remove('$chatBgKey\_custom');
    await _prefs!.remove('$chatBgKey\_type');
    await _prefs!.remove('$chatBgKey\_color');
    await _prefs!.remove('$chatBgKey\_image');
    
    // 重新加载全局背景
    await _loadGlobalBg();
  }

  /// 获取当前背景的 BoxDecoration
  BoxDecoration getBackgroundDecoration() {
    if (currentBgImage.value.isNotEmpty) {
      return BoxDecoration(
        image: DecorationImage(
          image: currentBgImage.value.startsWith('http')
              ? NetworkImage(currentBgImage.value) as ImageProvider
              : AssetImage(currentBgImage.value),
          fit: BoxFit.cover,
        ),
      );
    }
    return BoxDecoration(color: currentBgColor.value);
  }

  /// 预定义背景颜色列表
  static const List<Color> presetColors = [
    Colors.white,
    Color(0xFFF5F5F5),
    Color(0xFFE8F5E9),
    Color(0xFFE3F2FD),
    Color(0xFFFFF3E0),
    Color(0xFFFCE4EC),
    Color(0xFFF3E5F5),
    Color(0xFFE0E0E0),
    Color(0xFFBDBDBD),
    Color(0xFF37474F),
    Color(0xFF263238),
    Colors.black,
  ];
}
