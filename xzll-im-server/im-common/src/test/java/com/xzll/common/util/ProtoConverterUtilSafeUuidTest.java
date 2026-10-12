package com.xzll.common.util;

import com.google.protobuf.ByteString;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;

/**
 * ch08批B1(P2-4)：safeBytesToUuidString——异常输入不抛异常（日志路径安全）。
 */
class ProtoConverterUtilSafeUuidTest {

    @Test
    void normalUuid_roundTrips() {
        String uuid = "550e8400-e29b-41d4-a716-446655440000";
        ByteString bytes = ProtoConverterUtil.uuidStringToBytes(uuid);
        assertEquals(uuid, ProtoConverterUtil.safeBytesToUuidString(bytes));
    }

    @Test
    void nonSixteenBytes_doesNotThrow_returnsHexFallback() {
        ByteString odd = ByteString.copyFrom(new byte[10]);
        String r = assertDoesNotThrow(() -> ProtoConverterUtil.safeBytesToUuidString(odd));
        assertEquals(20, r.length(), "10 字节 → 20 位 hex 兜底");
    }

    @Test
    void emptyAndNull_safe() {
        assertEquals("", ProtoConverterUtil.safeBytesToUuidString(ByteString.EMPTY));
        assertEquals("", ProtoConverterUtil.safeBytesToUuidString(null));
    }
}
