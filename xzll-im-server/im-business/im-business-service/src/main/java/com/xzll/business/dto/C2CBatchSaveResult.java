package com.xzll.business.dto;

import com.xzll.business.service.C2CSaveResult;
import com.xzll.common.pojo.request.C2CSendMsgAO;
import lombok.Getter;
import lombok.RequiredArgsConstructor;

import java.util.List;

/**
 * ch08 v21：批量落库结果——结果列表与入参顺序对齐；
 * firstInsertDtos 供会话元数据等"仅首次"副作用遍历；failedDtos 非空时调用方抛异常转 MQ 重投。
 */
@Getter
@RequiredArgsConstructor
public class C2CBatchSaveResult {

    private final List<C2CSaveResult> results;
    private final List<C2CSendMsgAO> firstInsertDtos;
    private final List<C2CSendMsgAO> failedDtos;

    public boolean hasFailed() {
        return !failedDtos.isEmpty();
    }
}
