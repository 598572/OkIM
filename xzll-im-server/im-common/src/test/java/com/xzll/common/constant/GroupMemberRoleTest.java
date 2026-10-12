package com.xzll.common.constant;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * feat-group-permissions 1.1 地基：群成员角色编码契约。
 *
 * group:members:{groupId} 缓存 value 必须与 im-connect GroupMsgWithdrawProtoStrategyImpl
 * 的 getGroupRole 比较值一致（"owner"/"admin"/"member"），否则管理员/群主撤回他人恒失败。
 * 本测试钉死 memberRole(1/2/3) ↔ 缓存串 的双向映射，作为 im-business 写入端与
 * im-connect 读取端的唯一真相源。
 */
class GroupMemberRoleTest {

    @Test
    void toCacheValue_mapsKnownRoles() {
        assertEquals("owner", GroupMemberRole.toCacheValue(1));
        assertEquals("admin", GroupMemberRole.toCacheValue(2));
        assertEquals("member", GroupMemberRole.toCacheValue(3));
    }

    @Test
    void toCacheValue_unknownOrNull_failsSafeToMember() {
        // fail-safe：未知/空角色降级为最低权限 member（不授予 admin/owner 能力）
        assertEquals("member", GroupMemberRole.toCacheValue(null));
        assertEquals("member", GroupMemberRole.toCacheValue(0));
        assertEquals("member", GroupMemberRole.toCacheValue(99));
        assertEquals("member", GroupMemberRole.toCacheValue(-1));
    }

    @Test
    void fromCacheValue_mapsKnownStrings() {
        assertEquals(1, GroupMemberRole.fromCacheValue("owner"));
        assertEquals(2, GroupMemberRole.fromCacheValue("admin"));
        assertEquals(3, GroupMemberRole.fromCacheValue("member"));
    }

    @Test
    void fromCacheValue_unknownOrNull_failsSafeToMember() {
        assertEquals(3, GroupMemberRole.fromCacheValue(null));
        assertEquals(3, GroupMemberRole.fromCacheValue(""));
        assertEquals(3, GroupMemberRole.fromCacheValue("bogus"));
    }

    @Test
    void roundTrip_preservesRole() {
        for (int role : new int[]{1, 2, 3}) {
            assertEquals(role, GroupMemberRole.fromCacheValue(GroupMemberRole.toCacheValue(role)));
        }
    }

    // ===== feat-group-permissions 批次3：缓存 value 扩展 mute 标记（格式 role:muteFlag）=====

    @Test
    void toCacheValueWithMute_appendsMuteFlag() {
        assertEquals("member:1", GroupMemberRole.toCacheValue(3, 1));
        assertEquals("owner:0", GroupMemberRole.toCacheValue(1, 0));
        assertEquals("admin:0", GroupMemberRole.toCacheValue(2, null)); // null mute → 0
    }

    @Test
    void parseRole_handlesMuteSuffixAndLegacy() {
        assertEquals(3, GroupMemberRole.parseRole("member:1"));   // 新格式
        assertEquals(3, GroupMemberRole.parseRole("member"));      // 旧格式兼容
        assertEquals(2, GroupMemberRole.parseRole("admin:0"));
        assertEquals(1, GroupMemberRole.parseRole("owner:1"));
        assertEquals(3, GroupMemberRole.parseRole(null));          // fail-safe
        assertEquals(3, GroupMemberRole.parseRole("bogus:1"));     // 未知 → member
    }

    @Test
    void parseMuted_handlesMuteSuffixAndLegacy() {
        assertTrue(GroupMemberRole.parseMuted("member:1"));
        assertFalse(GroupMemberRole.parseMuted("member:0"));
        assertFalse(GroupMemberRole.parseMuted("member")); // 旧格式无 mute 段 → 未禁言
        assertFalse(GroupMemberRole.parseMuted(null));
    }
}
