package com.xzll.auth.constant;

/**
 * @Author: hzz
 * @Date: 2024/6/10 11:05:14
 * @Description: 认证相关常量
 */
public class AuthConstant {
    
    /**
     * 默认用户状态 - 启用
     */
    public static final Integer DEFAULT_USER_STATUS = 1;
    
    /**
     * 默认用户角色
     * SEC-22: 注册/普通用户不再默认 ADMIN（CWE-269）——普通用户为 USER；
     * ADMIN 仅授予 im_admin_user 表成员（loadUserByUsername 按表判定）。
     */
    public static final String DEFAULT_USER_ROLE = "USER";

    /**
     * SEC-22: 管理员角色值（im_admin_user 表成员授予）
     */
    public static final String ADMIN_ROLE = "ADMIN";

    /** 书稿 9.3.3: 企业管理员角色——/im-business/api/enterprise/** 专属（演示"角色不相干性"：ADMIN 亦不可访问） */
    public static final String ENTERPRISE_ADMIN_ROLE = "ENTERPRISE_ADMIN";

    /**
     * SEC-22: 角色前缀说明（重要，勿"修复"）——网关 JwtGrantedAuthoritiesConverter 对 JWT
     * authorities 加一次 ROLE_ 前缀，AuthorizationManager 对资源表 roles 再加一次 ROLE_ 前缀，
     * 两侧前缀相互抵消：**auth 写入值与资源表 DB 值必须逐字相等且均无前缀**（"ADMIN"/"USER"）。
     * 若在此处拼接前缀会产生 ROLE_ROLE_xxx 双重前缀导致全量 -23。
     */
    public static final String ROLE_PREFIX = "ROLE_";
    
    /**
     * 默认性别 - 未知
     */
    public static final Integer DEFAULT_SEX = -1;
    
    /**
     * 默认注册终端类型 - Web端
     */
    public static final Integer DEFAULT_REGISTER_TERMINAL_TYPE = 4;
    
    /**
     * Token前缀
     */
    public static final String TOKEN_PREFIX = "Bearer ";
    
    /**
     * 用户ID在JWT中的键名
     */
    public static final String JWT_USER_ID_KEY = "id";
    
    /**
     * 设备类型在JWT中的键名
     */
    public static final String JWT_DEVICE_TYPE_KEY = "device_type";
    
    /**
     * 用户名最小长度
     */
    public static final int USERNAME_MIN_LENGTH = 4;
    
    /**
     * 用户名最大长度
     */
    public static final int USERNAME_MAX_LENGTH = 20;
    
    /**
     * 密码最小长度
     */
    public static final int PASSWORD_MIN_LENGTH = 8;
    
    /**
     * 性别枚举
     */
    public enum Sex {
        UNKNOWN(-1, "未知"),
        FEMALE(0, "女"),
        MALE(1, "男");
        
        private final Integer code;
        private final String desc;
        
        Sex(Integer code, String desc) {
            this.code = code;
            this.desc = desc;
        }
        
        public Integer getCode() {
            return code;
        }
        
        public String getDesc() {
            return desc;
        }
    }
    
    /**
     * 注册终端类型枚举
     */
    public enum RegisterTerminalType {
        ANDROID(1, "Android"),
        IOS(2, "iOS"),
        MINI_PROGRAM(3, "小程序"),
        WEB(4, "Web");
        
        private final Integer code;
        private final String desc;
        
        RegisterTerminalType(Integer code, String desc) {
            this.code = code;
            this.desc = desc;
        }
        
        public Integer getCode() {
            return code;
        }
        
        public String getDesc() {
            return desc;
        }
    }
}
