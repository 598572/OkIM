package com.xzll.console.config;

import com.baomidou.mybatisplus.annotation.DbType;
import com.baomidou.mybatisplus.extension.plugins.MybatisPlusInterceptor;
import com.baomidou.mybatisplus.extension.plugins.inner.PaginationInnerInterceptor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * @Author: hzz
 * @Date: 2026/08/31
 * @Description: MyBatis-Plus 配置类
 *
 * 功能说明：
 * - 注册分页拦截器（PaginationInnerInterceptor）
 * - 2026-08-31 web 管理端对齐轮实锤：im-console 此前未注册分页拦截器，
 *   所有 selectPage 不生成 LIMIT（返回全量，翻页重复数据）。
 *   注册后管理端全部分页（用户/群/话题/公告等）变为真实分页。
 * - maxLimit=500：防止误传超大 pageSize 拖垮数据库
 *
 * 注意：im-business / im-social 同样未注册（app 端分页行为现状），
 * 影响 app 端需回归验证，已登记 backlog 后续评估，本类只作用于 im-console。
 */
@Slf4j
@Configuration
public class MybatisPlusConfig {

    @Bean
    public MybatisPlusInterceptor mybatisPlusInterceptor() {
        MybatisPlusInterceptor interceptor = new MybatisPlusInterceptor();
        PaginationInnerInterceptor pagination = new PaginationInnerInterceptor(DbType.MYSQL);
        pagination.setMaxLimit(500L);
        interceptor.addInnerInterceptor(pagination);
        log.info("MyBatis-Plus 分页拦截器已注册（PaginationInnerInterceptor, DbType=MYSQL, maxLimit=500）");
        return interceptor;
    }
}
