-- MySQL dump 10.13  Distrib 8.4.8, for Linux (x86_64)
--
-- Host: localhost    Database: xzll_im_db_0
-- ------------------------------------------------------
-- Server version	8.4.8

/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!50503 SET NAMES utf8mb4 */;
/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;
/*!40103 SET TIME_ZONE='+00:00' */;
/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;
/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;
/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;
/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;

--
-- Table structure for table `checkin_record`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `checkin_record` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` varchar(64) NOT NULL COMMENT '用户ID',
  `habit_key` varchar(32) NOT NULL COMMENT '习惯标识：sleep-早睡/fitness-健身/reading-阅读',
  `checkin_date` date NOT NULL COMMENT '打卡日期（本地日期）',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_user_habit_date` (`user_id`,`habit_key`,`checkin_date`),
  KEY `idx_habit_date` (`habit_key`,`checkin_date`)
) ENGINE=InnoDB AUTO_INCREMENT=15 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='打卡记录表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `health_medication`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `health_medication` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '用户ID',
  `medicine_name` varchar(128) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '药品名称',
  `dosage` varchar(64) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '剂量',
  `frequency` varchar(32) COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'daily' COMMENT '服药频率：daily/weekly',
  `time_points` varchar(512) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '服药时间点（JSON格式）：["08:00","20:00"]',
  `start_date` date NOT NULL COMMENT '开始日期',
  `end_date` date DEFAULT NULL COMMENT '结束日期',
  `status` int NOT NULL DEFAULT '1' COMMENT '状态：1-使用中，0-已停用',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用药记录表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `health_record`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `health_record` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '用户ID',
  `record_type` varchar(32) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '记录类型：blood_pressure/blood_sugar/heart_rate/weight',
  `value` decimal(10,2) NOT NULL COMMENT '记录值',
  `unit` varchar(32) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '单位',
  `record_time` datetime NOT NULL COMMENT '记录时间',
  `note` varchar(512) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '备注',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_record_type` (`record_type`),
  KEY `idx_record_time` (`record_time`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='健康数据记录表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_admin`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_admin` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `admin_id` varchar(100) NOT NULL COMMENT '管理员ID',
  `username` varchar(50) NOT NULL COMMENT '登录用户名',
  `password` varchar(255) NOT NULL COMMENT '密码（BCrypt加密）',
  `real_name` varchar(50) DEFAULT NULL COMMENT '真实姓名',
  `email` varchar(100) DEFAULT NULL COMMENT '邮箱',
  `phone` varchar(20) DEFAULT NULL COMMENT '手机号',
  `avatar` varchar(255) DEFAULT NULL COMMENT '头像URL',
  `role_id` bigint DEFAULT NULL COMMENT '角色ID',
  `status` tinyint NOT NULL DEFAULT '1' COMMENT '状态：0-禁用，1-启用',
  `last_login_time` datetime DEFAULT NULL COMMENT '最后登录时间',
  `last_login_ip` varchar(50) DEFAULT NULL COMMENT '最后登录IP',
  `create_by` varchar(100) DEFAULT NULL COMMENT '创建人',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_admin_id` (`admin_id`),
  UNIQUE KEY `uk_username` (`username`),
  KEY `idx_status` (`status`),
  KEY `idx_role_id` (`role_id`)
) ENGINE=InnoDB AUTO_INCREMENT=3 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='管理员表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_admin_operation_log`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_admin_operation_log` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `admin_id` varchar(100) NOT NULL COMMENT '管理员ID',
  `admin_name` varchar(100) DEFAULT NULL COMMENT '管理员名称',
  `operation_type` varchar(50) NOT NULL COMMENT '操作类型：USER_DISABLE/USER_ENABLE/USER_KICK/WORD_ADD等',
  `target_type` varchar(50) DEFAULT NULL COMMENT '操作目标类型：USER/MESSAGE/WORD等',
  `target_id` varchar(100) DEFAULT NULL COMMENT '操作目标ID',
  `operation_desc` varchar(500) DEFAULT NULL COMMENT '操作描述',
  `request_ip` varchar(50) DEFAULT NULL COMMENT '请求IP',
  `request_params` text COMMENT '请求参数（JSON）',
  `response_result` varchar(50) DEFAULT NULL COMMENT '响应结果：SUCCESS/FAIL',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_admin_id` (`admin_id`),
  KEY `idx_operation_type` (`operation_type`),
  KEY `idx_create_time` (`create_time`)
) ENGINE=InnoDB AUTO_INCREMENT=28 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='管理员操作日志表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_admin_permission`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_admin_permission` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `permission_id` varchar(100) NOT NULL COMMENT '权限ID',
  `permission_name` varchar(50) NOT NULL COMMENT '权限名称',
  `permission_code` varchar(100) NOT NULL COMMENT '权限编码（如：user:manage）',
  `resource_type` tinyint NOT NULL DEFAULT '1' COMMENT '资源类型：1-菜单，2-按钮，3-接口',
  `parent_id` varchar(100) DEFAULT NULL COMMENT '父权限ID',
  `path` varchar(255) DEFAULT NULL COMMENT '菜单路径',
  `icon` varchar(100) DEFAULT NULL COMMENT '图标',
  `sort_order` int DEFAULT '0' COMMENT '排序',
  `status` tinyint NOT NULL DEFAULT '1' COMMENT '状态：0-禁用，1-启用',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_permission_id` (`permission_id`),
  UNIQUE KEY `uk_permission_code` (`permission_code`),
  KEY `idx_parent_id` (`parent_id`)
) ENGINE=InnoDB AUTO_INCREMENT=47 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='权限表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_admin_role`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_admin_role` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `role_id` varchar(100) NOT NULL COMMENT '角色ID',
  `role_name` varchar(50) NOT NULL COMMENT '角色名称',
  `role_code` varchar(50) NOT NULL COMMENT '角色编码',
  `description` varchar(255) DEFAULT NULL COMMENT '角色描述',
  `status` tinyint NOT NULL DEFAULT '1' COMMENT '状态：0-禁用，1-启用',
  `create_by` varchar(100) DEFAULT NULL COMMENT '创建人',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_role_id` (`role_id`),
  UNIQUE KEY `uk_role_code` (`role_code`)
) ENGINE=InnoDB AUTO_INCREMENT=4 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='角色表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_admin_role_permission`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_admin_role_permission` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `role_id` varchar(100) NOT NULL COMMENT '角色ID',
  `permission_id` varchar(100) NOT NULL COMMENT '权限ID',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_role_permission` (`role_id`,`permission_id`),
  KEY `idx_role_id` (`role_id`),
  KEY `idx_permission_id` (`permission_id`)
) ENGINE=InnoDB AUTO_INCREMENT=132 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='角色权限关联表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_ai_chat`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_ai_chat` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `chat_id` varchar(100) NOT NULL COMMENT '对话ID',
  `user_id` varchar(100) NOT NULL COMMENT '用户ID',
  `session_id` varchar(100) NOT NULL COMMENT '会话ID',
  `message_type` tinyint NOT NULL COMMENT '消息类型：1-用户消息，2-AI回复',
  `content` text NOT NULL COMMENT '消息内容',
  `msg_id` varchar(100) DEFAULT NULL COMMENT '关联的消息ID',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_chat_id` (`chat_id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_session_id` (`session_id`),
  KEY `idx_create_time` (`create_time`)
) ENGINE=InnoDB AUTO_INCREMENT=9 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='AI智能对话记录表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_ai_config`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_ai_config` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `config_key` varchar(100) NOT NULL COMMENT '配置键',
  `config_value` text NOT NULL COMMENT '配置值',
  `config_type` varchar(50) NOT NULL COMMENT '配置类型：MODEL/API/PROMPT等',
  `description` varchar(255) DEFAULT NULL COMMENT '配置描述',
  `status` tinyint NOT NULL DEFAULT '1' COMMENT '状态：0-禁用，1-启用',
  `create_by` varchar(100) DEFAULT NULL COMMENT '创建人',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_config_key` (`config_key`),
  KEY `idx_config_type` (`config_type`)
) ENGINE=InnoDB AUTO_INCREMENT=9 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='AI配置表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_ai_knowledge`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_ai_knowledge` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `knowledge_id` varchar(100) NOT NULL COMMENT '知识ID',
  `category` varchar(50) NOT NULL COMMENT '知识分类',
  `question` text NOT NULL COMMENT '问题',
  `answer` text NOT NULL COMMENT '答案',
  `keywords` varchar(500) DEFAULT NULL COMMENT '关键词（逗号分隔）',
  `priority` int DEFAULT '0' COMMENT '优先级（数值越大优先级越高）',
  `status` tinyint NOT NULL DEFAULT '1' COMMENT '状态：0-禁用，1-启用',
  `create_by` varchar(100) DEFAULT NULL COMMENT '创建人',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_knowledge_id` (`knowledge_id`),
  KEY `idx_category` (`category`),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB AUTO_INCREMENT=7 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='AI知识库表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_0`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_0` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770112875069443 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_1`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_1` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770158534262787 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_2`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_2` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770127685156866 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_3`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_3` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770125567033347 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_4`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_4` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770123444715523 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_5`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_5` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770121305620483 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_6`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_6` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770119242022915 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_7`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_7` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770117052596226 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_8`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_8` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770095942664195 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_c2c_msg_record_9`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_c2c_msg_record_9` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `from_user_id` varchar(100) NOT NULL COMMENT '发送人id',
  `to_user_id` varchar(100) NOT NULL COMMENT '接收人id',
  `create_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `msg_id` varchar(100) NOT NULL COMMENT '消息唯一id',
  `msg_format` tinyint NOT NULL COMMENT '消息格式（1 文本，2 语音 ，3地理位置）',
  `msg_content` varchar(5000) NOT NULL COMMENT '消息内容',
  `msg_create_time` bigint NOT NULL COMMENT '消息发送时间 精确到毫秒的时间戳',
  `retry_count` int NOT NULL DEFAULT '0',
  `msg_status` tinyint NOT NULL COMMENT '消息状态（-1：发送失败，1：到达服务器，2：离线，3：未读，4：已读）',
  `withdraw_flag` tinyint NOT NULL DEFAULT '0' COMMENT '撤回标志： 0 未撤回，1 已撤回',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳）',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_idx_chat_id_msg_id` (`chat_id`,`msg_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1958770114997387266 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='消息记录表分表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_chat`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_chat` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳） ',
  `from_user_id` varchar(100) NOT NULL COMMENT '发起会话方',
  `to_user_id` varchar(100) NOT NULL COMMENT '被发起会话方,群聊的话固定为-1',
  `chat_type` tinyint NOT NULL COMMENT '会话类型，1单聊，2群聊',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `idx_chat_id` (`chat_id`),
  KEY `idx_from_user_id_to_user_id` (`from_user_id`,`to_user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=4304 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='im_单聊会话表（单聊和群聊放一起）';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_chat_user_opt`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_chat_user_opt` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `chat_id` varchar(255) NOT NULL COMMENT '会话id：单聊时：（业务类型-会话类型-更小的userId-更大的userId） 群聊时（业务类型-会话类型-发起群聊的userId-时间戳） ',
  `user_id` varchar(100) NOT NULL COMMENT '操作的用户id',
  `to_top` tinyint NOT NULL DEFAULT '0' COMMENT '0否 （不置顶） ，1是（置顶） ',
  `un_show` tinyint NOT NULL DEFAULT '0' COMMENT '0否（展示） ，1是（不展示） ',
  `un_read_count` int NOT NULL DEFAULT '0' COMMENT '某人某会话的未读总数',
  `del_chat` tinyint NOT NULL DEFAULT '0' COMMENT '0否（不删除） ，1是（删除） ',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `mute` tinyint NOT NULL DEFAULT '0' COMMENT '免打扰 0否1是',
  PRIMARY KEY (`id`),
  KEY `idx_chat_id_user_id` (`chat_id`,`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=9 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='im_某用户对某个会话的个人操作，如（置顶该聊天、不显示该聊天、删除该聊天）';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_friend_relation`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_friend_relation` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` varchar(100) NOT NULL COMMENT '我的用户id',
  `friend_id` varchar(100) NOT NULL COMMENT '好友用户id',
  `remark` varchar(100) DEFAULT NULL COMMENT '好友备注',
  `black_flag` tinyint NOT NULL DEFAULT '0' COMMENT '0否（未拉黑） ，1是（拉黑） ',
  `del_flag` tinyint NOT NULL DEFAULT '0' COMMENT '0否（未删除） ，1是（已删除） ',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  KEY `idx_chat_id_user_id` (`user_id`,`friend_id`)
) ENGINE=InnoDB AUTO_INCREMENT=67 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='好友关系表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_friend_request`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_friend_request` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `request_id` varchar(100) NOT NULL COMMENT '申请ID',
  `from_user_id` varchar(100) NOT NULL COMMENT '申请人用户ID',
  `to_user_id` varchar(100) NOT NULL COMMENT '被申请人用户ID',
  `request_message` varchar(500) DEFAULT '' COMMENT '申请备注消息',
  `STATUS` tinyint NOT NULL DEFAULT '0' COMMENT '申请状态：0-待处理，1-已同意，2-已拒绝，3-已过期',
  `handle_time` datetime DEFAULT NULL COMMENT '处理时间',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_request_id` (`request_id`),
  KEY `idx_from_user_id` (`from_user_id`),
  KEY `idx_to_user_id` (`to_user_id`),
  KEY `idx_status_create_time` (`STATUS`,`create_time`)
) ENGINE=InnoDB AUTO_INCREMENT=66 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='好友申请表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_group`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_group` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `group_id` varchar(100) NOT NULL COMMENT '群组ID（雪花算法）',
  `group_name` varchar(100) NOT NULL COMMENT '群名称',
  `group_avatar` varchar(500) DEFAULT NULL COMMENT '群头像',
  `group_desc` varchar(500) DEFAULT NULL COMMENT '群描述',
  `notice` varchar(1000) DEFAULT NULL COMMENT '群公告',
  `owner_id` varchar(100) NOT NULL COMMENT '群主ID',
  `max_member_count` int DEFAULT '500' COMMENT '最大成员数',
  `current_count` int DEFAULT '1' COMMENT '当前成员数',
  `group_type` tinyint DEFAULT '1' COMMENT '群类型：1-普通群，2-企业群',
  `all_muted` tinyint NOT NULL DEFAULT '0' COMMENT '全员禁言：0-关闭，1-开启',
  `status` tinyint DEFAULT '1' COMMENT '状态：1-正常，2-已解散',
  `create_time` datetime DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_group_id` (`group_id`),
  KEY `idx_owner_id` (`owner_id`),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB AUTO_INCREMENT=52 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='群组信息表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_group_join_request`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_group_join_request` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `request_id` varchar(64) NOT NULL COMMENT '申请ID（UUID）',
  `group_id` varchar(64) NOT NULL COMMENT '目标群ID',
  `user_id` varchar(64) NOT NULL COMMENT '申请人用户ID',
  `message` varchar(255) DEFAULT NULL COMMENT '申请留言（可空）',
  `status` tinyint NOT NULL DEFAULT '0' COMMENT '状态：0-待审核，1-已同意，2-已拒绝',
  `handle_time` datetime DEFAULT NULL COMMENT '处理时间',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_request_id` (`request_id`),
  KEY `idx_group_status` (`group_id`,`status`),
  KEY `idx_user` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=12 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='群广场入群申请表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_group_member`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_group_member` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `group_id` varchar(100) NOT NULL COMMENT '群组ID',
  `user_id` varchar(100) NOT NULL COMMENT '用户ID',
  `member_role` tinyint DEFAULT '3' COMMENT '成员角色：1-群主，2-管理员，3-普通成员',
  `join_time` bigint DEFAULT NULL COMMENT '加入时间（毫秒时间戳）',
  `join_type` tinyint DEFAULT '1' COMMENT '加入方式：1-主动加入，2-邀请加入',
  `inviter_id` varchar(100) DEFAULT NULL COMMENT '邀请人ID',
  `nickname` varchar(100) DEFAULT NULL COMMENT '群昵称',
  `mute_flag` tinyint DEFAULT '0' COMMENT '禁言标识：0-未禁言，1-已禁言',
  `status` tinyint DEFAULT '1' COMMENT '状态：1-正常，2-已退出',
  `create_time` datetime DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_group_user` (`group_id`,`user_id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_status` (`status`),
  KEY `idx_group_id` (`group_id`)
) ENGINE=InnoDB AUTO_INCREMENT=983 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='群成员关系表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_group_msg_read`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_group_msg_read` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `msg_id` varchar(64) NOT NULL COMMENT '消息ID',
  `group_id` varchar(100) NOT NULL COMMENT '群组ID',
  `user_id` varchar(100) NOT NULL COMMENT '已读用户ID',
  `read_time` bigint NOT NULL COMMENT '已读时间（毫秒时间戳）',
  `create_time` datetime DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_msg_user` (`msg_id`,`user_id`),
  KEY `idx_group_id` (`group_id`),
  KEY `idx_read_time` (`read_time`),
  KEY `idx_user_id` (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='群消息已读记录表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_msg_favorite`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_msg_favorite` (
  `id` bigint NOT NULL COMMENT '主键ID（雪花算法）',
  `user_id` varchar(64) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '收藏用户ID',
  `msg_id` varchar(128) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '消息唯一ID',
  `from_user_id` varchar(64) COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '' COMMENT '消息发送者ID',
  `to_user_id` varchar(64) COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '' COMMENT '消息接收者ID/群ID',
  `chat_id` varchar(128) COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '' COMMENT '会话ID',
  `msg_type` int NOT NULL DEFAULT '1' COMMENT '消息类型：1=文本,2=图片,3=语音,4=视频,5=文件,10=系统',
  `msg_content` text COLLATE utf8mb4_unicode_ci COMMENT '消息内容（冗余存储）',
  `group_id` varchar(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '群组ID（群聊消息收藏时填写）',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '收藏时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `del_flag` tinyint NOT NULL DEFAULT '0' COMMENT '删除标记 0=正常 1=已删除',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_user_msg` (`user_id`,`msg_id`),
  KEY `idx_user_create_time` (`user_id`,`create_time` DESC)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='消息收藏表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_report`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_report` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `report_id` varchar(100) NOT NULL COMMENT '举报ID',
  `reporter_id` varchar(100) NOT NULL COMMENT '举报人用户ID',
  `reported_user_id` varchar(100) NOT NULL COMMENT '被举报人用户ID',
  `report_type` tinyint NOT NULL COMMENT '举报类型：1-色情，2-欺诈，3-骚扰，4-广告，5-其他',
  `report_content` text COMMENT '举报内容描述',
  `evidence_msg_ids` text COMMENT '证据消息ID列表（JSON数组）',
  `evidence_images` text COMMENT '证据图片URL列表（JSON数组）',
  `status` tinyint NOT NULL DEFAULT '0' COMMENT '处理状态：0-待处理，1-处理中，2-已处理，3-已驳回',
  `handle_result` varchar(500) DEFAULT NULL COMMENT '处理结果',
  `handle_by` varchar(100) DEFAULT NULL COMMENT '处理人',
  `handle_time` datetime DEFAULT NULL COMMENT '处理时间',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_report_id` (`report_id`),
  KEY `idx_reporter_id` (`reporter_id`),
  KEY `idx_reported_user_id` (`reported_user_id`),
  KEY `idx_status` (`status`),
  KEY `idx_create_time` (`create_time`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='举报记录表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_resource_role`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_resource_role` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键ID',
  `resource_path` varchar(255) COLLATE utf8mb4_general_ci NOT NULL COMMENT '资源路径',
  `resource_name` varchar(100) COLLATE utf8mb4_general_ci DEFAULT NULL COMMENT '资源名称',
  `roles` varchar(500) COLLATE utf8mb4_general_ci NOT NULL COMMENT '允许访问的角色，多个角色用逗号分隔',
  `description` varchar(500) COLLATE utf8mb4_general_ci DEFAULT NULL COMMENT '资源描述',
  `status` tinyint NOT NULL DEFAULT '1' COMMENT '状态：0-禁用，1-启用',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_resource_path` (`resource_path`),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB AUTO_INCREMENT=55 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci COMMENT='资源权限配置表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_sensitive_word`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_sensitive_word` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `word` varchar(100) NOT NULL COMMENT '敏感词',
  `word_type` tinyint NOT NULL DEFAULT '5' COMMENT '敏感词类型：1-政治敏感，2-色情，3-暴力，4-广告，5-其他',
  `replace_word` varchar(100) DEFAULT NULL COMMENT '替换词（可选）',
  `status` tinyint NOT NULL DEFAULT '1' COMMENT '状态：0-禁用，1-启用',
  `remark` varchar(255) DEFAULT NULL COMMENT '备注',
  `create_by` varchar(100) DEFAULT NULL COMMENT '创建人',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_word` (`word`),
  KEY `idx_word_type` (`word_type`),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB AUTO_INCREMENT=5 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='敏感词表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_system_notice`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_system_notice` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `notice_id` varchar(100) NOT NULL COMMENT '公告ID',
  `title` varchar(200) NOT NULL COMMENT '公告标题',
  `content` text NOT NULL COMMENT '公告内容',
  `notice_type` tinyint NOT NULL DEFAULT '1' COMMENT '公告类型：1-系统公告，2-维护通知，3-活动通知',
  `target_users` varchar(50) DEFAULT 'ALL' COMMENT '目标用户：ALL-所有用户，或指定用户ID列表',
  `push_type` tinyint NOT NULL DEFAULT '1' COMMENT '推送方式：1-应用内推送，2-短信，3-邮件',
  `status` tinyint NOT NULL DEFAULT '0' COMMENT '状态：0-草稿，1-已发布，2-已撤回',
  `publish_time` datetime DEFAULT NULL COMMENT '发布时间',
  `expire_time` datetime DEFAULT NULL COMMENT '过期时间',
  `create_by` varchar(100) DEFAULT NULL COMMENT '创建人',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_notice_id` (`notice_id`),
  KEY `idx_status` (`status`),
  KEY `idx_publish_time` (`publish_time`)
) ENGINE=InnoDB AUTO_INCREMENT=2 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='系统公告表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_user`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_user` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` varchar(100) NOT NULL COMMENT '用户id 全局唯一',
  `user_name` varchar(100) NOT NULL COMMENT '用户账号 用于登录',
  `user_full_name` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci DEFAULT NULL COMMENT '用户昵称',
  `password` varchar(100) NOT NULL COMMENT '用户密码',
  `phone` varchar(20) NOT NULL COMMENT '用户手机号',
  `head_image` varchar(500) DEFAULT NULL COMMENT '用户头像',
  `moments_cover_url` varchar(512) DEFAULT NULL COMMENT '朋友圈封面图URL',
  `person_sign` varchar(128) DEFAULT NULL COMMENT '个性签名',
  `user_status` tinyint NOT NULL DEFAULT '0' COMMENT '手动状态 0在线/1忙碌/2睡觉/3追剧中/4学习中/5离线',
  `e_mail` varchar(50) DEFAULT NULL COMMENT '用户邮箱',
  `sex` tinyint NOT NULL DEFAULT '-1' COMMENT '0女 ，1男，-1 未知 ',
  `register_terminal_type` tinyint NOT NULL DEFAULT '-1' COMMENT '注册时的终端类型，1:android, 2:ios，3:小程序，4:web  -1 未知',
  `status` tinyint NOT NULL DEFAULT '0' COMMENT '用户状态：0-正常，1-禁用',
  `last_login_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '最后一次登录时间',
  `register_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '注册时间',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  `email` varchar(100) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `idx_user_id` (`user_id`),
  UNIQUE KEY `uk_user_name` (`user_name`),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB AUTO_INCREMENT=110286 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='im用户表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `im_user_ban`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `im_user_ban` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` varchar(100) NOT NULL COMMENT '被封禁用户ID',
  `ban_type` tinyint NOT NULL DEFAULT '1' COMMENT '封禁类型：1-账号封禁，2-IP封禁，3-设备封禁',
  `ban_value` varchar(255) DEFAULT NULL COMMENT '封禁值（IP地址或设备ID）',
  `ban_reason` varchar(500) DEFAULT NULL COMMENT '封禁原因',
  `ban_start_time` datetime NOT NULL COMMENT '封禁开始时间',
  `ban_end_time` datetime DEFAULT NULL COMMENT '封禁结束时间（NULL表示永久）',
  `ban_by` varchar(100) DEFAULT NULL COMMENT '封禁操作人',
  `status` tinyint NOT NULL DEFAULT '1' COMMENT '状态：0-已解封，1-封禁中',
  `unban_time` datetime DEFAULT NULL COMMENT '解封时间',
  `unban_by` varchar(100) DEFAULT NULL COMMENT '解封操作人',
  `unban_reason` varchar(500) DEFAULT NULL COMMENT '解封原因',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_status` (`status`),
  KEY `idx_ban_end_time` (`ban_end_time`)
) ENGINE=InnoDB AUTO_INCREMENT=3 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='用户封禁记录表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_activity`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_activity` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '发起人用户ID',
  `title` varchar(128) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '活动标题',
  `description` text COLLATE utf8mb4_unicode_ci COMMENT '活动描述',
  `activity_type` varchar(32) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '活动类型: 广场舞/太极/钓鱼/聚餐/旅游',
  `location` varchar(256) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '活动地点',
  `longitude` decimal(10,6) DEFAULT NULL COMMENT '经度',
  `latitude` decimal(10,6) DEFAULT NULL COMMENT '纬度',
  `activity_time` datetime NOT NULL COMMENT '活动时间',
  `max_members` int DEFAULT '0' COMMENT '最大人数(0不限)',
  `joined_count` int DEFAULT '0' COMMENT '已报名人数',
  `status` tinyint DEFAULT '1' COMMENT '状态: 0草稿 1报名中 2已结束 3已取消',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_location` (`longitude`,`latitude`),
  KEY `idx_activity_time` (`activity_time`),
  KEY `idx_type_status` (`activity_type`,`status`)
) ENGINE=InnoDB AUTO_INCREMENT=9 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='社交活动表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_activity_member`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_activity_member` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `activity_id` bigint NOT NULL COMMENT '活动ID',
  `user_id` bigint NOT NULL COMMENT '用户ID',
  `status` tinyint DEFAULT '0' COMMENT '状态: 0已报名 1已签到 2已取消',
  `joined_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '报名时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_activity_user` (`activity_id`,`user_id`),
  KEY `idx_user_id` (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='活动成员表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_circle`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_circle` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `name` varchar(64) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '圈子名称',
  `icon` varchar(512) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '圈子图标URL',
  `description` varchar(256) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '圈子描述',
  `category` varchar(32) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '分类: 兴趣/养生/生活/文艺/情感',
  `owner_id` bigint NOT NULL COMMENT '圈主用户ID',
  `member_count` int DEFAULT '0' COMMENT '成员数',
  `post_count` int DEFAULT '0' COMMENT '帖子数',
  `status` tinyint DEFAULT '1' COMMENT '状态: 0待审核 1正常 2已解散',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_category` (`category`),
  KEY `idx_owner_id` (`owner_id`),
  KEY `idx_member_count` (`member_count` DESC)
) ENGINE=InnoDB AUTO_INCREMENT=4 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='社交圈子表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_circle_member`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_circle_member` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `circle_id` bigint NOT NULL COMMENT '圈子ID',
  `user_id` bigint NOT NULL COMMENT '用户ID',
  `role` tinyint DEFAULT '0' COMMENT '角色: 0成员 1管理员 2圈主',
  `joined_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '加入时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_circle_user` (`circle_id`,`user_id`),
  KEY `idx_user_id` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=4 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='圈子成员表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_comment`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_comment` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `post_id` bigint NOT NULL COMMENT '帖子ID',
  `user_id` bigint NOT NULL COMMENT '评论用户ID',
  `parent_id` bigint DEFAULT NULL COMMENT '回复的评论ID(一级评论为空)',
  `reply_to_user_id` bigint DEFAULT NULL COMMENT '回复的目标用户ID',
  `content` text COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '评论内容',
  `like_count` int DEFAULT '0' COMMENT '点赞数',
  `status` tinyint DEFAULT '1' COMMENT '状态: 0审核中 1正常 2违规 3已删除',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_post_id` (`post_id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_parent_id` (`parent_id`)
) ENGINE=InnoDB AUTO_INCREMENT=26 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='帖子评论表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_greeting`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_greeting` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `from_user_id` bigint NOT NULL COMMENT '发起人用户ID',
  `to_user_id` bigint NOT NULL COMMENT '接收人用户ID',
  `content` varchar(256) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '打招呼内容',
  `status` tinyint DEFAULT '0' COMMENT '状态: 0待处理 1已接受 2已忽略 3已过期',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_to_user_status` (`to_user_id`,`status`),
  KEY `idx_from_user` (`from_user_id`),
  KEY `idx_created_at` (`created_at`)
) ENGINE=InnoDB AUTO_INCREMENT=26 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='打招呼表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_like`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_like` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '点赞用户ID',
  `target_id` bigint NOT NULL COMMENT '目标ID(帖子/评论)',
  `target_type` tinyint NOT NULL COMMENT '目标类型: 1帖子 2评论',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_user_target` (`user_id`,`target_id`,`target_type`),
  KEY `idx_target` (`target_id`,`target_type`)
) ENGINE=InnoDB AUTO_INCREMENT=15 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='点赞表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_post`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_post` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '发帖用户ID',
  `circle_id` bigint DEFAULT NULL COMMENT '所属圈子ID',
  `content` text COLLATE utf8mb4_unicode_ci COMMENT '文字内容',
  `media_urls` json DEFAULT NULL COMMENT '图片/视频URL列表',
  `voice_url` varchar(512) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '语音URL',
  `voice_duration` int DEFAULT '0' COMMENT '语音时长(秒)',
  `post_type` tinyint DEFAULT '1' COMMENT '帖子类型: 1图文 2视频 3语音',
  `visibility` tinyint NOT NULL DEFAULT '0' COMMENT '可见性: 0仅好友可见(默认) 1公开',
  `like_count` int DEFAULT '0' COMMENT '点赞数',
  `comment_count` int DEFAULT '0' COMMENT '评论数',
  `share_count` int DEFAULT '0' COMMENT '分享数',
  `status` tinyint DEFAULT '1' COMMENT '状态: 0审核中 1正常 2违规 3已删除',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_circle_id` (`circle_id`),
  KEY `idx_created_at` (`created_at`),
  KEY `idx_status_created` (`status`,`created_at`)
) ENGINE=InnoDB AUTO_INCREMENT=25 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='社交帖子表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `social_topic`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `social_topic` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `title` varchar(128) COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '话题标题',
  `description` varchar(512) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '话题描述',
  `cover_url` varchar(512) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '封面图URL',
  `post_count` int DEFAULT '0' COMMENT '参与帖子数',
  `status` tinyint DEFAULT '1' COMMENT '状态: 0禁用 1正常',
  `start_date` datetime DEFAULT NULL COMMENT '话题开始日期',
  `end_date` datetime DEFAULT NULL COMMENT '话题结束日期',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_post_count` (`post_count` DESC),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB AUTO_INCREMENT=6 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='话题表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `sos_record`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `sos_record` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键',
  `user_id` bigint NOT NULL COMMENT '用户ID',
  `latitude` decimal(10,7) DEFAULT NULL COMMENT '纬度',
  `longitude` decimal(10,7) DEFAULT NULL COMMENT '经度',
  `contact_user_id` bigint DEFAULT NULL COMMENT '紧急联系人用户ID',
  `status` varchar(32) COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'calling' COMMENT '状态：calling/answered/cancelled/false_alarm',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  KEY `idx_user_id` (`user_id`),
  KEY `idx_status` (`status`),
  KEY `idx_created_at` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='SOS紧急呼叫记录表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `tmp_rehash`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `tmp_rehash` (
  `user_name` varchar(100) NOT NULL,
  `password` varchar(100) DEFAULT NULL,
  PRIMARY KEY (`user_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `user_profile_ext`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `user_profile_ext` (
  `user_id` bigint NOT NULL COMMENT '用户ID(关联im_user)',
  `interests` json DEFAULT NULL COMMENT '兴趣标签列表',
  `self_introduction` varchar(256) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '自我介绍',
  `city` varchar(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '城市',
  `district` varchar(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL COMMENT '区县',
  `longitude` decimal(10,6) DEFAULT NULL COMMENT '经度',
  `latitude` decimal(10,6) DEFAULT NULL COMMENT '纬度',
  `font_size` tinyint DEFAULT '1' COMMENT '字体大小: 0普通 1大 2超大',
  `voice_auto_play` tinyint DEFAULT '1' COMMENT '语音消息自动播放: 0否 1是',
  `child_user_id` bigint DEFAULT NULL COMMENT '绑定子女用户ID',
  `last_active_at` datetime DEFAULT NULL COMMENT '最后活跃时间',
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`user_id`),
  KEY `idx_location` (`longitude`,`latitude`),
  KEY `idx_city` (`city`),
  KEY `idx_last_active` (`last_active_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用户扩展信息表(老年社交特有)';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `video_call_member`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `video_call_member` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键 ID',
  `call_id` varchar(64) NOT NULL COMMENT '通话ID',
  `user_id` varchar(32) NOT NULL COMMENT '用户 ID',
  `role` tinyint NOT NULL COMMENT '角色：1-呼叫人，2-被呼叫人',
  `status` tinyint NOT NULL DEFAULT '0' COMMENT '状态：0-待接听，1-已接听(在线)，2-已拒绝，3-已离开',
  `reason` tinyint DEFAULT NULL COMMENT '个人拒绝原因：1-手动拒接，2-忙线（与 session 级\n  reason 区分）',
  `join_time` datetime DEFAULT NULL COMMENT '加入时间',
  `leave_time` datetime DEFAULT NULL COMMENT '离开时间',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_call_user` (`call_id`,`user_id`),
  KEY `idx_call_id` (`call_id`),
  KEY `idx_user_id` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=466 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='音视频通话成员表';
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Table structure for table `video_call_session`
--

/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `video_call_session` (
  `id` bigint NOT NULL AUTO_INCREMENT COMMENT '主键 ID',
  `call_id` varchar(64) NOT NULL COMMENT '通话ID（唯一标识）',
  `caller_id` varchar(32) NOT NULL COMMENT '呼叫人 ID',
  `callee_id` varchar(32) DEFAULT NULL COMMENT '被呼叫人 ID（群通话无单一被叫，可为空）',
  `group_id` varchar(64) DEFAULT NULL COMMENT '群组 ID（群通话时填，c2c 时为空）',
  `room_name` varchar(128) DEFAULT NULL COMMENT 'LiveKit房间名',
  `media_type` tinyint NOT NULL DEFAULT '1' COMMENT '媒体类型：1-视频，2-语音',
  `scene` tinyint NOT NULL DEFAULT '1' COMMENT '通话场景：1-c2c 单聊，2-group 群聊',
  `status` tinyint NOT NULL DEFAULT '0' COMMENT '状态：0-呼叫中，1-通话中，2-已结束，3-无人接听，4-已拒绝',
  `start_time` datetime DEFAULT NULL COMMENT '开始时间',
  `end_time` datetime DEFAULT NULL COMMENT '结束时间',
  `duration` int DEFAULT NULL COMMENT '通话时长（秒）',
  `create_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `update_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_call_id` (`call_id`),
  KEY `idx_caller_id` (`caller_id`),
  KEY `idx_callee_id` (`callee_id`),
  KEY `idx_status` (`status`),
  KEY `idx_create_time` (`create_time`),
  KEY `idx_group_id` (`group_id`)
) ENGINE=InnoDB AUTO_INCREMENT=201 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='音视频通话会话表';
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

-- Dump completed on 2026-09-17 11:07:28
