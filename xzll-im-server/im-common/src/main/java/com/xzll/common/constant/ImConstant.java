package com.xzll.common.constant;

import io.netty.util.AttributeKey;

import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

public interface ImConstant {
    public static final String USER_ID = "userId";

    public static final String TOKEN = "token";

    public static final String START_TIME = "startTime";

    public static String WEBSOCKET_PATH = "/websocket";


    /**
     * 默认的业务类型 方便后期区分不同业务线
     */
    public static final Integer DEFAULT_BIZ_TYPE = 100;

    public static final AttributeKey<String> USER_ID_KEY = AttributeKey.valueOf(USER_ID);


    public static class TraceConstant {
        public static final String TRACE_ID = "im_trace_id";

        public static final String TRACE_ID_HTTP = "im_trace_id_http";

    }

    /**
     * im系统共工常量： 0否 ，1是
     */
    public static class CommonConstant {
        public static final Integer NO = 0;
        public static final Integer YES = 1;
    }



    // 数据同步相关常量
    public static final String DATA_TYPE_C2C_MSG_RECORD = "C2C_MSG_RECORD";
    public static final String OPERATION_TYPE_SAVE = "SAVE";
    public static final String OPERATION_TYPE_UPDATE_STATUS = "UPDATE_STATUS";
    public static final String OPERATION_TYPE_UPDATE_WITHDRAW = "UPDATE_WITHDRAW";

    /**
     * 表名/索引名常量
     */
    public static class TableConstant {
        /**
         * C2C消息记录表名/索引名（用于 MySQL、HBase、ES）
         */
        public static final String IM_C2C_MSG_RECORD = "im_c2c_msg_record";

        /**
         * 消息收藏表名
         */
        public static final String IM_MSG_FAVORITE = "im_msg_favorite";
    }

    /**
     * 会话类型
     */
    public static class ChatType {
        //单聊
        public static final String C2C = "1";
        //群聊
        public static final String GROUP = "2";

        public static final Map<String, String> CHAT_TYPE_MAP = new ConcurrentHashMap();

        static {
            CHAT_TYPE_MAP.put(C2C, C2C);
            CHAT_TYPE_MAP.put(GROUP, GROUP);
        }
    }

    /**
     * rocketMq topic
     */
    public static class TopicConstant {
        public static final String XZLL_C2CMSG_TOPIC = "XZLL-C2CMSG-TOPIC";
        public static final String XZLL_DATA_SYNC_TOPIC = "IM_C2CMSG-SYNC-ES-TOPIC";

        /**
         * 群聊消息 Topic（Mq广播方案）
         */
        public static final String XZLL_GROUPMSG_TOPIC = "XZLL-GROUPMSG-TOPIC";

        /**
         * 音视频通话 Topic（通话超时延迟消息，feat-call-c2c-experience design D3）
         */
        public static final String XZLL_VIDEOCALL_TOPIC = "XZLL-VIDEOCALL-TOPIC";

        /**
         * 用户群组缓存重建 Topic（异步重建缓存）
         */
        public static final String USER_GROUP_CACHE_REBUILD_TOPIC = "USER-GROUP-CACHE-REBUILD-TOPIC";

        /**
         * 用户群组缓存已更新 Topic（广播到所有 im-connect）
         */
        public static final String USER_GROUP_CACHE_UPDATED_TOPIC = "USER-GROUP-CACHE-UPDATED-TOPIC";
        public static final String USER_FRIEND_CACHE_REBUILD_TOPIC = "USER-FRIEND-CACHE-REBUILD-TOPIC";

        /**
         * 消息助手 Topic（第12章：落库后索引通知/失效，轻量异步，主链路不等待 AI）
         */
        public static final String XZLL_ASSISTANT_TOPIC = "XZLL-ASSISTANT-TOPIC";
    }

    /**
     * RocketMQ 消费者组
     */
    public static class ConsumerGroupConstant {
        /**
         * 群聊消息消费者组
         */
        public static final String GROUP_MSG_CONSUMER = "GROUP-MSG-CONSUMER";

        /**
         * 用户群组缓存重建消费者组（im-business）
         */
        public static final String USER_GROUP_CACHE_REBUILD_CONSUMER = "USER-GROUP-CACHE-REBUILD-CONSUMER";

        /**
         * 用户群组缓存已更新消费者组（im-connect）
         */
        public static final String USER_GROUP_CACHE_UPDATED_CONSUMER = "USER-GROUP-CACHE-UPDATED-CONSUMER";
        public static final String USER_FRIEND_CACHE_REBUILD_CONSUMER = "USER-FRIEND-CACHE-REBUILD-CONSUMER";
    }

    /**
     * RocketMQ Tag 标签
     */
    public static class TagConstant {
        /**
         * 群聊发送消息 Tag
         */
        public static final String GROUP_SEND_MSG = "GROUP_SEND_MSG";
        /**
         * 群离线消息 Tag
         */
        public static final String GROUP_OFF_LINE_MSG = "GROUP_OFF_LINE_MSG";
    }

    public static class RedisKeyConstant {

        //=======================im服务器信息相关 key=======================
        /**
         * 服务器信息，每一个imConnect服务启动 都会往redis（后期可能改成zookeeper）注册 ip和端口 key就是NETTY_IP_PORT
         */
        public static final String NETTY_IP_PORT = "imServer:nettyIpPort:";
        /**
         * 给登录用户分配im服务时，的负载均衡算法的：轮询key
         */
        public static final String IM_SERVER_ROUND_COUNTER_KEY = "imServer:roundCounter:";


        //=======================用户登录相关消息相关 key =======================
        /**
         * 用户登录的token key
         */
        public static final String USER_TOKEN_KEY = "userLogin:token:";
        /**
         * 路由信息前缀
         */
        public final static String ROUTE_PREFIX = "userLogin:server:";

        /**
         * 用户登录状态前缀
         */
        public final static String LOGIN_STATUS_PREFIX = "userLogin:status:";
        public final static String LOGIN_CHANNEL_PREFIX = "userLogin:channel:";   // ch08批B3(R10)：连接标识，断连清理原子守卫


        //=======================离线消息相关 key =======================
        /**
         * 离线消息缓存key
         */
        public static final String OFF_LINE_MSG_KEY = "offLine:msgKey:";
        
        /**
         * 离线好友请求推送缓存key
         */
        public static final String OFF_LINE_FRIEND_REQUEST_KEY = "offLine:friendRequest:";
        
        /**
         * 离线好友响应推送缓存key
         */
        public static final String OFF_LINE_FRIEND_RESPONSE_KEY = "offLine:friendResponse:";
        /**
         * 离线撤回事件缓存key（feat-withdraw-offline-push，ZSet，仿好友请求）
         */
        public static final String OFF_LINE_WITHDRAW_KEY = "offLine:withdraw:";

        /**
         * C2C消息重试队列key（ZSet）
         */
        public static final String C2C_MSG_RETRY_QUEUE = "C2C_MSG_RETRY_QUEUE";
        
        /**
         * C2C消息重试索引key（Hash，用于快速删除）
         */
        public static final String C2C_MSG_RETRY_INDEX = "C2C_MSG_RETRY_INDEX";

        /**
         * ch08 v17：已送达墓碑（String, value=1, TTL 120s）。
         * dack 删除条目时写入；登记 Lua 见墓碑即放弃登记——不变量"已送达永不重推"，
         * 杜绝跨节点转发超时歧义下 X 节点补登记复活已被 Y 节点删除的条目（dup 根因）。
         */
        public static final String C2C_MSG_RETRY_DELIVERED = "C2C_MSG_RETRY_DELIVERED";

        //=======================验证码相关 key =======================
        /**
         * 短信验证码 key
         */
        public static final String VERIFY_CODE_KEY = "verify:code:";
        /**
         * 验证码发送间隔限制 key（60秒）
         */
        public static final String VERIFY_CODE_LIMIT_KEY = "verify:code:limit:";
        /**
         * 验证码每日发送次数限制 key
         */
        public static final String VERIFY_CODE_COUNT_KEY = "verify:code:count:";

        //=======================群聊相关 key =======================
        /**
         * 用户群列表缓存 key（用户加入的所有群）
         */
        public static final String USER_GROUPS_CACHE_PREFIX = "user:groups:";
        public static final String USER_FRIENDS_CACHE_PREFIX = "user:friends:";

        /**
         * 群成员列表缓存 key
         */
        public static final String GROUP_MEMBERS_PREFIX = "group:members:";
        /**
         * SEC-32: 群撤回广播前置校验的发送者索引（msgId -> fromUserId，TTL 覆盖撤回窗）。
         * 业务落库时写入，connect 层普通成员撤回广播前反查——修复"广播先于权威校验"
         * 的越权假撤回（round 7 群撤回干净复测 G2/G3 实证）。
         */
        public static final String GROUP_MSG_SENDER_PREFIX = "group:msg:sender:";
        /**
         * SEC-23 补完: refresh 令牌状态化键（userLogin:refresh:{uid}:{deviceType} -> md5）。
         * 修复前 refresh 为无状态 180 天 JWT：可无限复用、登出无法吊销
         * （端到端实测：登出后持旧 refreshToken 绕过吊销重获会话）。
         * 一次性语义：登录/刷新覆盖同键 -> 旧 refresh md5 失配即废。
         */
        public static final String USER_REFRESH_TOKEN_KEY = "userLogin:refresh:";

        /**
         * 群信息缓存 key
         */
        public static final String GROUP_INFO_PREFIX = "group:info:";

        /**
         * 群离线消息 key（读扩散，按群存储）
         */
        public static final String GROUP_OFFLINE_MSG_PREFIX = "group:offline:";

        //=======================社交模块相关 key =======================
        /**
         * 用户位置GEO
         */
        public static final String SOCIAL_GEO_USER = "social:geo:user";
        /**
         * 活动位置GEO
         */
        public static final String SOCIAL_GEO_ACTIVITY = "social:geo:activity";
        /**
         * 帖子点赞用户Set（social:like:post:{postId}）
         */
        public static final String SOCIAL_LIKE_POST_PREFIX = "social:like:post:";
        /**
         * 待同步点赞脏数据ZSet
         */
        public static final String SOCIAL_LIKE_DIRTY = "social:like:dirty";
        /**
         * 热帖排行ZSet
         */
        public static final String SOCIAL_HOT_POSTS = "social:hot:posts";
        /**
         * 帖子详情缓存（social:post:detail:{postId}）
         */
        public static final String SOCIAL_POST_DETAIL_PREFIX = "social:post:detail:";
        /**
         * 推荐用户ZSet
         */
        public static final String SOCIAL_RECOMMEND_USERS = "social:recommend:users";

        //=======================Redis Pub/Sub 主题（非存储key）=======================
        /**
         * 踢线事件主题（Redis pub/sub）：im-auth/im-console publish，im-connect 订阅
         * 消息体为 KickEvent JSON：{"userId":"123","deviceType":1,"reason":"logout"}
         */
        public static final String KICK_TOPIC = "im:kick:event";

        /** 通知设置本地缓存失效广播（pub/sub 主题，消息体=userId）：多 im-business 实例间同步失效 */
        public static final String NOTIFICATION_SETTINGS_INVALIDATE_TOPIC = "im:notification:settings:invalidate";

    }

    public static class ClusterEventTypeConstant {
        //发送单聊消息
        public static final int C2C_SEND_MSG = 10;
        //离线消息
        public static final int C2C_OFF_LINE_MSG = 20;
        //客户端响应的 ack消息
        public static final int C2C_CLIENT_RECEIVED_ACK_MSG = 30;
        //客户端 ack 批量事件（ch08万级QPS：connect 侧聚合多条 ack 一次入队，business 循环处理）
        public static final int C2C_CLIENT_RECEIVED_ACK_BATCH = 31;
        //撤回消息
        public static final int C2C_CLIENT_WITHDRAW_MSG = 40;
        //数据同步消息
        public static final int C2C_DATA_SYNC = 50;
        //好友申请推送
        public static final int FRIEND_REQUEST_PUSH = 60;
        //好友申请处理结果推送
        public static final int FRIEND_REQUEST_HANDLE_PUSH = 70;
        //ServerAck重试消息
        public static final int SERVER_ACK_RETRY = 80;
        //C2C消息重试消息
        public static final int C2C_MSG_RETRY = 90;

        //=======================群聊相关事件类型 =======================
        /**
         * 群聊发送消息
         */
        public static final int GROUP_SEND_MSG = 100;
        /**
         * 群离线消息
         */
        public static final int GROUP_OFF_LINE_MSG = 110;
        /**
         * 群聊消息ACK确认
         */
        public static final int GROUP_ACK_MSG = 120;
        /**
         * 群聊消息撤回
         */
        public static final int GROUP_WITHDRAW_MSG = 130;
        /**
         * 群@成员通知
         */
        public static final int GROUP_MENTION_MSG = 140;

        //=======================已读回执相关事件类型 =======================
        /**
         * 已读回执（水位线机制，按 lastReadMsgId 批量标记已读）
         */
        public static final int C2C_READ_RECEIPT = 150;
        /**
         * 群聊已读回执（水位线机制，im-business upsert 群成员已读水位线）
         */
        public static final int GROUP_READ_RECEIPT = 151;
        /**
         * 群已读回执推送（im-business 通知 im-connect 推送给被覆盖消息的作者）
         */
        public static final int GROUP_READ_RECEIPT_PUSH = 152;

        //=======================音视频通话相关事件类型 =======================
        /**
         * 通话超时判定（离线未接兜底，design D3）：initiateCall 发 60s 延迟消息，到点查 status
         */
        public static final int VIDEO_CALL_TIMEOUT = 160;

        //=======================群聊音视频通话事件类型（feat-call-group，复用 XZLL_GROUPMSG_TOPIC 广播）=======================
        /**
         * 群通话邀请广播（客户端上行触发，GroupMsgBroadcastConsumer 消费后按被邀请子集逐个推 CallPush）
         */
        public static final int GROUP_CALL_INVITE = 170;
        /**
         * 群通话成员加入通知（广播给房内已加入成员）
         */
        public static final int GROUP_CALL_MEMBER_JOIN = 171;
        /**
         * 群通话成员离开通知（广播给房内已加入成员，移除其画面）
         */
        public static final int GROUP_CALL_MEMBER_LEAVE = 172;
        /**
         * 群通话结束广播（主持人结束或最后一人离开，通知所有在线成员退出房间）
         */
        public static final int GROUP_CALL_END = 173;
        /**
         * 群通话超时判定（预留：走 XZLL_VIDEOCALL_TOPIC + VideoCallTimeoutConsumer 按 scene 分支，非 GROUPMSG 广播）
         */
        public static final int GROUP_CALL_TIMEOUT = 174;

        //=======================缓存管理相关事件类型 =======================
        /**
         * 用户群组缓存重建
         */
        public static final int USER_GROUP_CACHE_REBUILD = 200;
        /**
         * 用户群组缓存已更新
         */
        public static final int USER_GROUP_CACHE_UPDATED = 210;
        public static final int USER_FRIEND_CACHE_REBUILD = 220;

        //=======================消息助手相关事件类型（第12章 CH12-B，复用独立 Topic）=======================
        /**
         * 消息落库后索引通知（只带定位字段不带原文；取数时由 Java 现场复核权限/撤回）
         */
        public static final int ASSISTANT_INDEX_NOTIFY = 240;
        /**
         * 消息撤回/删除的索引失效（墓碑：Python 删除已建向量，防止撤回内容复活）
         */
        public static final int ASSISTANT_INDEX_INVALIDATE = 241;
    }


    public enum UserStatus {
        /**
         * 离线
         */
        OFF_LINE(0),

        //将来可能置忙

        /**
         * 在线
         */
        ON_LINE(5);

        private final Integer value;

        UserStatus(Integer value) {
            this.value = value;
        }

        public Integer getValue() {
            return value;
        }
    }

    /**
     * 消息状态更新条件，防止状态回退
     */
    public static class MsgStatusUpdateCondition {

        /**
         * 可以更新为未读的条件
         */
        public static Set<Integer> CAN_UPDATE_UN_READ = new HashSet<Integer>();

        /**
         * 可以更新为已读的条件
         */
        public static Set<Integer> CAN_UPDATE_READED = new HashSet<Integer>();

        static {
            CAN_UPDATE_UN_READ.add(MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode());
            CAN_UPDATE_UN_READ.add(MsgStatusEnum.MsgStatus.OFF_LINE.getCode());

            CAN_UPDATE_READED.add(MsgStatusEnum.MsgStatus.SERVER_RECEIVED.getCode());
            CAN_UPDATE_READED.add(MsgStatusEnum.MsgStatus.OFF_LINE.getCode());
            CAN_UPDATE_READED.add(MsgStatusEnum.MsgStatus.UN_READ.getCode());
        }
    }

    /**
     * 消息类型常量（与 proto MsgType 枚举对应）
     */
    public static class MsgType {
        // ========== 单聊相关 ==========
        public static final int C2C_SEND = 1;
        public static final int C2C_ACK = 2;
        public static final int C2C_WITHDRAW = 3;
        public static final int C2C_MSG_PUSH = 5;

        // ========== 群聊相关 ==========
        public static final int GROUP_SEND = 7;
        public static final int GROUP_MSG_PUSH = 8;
        public static final int GROUP_ACK = 9;
        public static final int GROUP_WITHDRAW = 10;
        public static final int GROUP_MENTION = 13;

        // ========== 好友相关 ==========
        public static final int FRIEND_REQUEST = 11;
        public static final int FRIEND_RESPONSE = 12;

        // ========== 已读回执 ==========
        public static final int READ_RECEIPT = 14;
        public static final int READ_RECEIPT_PUSH = 15;

        // ========== 输入状态 ==========
        public static final int TYPING_STATUS = 16;
        public static final int TYPING_STATUS_PUSH = 17;

        // ========== 通用功能 ==========
        public static final int GET_BATCH_MSG_IDS = 4;
        public static final int PUSH_BATCH_MSG_IDS = 6;
    }

}
