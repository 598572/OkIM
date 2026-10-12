import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/constant/custom_log.dart';
import 'package:xzll_im_flutter_client/api/user_api.dart';
import 'package:xzll_im_flutter_client/models/user_info.dart';
import 'package:xzll_im_flutter_client/utils/member_display_name.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';

/// 群@成员选择器
/// 搜索框 + 成员列表，选择后回调 onMemberSelected
class GroupMemberSelector extends StatefulWidget {
  final String groupId;
  final Function(String userId, String nickname) onMemberSelected;

  const GroupMemberSelector({
    super.key,
    required this.groupId,
    required this.onMemberSelected,
  });

  @override
  State<GroupMemberSelector> createState() => _GroupMemberSelectorState();
}

class _GroupMemberSelectorState extends State<GroupMemberSelector> {
  final TextEditingController _searchController = TextEditingController();
  List<UserInfo> _allMembers = [];
  List<UserInfo> _filteredMembers = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadMembers();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadMembers() async {
    try {
      setState(() => _isLoading = true);
      // ✅ 调用真实API加载群成员
      final membersData = await UserApi.getGroupMembers(
        groupId: widget.groupId,
      );

      // 转换为UserInfo列表
      _allMembers = membersData.map((member) {
        final userId = member['userId']?.toString() ?? '';
        final displayName = memberDisplayName(member);
        return UserInfo(
          userId: userId,
          userName: displayName,
          userFullName: displayName,
          headImage: member['headImage']?.toString(),
        );
      }).toList();

      _filteredMembers = List.from(_allMembers);
      debug('✅ 加载群成员成功: ${_allMembers.length}人');
    } catch (e, s) {
      debug('❌ 加载群成员失败: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _onSearchChanged() {
    final keyword = _searchController.text.trim().toLowerCase();
    setState(() {
      if (keyword.isEmpty) {
        _filteredMembers = List.from(_allMembers);
      } else {
        _filteredMembers = _allMembers.where((m) {
          final name = (m.userFullName ?? m.userName).toLowerCase();
          return name.contains(keyword);
        }).toList();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 250),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.1),
            blurRadius: 8,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 搜索框
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: '搜索群成员'.tr,
                prefixIcon: const Icon(Icons.search, size: 20),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                filled: true,
                fillColor: Colors.grey[100],
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                isDense: true,
              ),
            ),
          ),
          const Divider(height: 1),
          // 成员列表
          Flexible(
            child: _isLoading
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : _filteredMembers.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '暂无群成员'.tr,
                      style: const TextStyle(color: Colors.grey, fontSize: 14),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: _filteredMembers.length,
                    itemBuilder: (context, index) {
                      final member = _filteredMembers[index];
                      final displayName =
                          member.userFullName ?? member.userName;
                      return ListTile(
                        dense: true,
                        // CH7W-065：OkAvatar 收编，取色统一 avatarColorFor
                        leading: OkAvatar(
                          name: displayName,
                          imageUrl: member.headImage,
                          size: OkAvatarSize.m,
                        ),
                        title: Text(
                          displayName,
                          style: const TextStyle(fontSize: 14),
                        ),
                        onTap: () {
                          widget.onMemberSelected(member.userId, displayName);
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
