package com.xzll.common.pojo.event;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/**
 * KickEvent 序列化/反序列化单元测试（ch7 踢线事件通道）
 * 覆盖：正常往返、全端踢线（deviceType=null）、非法JSON、缺失userId
 */
class KickEventTest {

    @Test
    void roundTrip_serializeAndDeserialize_keepsAllFields() {
        String json = KickEvent.toJson("1001", 1, "logout");
        assertNotNull(json);

        KickEvent event = KickEvent.fromJson(json);
        assertNotNull(event);
        assertEquals("1001", event.getUserId());
        assertEquals(1, event.getDeviceType());
        assertEquals("logout", event.getReason());
    }

    @Test
    void roundTrip_batchKickWithNullDeviceType_keepsNull() {
        String json = KickEvent.toJson("1002", null, "batch_logout");
        KickEvent event = KickEvent.fromJson(json);

        assertNotNull(event);
        assertEquals("1002", event.getUserId());
        assertNull(event.getDeviceType());
        assertEquals("batch_logout", event.getReason());
    }

    @Test
    void fromJson_malformedOrBlankJson_returnsNull() {
        assertNull(KickEvent.fromJson("{not valid json"));
        assertNull(KickEvent.fromJson(""));
        assertNull(KickEvent.fromJson(null));
        assertNull(KickEvent.fromJson("   "));
    }

    @Test
    void fromJson_blankUserId_returnsNull() {
        String json = KickEvent.toJson("", 1, "logout");
        assertNull(KickEvent.fromJson(json));
    }
}
