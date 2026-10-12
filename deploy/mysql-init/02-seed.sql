-- 第9章实验环境字典表种子数据
--
-- 来源：从共享环境 192.168.1.130 的 xzll_im_db_0 **只读**导出（mysqldump --no-create-info）。
-- 只包含两类非用户数据：
--   im_resource_role   —— 接口路径 → 角色 的权限字典（31 行）
--   im_sensitive_word  —— 敏感词字典（4 行，内容为测试词与通用词）
--
-- 刻意**未**导出任何真实用户/消息数据；也刻意跳过了 im_ai_config（可能含第三方密钥）。
-- 与 01-schema.sql 一样，用于让实验环境具备可运行的最小字典，而不是复制生产数据。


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

/*!40000 ALTER TABLE `im_resource_role` DISABLE KEYS */;
INSERT INTO `im_resource_role` VALUES (1,'/xzll/im/login','用户登录','ADMIN','IM系统登录接口',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(2,'/im-business/api/chat/lastChatList','最近会话列表','ADMIN','获取用户最近会话列表',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(3,'/im-auth/oauth/logout','用户登出','ADMIN','OAuth登出接口',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(4,'/im-business/api/user/search','用户搜索','ADMIN','搜索用户功能',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(5,'/im-business/api/friend/request/send','发送好友申请','ADMIN','发送好友申请接口',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(6,'/im-business/api/friend/request/handle','处理好友申请','ADMIN','处理好友申请接口',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(7,'/im-business/api/friend/request/list','好友申请列表','ADMIN','获取好友申请列表',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(8,'/im-business/api/friend/list','好友列表','ADMIN','获取好友列表',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(9,'/im-business/api/friend/delete','删除好友','ADMIN','删除好友关系',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(10,'/im-business/api/friend/block','拉黑好友','ADMIN','拉黑好友功能',1,'2025-09-25 15:07:42','2025-09-25 15:07:42'),(11,'/im-business/api/chat/c2c/history','查询某会话聊天记录','ADMIN','查询C2C聊天历史记录',1,'2025-10-31 10:23:09','2026-02-06 10:52:45'),(12,'/im-business/api/user/batchInfo','批量查询用户信息','ADMIN','批量获取多个用户的信息',1,'2025-11-20 12:43:31','2026-02-06 10:52:45'),(13,'/im-business/api/file/uploadAvatar','上传头像','ADMIN','上传用户头像接口',1,'2025-11-20 17:34:40','2026-02-06 10:52:45'),(14,'/im-business/api/user/profile/me','查询个人信息','ADMIN','获取当前登录用户的个人信息',1,'2025-11-21 14:24:18','2026-02-06 10:52:45'),(15,'/im-business/api/user/profile/update','更新个人信息','ADMIN','更新用户个人信息接口',1,'2025-11-21 14:27:50','2026-02-06 10:52:45'),(17,'/im-business/group/create','创建群组','ADMIN','创建群组接口',1,'2026-02-06 10:51:40','2026-02-06 13:59:18'),(18,'/im-business/group/info/*','查询群组信息','ADMIN','查询群组详细信息',1,'2026-02-06 10:51:46','2026-02-06 10:51:46'),(19,'/im-business/group/list/*','查询用户群组','ADMIN','查询用户加入的所有群组',1,'2026-02-06 10:51:51','2026-02-06 10:51:51'),(20,'/im-business/group/dissolve/*','解散群组','ADMIN','解散群组接口（仅群主）',1,'2026-02-06 10:51:57','2026-02-06 10:51:57'),(21,'/im-business/group/quit/*','退出群组','ADMIN','退出群组接口',1,'2026-02-06 10:52:01','2026-02-06 10:52:01'),(22,'/im-business/group/members/add','添加群成员','ADMIN','添加群成员到群组',1,'2026-02-06 10:52:07','2026-02-06 10:52:07'),(23,'/im-business/group/members/remove','移除群成员','ADMIN','移除群成员接口（仅群主）',1,'2026-02-06 10:52:28','2026-02-06 10:52:28'),(24,'/im-business/group/members/*','查询群成员列表','ADMIN','查询群组的所有成员',1,'2026-02-06 10:52:28','2026-02-06 10:52:28'),(25,'/im-business/groupMember/test/warmup-cache/*','预热缓存','ADMIN','预热用户群列表缓存（测试接口）',1,'2026-02-06 10:52:45','2026-02-06 10:52:45'),(31,'/im-auth/verify/code/*','验证码发送','ADMIN','验证码发送',1,'2026-03-31 15:19:44','2026-03-31 16:06:48'),(49,'/im-business/api/group/create','创建群组','ADMIN','创建群组接口',1,'2026-04-19 16:41:09','2026-04-19 16:41:09'),(50,'/im-business/api/group/members/add','添加群成员','ADMIN','添加群成员接口',1,'2026-04-19 16:41:09','2026-04-19 16:41:09'),(51,'/im-business/api/group/list','群组列表','ADMIN','查询当前用户群组列表',1,'2026-04-19 16:41:09','2026-04-19 16:41:09'),(52,'/im-business/api/group/info/*','群组详情','ADMIN','查询群组详情接口',1,'2026-04-19 16:41:09','2026-04-19 16:41:09'),(53,'/im-business/api/group/dissolve/*','解散群组','ADMIN','解散群组接口',1,'2026-04-19 16:41:09','2026-04-19 16:41:09'),(54,'/im-business/api/group/quit/*','退出群组','ADMIN','退出群组接口',1,'2026-04-19 16:41:09','2026-04-19 16:41:09');
/*!40000 ALTER TABLE `im_resource_role` ENABLE KEYS */;

/*!40000 ALTER TABLE `im_sensitive_word` DISABLE KEYS */;
INSERT INTO `im_sensitive_word` VALUES (1,'测试敏感词1',5,NULL,1,'测试用',NULL,'2026-01-22 16:30:18','2026-01-22 16:30:18'),(2,'测试敏感词2',5,NULL,1,'测试用',NULL,'2026-01-22 16:30:18','2026-01-22 16:30:18'),(3,'李强',1,NULL,1,NULL,NULL,'2026-01-26 05:50:35','2026-01-26 05:50:35'),(4,'杀人',3,NULL,1,NULL,NULL,'2026-01-26 05:53:37','2026-01-26 05:53:40');
/*!40000 ALTER TABLE `im_sensitive_word` ENABLE KEYS */;
/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

