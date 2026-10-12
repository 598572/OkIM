package com.xzll.business.cluster.mq;

import com.xzll.business.entity.mongo.DataSyncDeadLetter;
import com.xzll.common.rocketmq.ClusterEvent;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import jakarta.annotation.Resource;
import java.util.Date;
import java.util.List;

/**
 * ch08批B4(R13)：data-sync 补偿重发编排。
 * 服务类（DataSyncCompensationService）只依赖 MongoTemplate（避免与 Producer 循环依赖），
 * 本任务类完成"查到期 → 重发 → 按结果闭环"的编排：
 * 重发用同步 sendClusterEvent（补偿量小且低频，确定性优先），成功 markSent、失败 recordFailure 递增退避。
 */
@Slf4j
@Component
public class DataSyncCompensationTask {

    private static final String TAG = "[data-sync补偿]";

    @Resource
    private DataSyncCompensationService compensationService;

    @Resource
    private RocketMqProducerWrap rocketMqProducerWrap;

    @Scheduled(fixedRateString = "${im.datasync.compensation.rescan-ms:30000}")
    public void resendDue() {
        List<DataSyncDeadLetter> dueList;
        try {
            dueList = compensationService.findDuePending(new Date(), 200);
        } catch (Exception e) {
            log.error("{}查询到期记录异常", TAG, e);
            return;
        }
        if (dueList == null || dueList.isEmpty()) {
            return;
        }
        log.info("{}本轮重发{}条到期补偿记录", TAG, dueList.size());

        for (DataSyncDeadLetter dl : dueList) {
            try {
                ClusterEvent event = new ClusterEvent();
                event.setClusterEventType(dl.getEventType());
                event.setData(dl.getPayloadJson());
                event.setBalanceId(dl.getBalanceId());

                boolean sent = rocketMqProducerWrap.sendClusterEvent(dl.getTopic(), event, dl.getBalanceId());
                if (sent) {
                    compensationService.markSent(dl.getEventId());
                    log.info("{}重发成功 - eventId: {}, topic: {}, balanceId: {}",
                        TAG, dl.getEventId(), dl.getTopic(), dl.getBalanceId());
                } else {
                    compensationService.recordFailure(dl.getEventId(), dl.getEventType(), dl.getTopic(),
                        dl.getBalanceId(), dl.getPayloadJson(), "重发同步返回失败");
                }
            } catch (Exception e) {
                compensationService.recordFailure(dl.getEventId(), dl.getEventType(), dl.getTopic(),
                    dl.getBalanceId(), dl.getPayloadJson(), "重发异常: " + e.getMessage());
            }
        }
    }
}
