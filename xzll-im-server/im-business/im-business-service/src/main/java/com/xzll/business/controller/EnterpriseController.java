package com.xzll.business.controller;

import com.xzll.common.pojo.base.WebBaseResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;
import java.util.Map;

/**
 * 书稿 9.3.3 修复示例二：补齐业务侧角色与接口权限——企业成员管理演示接口。
 *
 * <p>RBAC 设计：
 * <ul>
 *   <li>网关资源表：/im-business/api/enterprise/members -> ENTERPRISE_ADMIN（单角色，
 *       演示"角色不相干性"——USER 拒绝、ADMIN 亦拒绝，仅 ENTERPRISE_ADMIN 放行）；</li>
 *   <li>角色签发：im_enterprise_admin 白名单表（auth 登录时追加 authorities）；</li>
 *   <li>纵深：直连需 x-internal-key 密钥门（InternalAuthFilter），身份头仅网关注入。</li>
 * </ul>
 * 演示数据内嵌（企业成员管理的产品功能此处从略，聚焦 RBAC 权限面）。
 */
@Slf4j
@RestController
@RequestMapping("/api/enterprise")
public class EnterpriseController {

    @GetMapping("/members")
    public WebBaseResponse<List<Map<String, Object>>> members() {
        List<Map<String, Object>> members = List.of(
                Map.of("memberId", "1001", "name", "企业成员A", "dept", "研发部", "role", "member"),
                Map.of("memberId", "1002", "name", "企业成员B", "dept", "研发部", "role", "member"),
                Map.of("memberId", "1003", "name", "企业成员C", "dept", "市场部", "role", "admin"));
        log.info("【9.3.3】企业成员列表查询成功（ENTERPRISE_ADMIN 已过网关角色匹配） - count: {}",
                members.size());
        return WebBaseResponse.returnResultSuccess(members);
    }
}
