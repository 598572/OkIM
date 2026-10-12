-- =============================================
-- 老年社交平台 - 社交模块建表脚本
-- 数据库: xzll_im_db_0
-- =============================================

use xzll_im_db_0;

-- 帖子表
CREATE TABLE IF NOT EXISTS `social_post` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '发帖用户ID',
  `circle_id` bigint DEFAULT NULL COMMENT '所属圈子ID',
  `content` text COMMENT '文字内容',
  `media_urls` json DEFAULT NULL COMMENT '图片/视频URL列表',
  `voice_url` varchar(512) DEFAULT NULL COMMENT '语音URL',
  `voice_duration` int DEFAULT 0 COMMENT '语音时长(秒)',
  `post_type` tinyint DEFAULT 1 COMMENT '帖子类型: 1图文 2视频 3语音',
  `visibility` tinyint NOT NULL DEFAULT 0 COMMENT '可见性: 0仅好友可见(默认) 1公开',
  `like_count` int DEFAULT 0 COMMENT '点赞数',
  `comment_count` int DEFAULT 0 COMMENT '评论数',
  `share_count` int DEFAULT 0 COMMENT '分享数',
  `status` tinyint DEFAULT 1 COMMENT '状态: 0审核中 1正常 2违规 3已删除',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_circle_id` (`circle_id`),
  KEY `idx_created_at` (`created_at`),
  KEY `idx_status_created` (`status`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='社交帖子表';

-- 评论表
CREATE TABLE IF NOT EXISTS `social_comment` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `post_id` bigint NOT NULL COMMENT '帖子ID',
  `user_id` bigint NOT NULL COMMENT '评论用户ID',
  `parent_id` bigint DEFAULT NULL COMMENT '回复的评论ID(一级评论为空)',
  `reply_to_user_id` bigint DEFAULT NULL COMMENT '回复的目标用户ID',
  `content` text NOT NULL COMMENT '评论内容',
  `like_count` int DEFAULT 0 COMMENT '点赞数',
  `status` tinyint DEFAULT 1 COMMENT '状态: 0审核中 1正常 2违规 3已删除',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_post_id` (`post_id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_parent_id` (`parent_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='帖子评论表';

-- 点赞表
CREATE TABLE IF NOT EXISTS `social_like` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '点赞用户ID',
  `target_id` bigint NOT NULL COMMENT '目标ID(帖子/评论)',
  `target_type` tinyint NOT NULL COMMENT '目标类型: 1帖子 2评论',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_user_target` (`user_id`, `target_id`, `target_type`),
  KEY `idx_target` (`target_id`, `target_type`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='点赞表';

-- 圈子表
CREATE TABLE IF NOT EXISTS `social_circle` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `name` varchar(64) NOT NULL COMMENT '圈子名称',
  `icon` varchar(512) DEFAULT NULL COMMENT '圈子图标URL',
  `description` varchar(256) DEFAULT NULL COMMENT '圈子描述',
  `category` varchar(32) NOT NULL COMMENT '分类: 兴趣/养生/生活/文艺/情感',
  `owner_id` bigint NOT NULL COMMENT '圈主用户ID',
  `member_count` int DEFAULT 0 COMMENT '成员数',
  `post_count` int DEFAULT 0 COMMENT '帖子数',
  `status` tinyint DEFAULT 1 COMMENT '状态: 0待审核 1正常 2已解散',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_category` (`category`),
  KEY `idx_owner_id` (`owner_id`),
  KEY `idx_member_count` (`member_count` DESC)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='社交圈子表';

-- 圈子成员表
CREATE TABLE IF NOT EXISTS `social_circle_member` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `circle_id` bigint NOT NULL COMMENT '圈子ID',
  `user_id` bigint NOT NULL COMMENT '用户ID',
  `role` tinyint DEFAULT 0 COMMENT '角色: 0成员 1管理员 2圈主',
  `joined_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '加入时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_circle_user` (`circle_id`, `user_id`),
  KEY `idx_user_id` (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='圈子成员表';

-- 打招呼表
CREATE TABLE IF NOT EXISTS `social_greeting` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `from_user_id` bigint NOT NULL COMMENT '发起人用户ID',
  `to_user_id` bigint NOT NULL COMMENT '接收人用户ID',
  `content` varchar(256) NOT NULL COMMENT '打招呼内容',
  `status` tinyint DEFAULT 0 COMMENT '状态: 0待处理 1已接受 2已忽略 3已过期',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_to_user_status` (`to_user_id`, `status`),
  KEY `idx_from_user` (`from_user_id`),
  KEY `idx_created_at` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='打招呼表';

-- 活动表
CREATE TABLE IF NOT EXISTS `social_activity` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '发起人用户ID',
  `title` varchar(128) NOT NULL COMMENT '活动标题',
  `description` text COMMENT '活动描述',
  `activity_type` varchar(32) DEFAULT NULL COMMENT '活动类型: 广场舞/太极/钓鱼/聚餐/旅游',
  `location` varchar(256) DEFAULT NULL COMMENT '活动地点',
  `longitude` decimal(10,6) DEFAULT NULL COMMENT '经度',
  `latitude` decimal(10,6) DEFAULT NULL COMMENT '纬度',
  `activity_time` datetime NOT NULL COMMENT '活动时间',
  `max_members` int DEFAULT 0 COMMENT '最大人数(0不限)',
  `joined_count` int DEFAULT 0 COMMENT '已报名人数',
  `status` tinyint DEFAULT 1 COMMENT '状态: 0草稿 1报名中 2已结束 3已取消',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_location` (`longitude`, `latitude`),
  KEY `idx_activity_time` (`activity_time`),
  KEY `idx_type_status` (`activity_type`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='社交活动表';

-- 活动成员表
CREATE TABLE IF NOT EXISTS `social_activity_member` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `activity_id` bigint NOT NULL COMMENT '活动ID',
  `user_id` bigint NOT NULL COMMENT '用户ID',
  `status` tinyint DEFAULT 0 COMMENT '状态: 0已报名 1已签到 2已取消',
  `joined_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '报名时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_activity_user` (`activity_id`, `user_id`),
  KEY `idx_user_id` (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='活动成员表';

-- 话题表
CREATE TABLE IF NOT EXISTS `social_topic` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `title` varchar(128) NOT NULL COMMENT '话题标题',
  `description` varchar(512) DEFAULT NULL COMMENT '话题描述',
  `cover_url` varchar(512) DEFAULT NULL COMMENT '封面图URL',
  `post_count` int DEFAULT 0 COMMENT '参与帖子数',
  `status` tinyint DEFAULT 1 COMMENT '状态: 0禁用 1正常',
  `start_date` datetime DEFAULT NULL COMMENT '话题开始日期',
  `end_date` datetime DEFAULT NULL COMMENT '话题结束日期',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_post_count` (`post_count` DESC),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='话题表';

-- 用户扩展信息表(老年特有)
CREATE TABLE IF NOT EXISTS `user_profile_ext` (
  `user_id` bigint NOT NULL COMMENT '用户ID(关联im_user)',
  `interests` json DEFAULT NULL COMMENT '兴趣标签列表',
  `self_introduction` varchar(256) DEFAULT NULL COMMENT '自我介绍',
  `city` varchar(64) DEFAULT NULL COMMENT '城市',
  `district` varchar(64) DEFAULT NULL COMMENT '区县',
  `longitude` decimal(10,6) DEFAULT NULL COMMENT '经度',
  `latitude` decimal(10,6) DEFAULT NULL COMMENT '纬度',
  `font_size` tinyint DEFAULT 1 COMMENT '字体大小: 0普通 1大 2超大',
  `voice_auto_play` tinyint DEFAULT 1 COMMENT '语音消息自动播放: 0否 1是',
  `child_user_id` bigint DEFAULT NULL COMMENT '绑定子女用户ID',
  `last_active_at` datetime DEFAULT NULL COMMENT '最后活跃时间',
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`user_id`),
  KEY `idx_location` (`longitude`, `latitude`),
  KEY `idx_city` (`city`),
  KEY `idx_last_active` (`last_active_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用户扩展信息表(老年社交特有)';
