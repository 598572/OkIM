package com.xzll.business.dto.request;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import lombok.Data;
import java.util.List;

/**
 * 合并转发请求DTO
 * 对标微信：选择多条消息 -> 合并转发到另一个会话
 */
@Data
public class MergeForwardRequest {
    /** 源会话ID */
    @NotBlank(message = "源会话ID不能为空")
    private String sourceChatId;
    
    /** 目标会话ID */
    @NotBlank(message = "目标会话ID不能为空")
    private String targetChatId;
    
    /** 要转发的消息ID列表（雪花ID，用 Long 精确接收，避免 double 科学计数法失真） */
    @NotEmpty(message = "消息列表不能为空")
    private List<Long> msgIds;
    
    /** 操作人ID */
    @NotBlank(message = "操作人ID不能为空")
    private String userId;
}
