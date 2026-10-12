import 'package:flutter/material.dart';
import 'package:xzll_im_flutter_client/constants/api_constants.dart';
import 'package:xzll_im_flutter_client/models/social/comment.dart';
import 'package:xzll_im_flutter_client/widgets/ok_avatar.dart';
import 'package:get/get.dart';

class CommentItem extends StatelessWidget {
  final Comment comment;
  final VoidCallback? onReply;

  const CommentItem({super.key, required this.comment, this.onReply});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OkAvatar(
            name: comment.nickname,
            imageUrl: (comment.avatar ?? '').isNotEmpty
                ? ApiConstants.getFullAvatarUrl(comment.avatar)
                : null,
            size: OkAvatarSize.s,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(comment.nickname, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.grey[700])),
                const SizedBox(height: 2),
                Text(comment.content, style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(comment.createdAt, style: TextStyle(fontSize: 11, color: Colors.grey[400])),
                    const SizedBox(width: 12),
                    GestureDetector(
                      onTap: onReply,
                      child: Text('回复'.tr, style: TextStyle(fontSize: 12, color: Colors.grey[500])),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
