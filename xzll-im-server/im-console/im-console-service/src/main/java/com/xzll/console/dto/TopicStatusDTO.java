package com.xzll.console.dto;

import lombok.Data;

/**
 * 话题上下架请求
 *
 * @author xzll
 */
@Data
public class TopicStatusDTO {

    /**
     * 状态：0-下架，1-上架
     */
    private Integer status;
}
