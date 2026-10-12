package com.xzll.business.service;

import cn.hutool.json.JSONUtil;
import com.xzll.business.cluster.mq.RocketMqProducerWrap;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.rocketmq.ClusterEvent;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.util.HashMap;
import java.util.Map;

/**
 * 消息助手索引事件发布器（CH12-B）。
 *
 * 纪律（开发方案 §7.1）：
 * - 只发定位字段（会话/消息ID/时间/版本），不带原文——取数时由 Java 现场复核；
 * - 发布失败绝不阻塞消息主链路：吞异常记日志，漏发由补偿回填扫描兜底；
 * - 主链路不等待 Embedding 或模型。
 */
@Slf4j
@Service
public class AssistantIndexEventPublisher {

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    /** 版本号：正文当前实现固定 1；失效（墓碑）版本更高，乱序旧事件不得复活正文 */
    public static final long VERSION_TEXT = 1L;
    public static final long VERSION_TOMBSTONE = 2L;

    public void publishNotify(String chatId, String chatType, String msgId, Long msgCreateTime) {
        publish(ImConstant.ClusterEventTypeConstant.ASSISTANT_INDEX_NOTIFY,
                chatId, chatType, msgId, msgCreateTime, VERSION_TEXT);
    }

    public void publishInvalidate(String chatId, String chatType, String msgId, Long msgCreateTime) {
        publish(ImConstant.ClusterEventTypeConstant.ASSISTANT_INDEX_INVALIDATE,
                chatId, chatType, msgId, msgCreateTime, VERSION_TOMBSTONE);
    }

    private void publish(int eventType, String chatId, String chatType, String msgId,
                         Long msgCreateTime, long version) {
        try {
            Map<String, Object> data = new HashMap<>();
            data.put("chatId", chatId);
            data.put("chatType", chatType);
            data.put("msgId", msgId);
            data.put("msgCreateTime", msgCreateTime == null ? 0L : msgCreateTime);
            data.put("version", version);
            data.put("eventId", "aidx-" + msgId + "-" + eventType);

            ClusterEvent event = new ClusterEvent();
            event.setClusterEventType(eventType);
            event.setData(JSONUtil.toJsonStr(data));
            boolean ok = rocketMqProducerWrap.sendClusterEvent(
                    ImConstant.TopicConstant.XZLL_ASSISTANT_TOPIC, event, chatId);
            if (!ok) {
                log.warn("助手索引事件发布失败（补偿扫描兜底） eventType={} msgId={}", eventType, msgId);
            }
        } catch (Exception e) {
            log.warn("助手索引事件发布异常（不影响消息主链路） eventType={} msgId={}", eventType, msgId, e);
        }
    }
}
