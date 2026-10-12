package com.xzll.console.controller;

import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.console.service.MessageQueryRouter;
import com.xzll.console.vo.MessagePageResultVO;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class C2CMessageHistoryControllerTest {

    @Mock
    private MessageQueryRouter messageQueryRouter;

    @InjectMocks
    private C2CMessageHistoryController controller;

    @ParameterizedTest
    @CsvSource({"1", "100"})
    void historyPageAcceptsSupportedBoundary(int limit) {
        MessagePageResultVO page = page(limit);
        when(messageQueryRouter.getLatestMessagesPage(limit, null)).thenReturn(page);

        controller.getMessageHistoryByPage(limit, null);

        verify(messageQueryRouter).getLatestMessagesPage(limit, null);
    }

    @ParameterizedTest
    @CsvSource({"-1", "0", "101"})
    void historyPageRejectsUnsupportedLimitWithoutQueryingStorage(int limit) {
        WebBaseResponse<MessagePageResultVO> response = controller.getMessageHistoryByPage(limit, null);

        assertNotEquals(1, response.getCode());
        assertEquals("limit必须在1到100之间", response.getMsg());
        verifyNoInteractions(messageQueryRouter);
    }

    @Test
    void historyPageDoesNotExposeStorageExceptionMessage() {
        when(messageQueryRouter.getLatestMessagesPage(20, null))
                .thenThrow(new RuntimeException("mongodb://user:password@internal-host"));

        WebBaseResponse<MessagePageResultVO> response = controller.getMessageHistoryByPage(20, null);

        assertEquals("消息查询失败", response.getMsg());
        assertFalse(response.getMsg().contains("password"));
    }

    private MessagePageResultVO page(int limit) {
        MessagePageResultVO page = new MessagePageResultVO();
        page.setCount(0);
        page.setLimit(limit);
        page.setHasMore(false);
        page.setDataSource("MongoDB");
        return page;
    }
}
