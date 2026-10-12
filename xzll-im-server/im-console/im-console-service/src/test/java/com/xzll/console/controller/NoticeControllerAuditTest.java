package com.xzll.console.controller;

import com.xzll.console.annotation.OperationLog;
import com.xzll.console.entity.SystemNoticeDO;
import org.junit.jupiter.api.Test;

import java.lang.reflect.Method;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;

class NoticeControllerAuditTest {

    @Test
    void updateAndDeleteCarryAuditMetadata() throws NoSuchMethodException {
        Method update = NoticeController.class.getMethod(
                "update", Long.class, SystemNoticeDO.class, String.class);
        Method delete = NoticeController.class.getMethod("delete", Long.class);

        OperationLog updateLog = update.getAnnotation(OperationLog.class);
        OperationLog deleteLog = delete.getAnnotation(OperationLog.class);
        assertNotNull(updateLog);
        assertNotNull(deleteLog);
        assertEquals("NOTICE_UPDATE", updateLog.operationType());
        assertEquals("NOTICE_DELETE", deleteLog.operationType());
    }
}
