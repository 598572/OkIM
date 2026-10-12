package com.xzll.common.constant;

/**
 * 群成员角色编码契约（feat-group-permissions 1.1 地基）。
 *
 * group:members:{groupId} 缓存 value 的唯一真相源：memberRole(1/2/3) ↔ 缓存串。
 * im-business 写入端（GroupMembersCacheService）与 im-connect 读取端
 * （GroupMsgWithdrawProtoStrategyImpl.getGroupRole）均以本类为准，避免双源漂移。
 */
public final class GroupMemberRole {

    public static final String CACHE_OWNER = "owner";
    public static final String CACHE_ADMIN = "admin";
    public static final String CACHE_MEMBER = "member";

    public static final int CODE_OWNER = 1;
    public static final int CODE_ADMIN = 2;
    public static final int CODE_MEMBER = 3;

    private GroupMemberRole() {
    }

    /**
     * memberRole(1/2/3) → 缓存串。
     * null/未知 → "member"（fail-safe：降级为最低权限，绝不误授 admin/owner 能力）。
     */
    public static String toCacheValue(Integer memberRole) {
        if (memberRole == null) {
            return CACHE_MEMBER;
        }
        switch (memberRole) {
            case CODE_OWNER:
                return CACHE_OWNER;
            case CODE_ADMIN:
                return CACHE_ADMIN;
            default:
                return CACHE_MEMBER;
        }
    }

    /**
     * 缓存串 → memberRole(1/2/3)。
     * null/未知 → 3（fail-safe）。
     */
    public static int fromCacheValue(String cacheValue) {
        if (cacheValue == null) {
            return CODE_MEMBER;
        }
        switch (cacheValue) {
            case CACHE_OWNER:
                return CODE_OWNER;
            case CACHE_ADMIN:
                return CODE_ADMIN;
            default:
                return CODE_MEMBER;
        }
    }

    /**
     * memberRole + muteFlag → 缓存串（格式 "role:mute"，如 "member:1"）。
     * 批次3 单人禁言：mute 标记随角色串一同进 group:members:{groupId} value。
     * muteFlag 非法/空 → 0（未禁言）。
     */
    public static String toCacheValue(Integer memberRole, Integer muteFlag) {
        return toCacheValue(memberRole) + ":" + (muteFlag != null && muteFlag == 1 ? 1 : 0);
    }

    /**
     * 从缓存串解析角色 code：兼容新格式 "role:mute" 与旧格式 "role"。
     * null/未知 → member(3)。
     */
    public static int parseRole(String cacheValue) {
        if (cacheValue == null) {
            return CODE_MEMBER;
        }
        String rolePart = cacheValue.contains(":")
                ? cacheValue.substring(0, cacheValue.indexOf(':'))
                : cacheValue;
        return fromCacheValue(rolePart);
    }

    /**
     * 从缓存串解析是否禁言：新格式 "role:1" → true；旧格式/无 mute 段 → false。
     */
    public static boolean parseMuted(String cacheValue) {
        if (cacheValue == null) {
            return false;
        }
        int idx = cacheValue.indexOf(':');
        if (idx < 0 || idx == cacheValue.length() - 1) {
            return false;
        }
        return "1".equals(cacheValue.substring(idx + 1));
    }
}
