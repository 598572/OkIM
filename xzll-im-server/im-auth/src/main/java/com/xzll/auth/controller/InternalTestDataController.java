package com.xzll.auth.controller;

import cn.hutool.core.lang.Assert;
import com.xzll.auth.domain.TestUserCreateRequest;
import com.xzll.auth.domain.UserDTO;
import com.xzll.auth.security.PressureTestGate;
import com.xzll.auth.service.UserService;
import com.xzll.common.pojo.base.WebBaseResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 压测数据准备——专用测试账号创建入口（pressure-test-data-api-v1）。
 * <p>
 * 单次创建一人；复用 {@code UserServiceImpl.registerUser} 的正常业务逻辑
 * （输入校验/唯一性/压缩雪花 UID/BCrypt/默认值），仅不经验证码链路。
 * 门控由 {@link PressureTestKeyFilter} 在过滤器链完成（禁用 404 / 密钥错 401），
 * 此处再校验一次 gate（纵深防御）：即使过滤器被绕过也不执行业务。
 * <p>
 * 该路径不在 permitAll 清单——未通过密钥校验的请求到不了本控制器；
 * 响应只返回 business userId 与 username，不返回任何密码材料。
 */
@Slf4j
@RestController
@RequestMapping("/internal/test-data")
public class InternalTestDataController {

    /** listUsers 为 like 查询，精确匹配前的最大取样数（用户名唯一，仅防误配）。 */
    static final int LOOKUP_LIMIT = 50;

    private final UserService userService;
    private final PressureTestGate gate;

    public InternalTestDataController(UserService userService, PressureTestGate gate) {
        this.userService = userService;
        this.gate = gate;
    }

    @PostMapping("/users")
    public WebBaseResponse<Map<String, Object>> createUser(
            @RequestBody @Validated TestUserCreateRequest request) {
        // 纵深防御：过滤器已拦截，这里再确认一次启用状态（fail-closed）
        if (!gate.isEnabled()) {
            log.info("压测数据入口业务前拒绝：入口未启用");
            return WebBaseResponse.returnResultError("压测数据入口未启用");
        }
        try {
            // 测试命名空间守卫：仅 ch08_ 前缀；格式校验仍由 registerUser 现有规则负责
            Assert.isTrue(gate.inTestNamespace(request.getUsername()),
                    "用户名必须使用 " + PressureTestGate.USERNAME_NAMESPACE + " 测试命名空间");

            UserDTO dto = new UserDTO();
            dto.setUserName(request.getUsername());
            dto.setPassword(request.getPassword());
            dto.setPhone(request.getPhone());

            boolean ok = userService.registerUser(dto);
            Assert.isTrue(ok, "保存失败");

            String userId = lookupBusinessUserId(request.getUsername());
            Assert.notNull(userId, "注册成功但未能核验 business userId");

            Map<String, Object> data = new LinkedHashMap<>();
            data.put("userId", userId);
            data.put("username", request.getUsername());
            log.info("压测数据入口创建用户成功，username: {}", request.getUsername());
            return WebBaseResponse.returnResultSuccess(data);
        } catch (Exception e) {
            // 错误正文只含业务原因（来自 registerUser 的既有校验文案），不含凭据
            log.info("压测数据入口创建用户失败：{}", e.getMessage());
            return WebBaseResponse.returnResultError("创建失败：" + e.getMessage());
        }
    }

    /**
     * 复用同服务已有查询核验 business userId：listUsers 按用户名 like 检索后
     * 做 userName 精确等值过滤；必须唯一命中，否则视为不可核验（不造 ID）。
     */
    private String lookupBusinessUserId(String username) {
        List<UserDTO> candidates = userService.listUsers(1, LOOKUP_LIMIT, username);
        if (candidates == null) {
            return null;
        }
        List<UserDTO> exact = candidates.stream()
                .filter(u -> username.equals(u.getUserName()))
                .toList();
        if (exact.size() != 1 || exact.get(0).getId() == null) {
            return null;
        }
        return String.valueOf(exact.get(0).getId());
    }
}
