package com.xzll.auth.controller;


import cn.hutool.core.lang.Assert;
import com.xzll.auth.domain.ResetPasswordByPhoneDTO;
import com.xzll.auth.domain.UserDTO;
import com.xzll.auth.service.TokenStoreHelper;
import com.xzll.auth.service.UserService;
import com.xzll.auth.service.VerifyCodeService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.event.KickEvent;
import com.xzll.common.utils.RedissonUtils;
import lombok.extern.slf4j.Slf4j;
import org.redisson.api.RedissonClient;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.*;

import java.util.ArrayList;
import java.util.List;

/**
 * @Author: hzz
 * @Date: 2025/1/11 11:25:12
 * @Description: 用户注册逻辑
 */
@RestController
@Slf4j
@RequestMapping("/user")
public class UserController extends BaseController {

    @Autowired
    private UserService userService;

    @Autowired
    private VerifyCodeService verifyCodeService;

    @Autowired
    private RedissonUtils redissonUtils;

    @Autowired
    private RedissonClient redissonClient;

    @Autowired
    private TokenStoreHelper tokenStoreHelper;

    /**
     * 用户注册接口
     *
     * @param user 用户信息
     * @return WebBaseResponse
     */
    @PostMapping("/register")
    public WebBaseResponse<String> register(@RequestBody @Validated UserDTO user) {
        try {
            // 校验短信验证码
            verifyCodeService.validateCode(user.getPhone(), user.getVerifyCode());

            boolean result = userService.registerUser(user);
            Assert.isTrue(result, "保存失败");
        } catch (Exception exception) {
            return WebBaseResponse.returnResultError("注册失败：" + exception.getMessage());
        }
        return WebBaseResponse.returnResultSuccess();
    }

    /**
     * 更新用户信息
     * 
     * 网关已做认证，只能更新自己的用户信息
     *
     * @param user 用户信息
     * @param userHeader 网关传递的用户信息头
     * @return WebBaseResponse
     */
    @PutMapping("/update")
    public WebBaseResponse<String> updateUser(@RequestBody @Validated UserDTO user,
                                             @RequestHeader(value = "user", required = false) String userHeader) {
        try {
            // 网关已做认证，这里只需要验证用户只能更新自己的信息
            Assert.notNull(user.getId(), "用户ID不能为空");
            
            // TODO: 从userHeader中解析用户ID，验证权限
            // 暂时允许更新，实际项目中需要解析userHeader中的用户信息
            
            boolean result = userService.updateUser(user);
            Assert.isTrue(result, "更新失败");
            
            return WebBaseResponse.returnResultSuccess("用户信息更新成功");
        } catch (Exception exception) {
            return WebBaseResponse.returnResultError("更新失败：" + exception.getMessage());
        }
    }

    /**
     * 修改用户密码
     * 
     * 网关已做认证，只能修改自己的密码
     *
     * @param userId 用户ID
     * @param oldPassword 旧密码
     * @param newPassword 新密码
     * @param userHeader 网关传递的用户信息头
     * @return WebBaseResponse
     */
    /**
     * SEC-16: 凭据迁移出 URL query（CWE-598）——body 优先、query 兜底（过渡期兼容旧客户端）。
     * 凭据改走 JSON body 后不再落入网关/Nginx access log 与代理链路。
     * 走查12项#3（IDOR 关闭）：userId 以网关注入的 X-User-Id 身份头为准——缺头拒绝、
     * 与 body 不一致拒绝；原实现「暂时允许修改」存在 body 伪造 userId 越权改密面。
     */
    @PostMapping("/change-password")
    public WebBaseResponse<String> changePassword(
            @org.springframework.web.bind.annotation.RequestBody(required = false)
            com.xzll.auth.domain.ChangePasswordRequest body,
            @RequestParam(required = false) String userId,
            @RequestParam(required = false) String oldPassword,
            @RequestParam(required = false) String newPassword,
            @RequestHeader(value = "user", required = false) String userHeader,
            @org.springframework.web.bind.annotation.RequestHeader(value = "X-User-Id", required = false)
            String gatewayUserId) {
        try {
            if (gatewayUserId == null || gatewayUserId.isBlank()) {
                return WebBaseResponse.returnResultError("缺少用户身份，无法修改密码");
            }
            // SEC-16: body 整体优先（防 body/query 字段混合注入），query 兜底（过渡兼容）
            if (body != null && body.getUserId() != null
                    && body.getOldPassword() != null && body.getNewPassword() != null) {
                userId = body.getUserId();
                oldPassword = body.getOldPassword();
                newPassword = body.getNewPassword();
            }

            Assert.notNull(userId, "用户ID不能为空");
            Assert.notNull(oldPassword, "旧密码不能为空");
            Assert.notNull(newPassword, "新密码不能为空");

            // 只能修改本人密码（网关已认证；header 与目标不一致即越权）
            if (!gatewayUserId.equals(userId)) {
                return WebBaseResponse.returnResultError("只能修改本人密码");
            }

            boolean result = userService.updatePassword(userId, oldPassword, newPassword);
            Assert.isTrue(result, "密码修改失败");

            return WebBaseResponse.returnResultSuccess("密码修改成功");
        } catch (Exception exception) {
            return WebBaseResponse.returnResultError("密码修改失败：" + exception.getMessage());
        }
    }

    /**
     * 重置用户密码（管理员功能）
     * 
     * 网关已做认证，需要管理员权限
     *
     * @param userId 用户ID
     * @param newPassword 新密码
     * @param userHeader 网关传递的用户信息头
     * @return WebBaseResponse
     */
    @PostMapping("/reset-password")
    public WebBaseResponse<String> resetPassword(@RequestParam String userId,
                                                @RequestParam String newPassword,
                                                @RequestHeader(value = "user", required = false) String userHeader) {
        try {
            // 网关已做认证，这里只需要验证管理员权限
            // TODO: 从userHeader中解析用户信息，验证管理员权限
            // 暂时允许重置，实际项目中需要解析userHeader中的用户角色
            
            Assert.notNull(userId, "用户ID不能为空");
            Assert.notNull(newPassword, "新密码不能为空");
            
            boolean result = userService.resetPassword(userId, newPassword);
            Assert.isTrue(result, "密码重置失败");
            
            log.info("管理员重置用户密码，目标用户ID: {}", userId);
            return WebBaseResponse.returnResultSuccess("密码重置成功");
        } catch (Exception exception) {
            return WebBaseResponse.returnResultError("密码重置失败：" + exception.getMessage());
        }
    }

    /**
     * 注销账号（ch7 账号管理）
     * <p>
     * 注销流程：
     * 1. 从 token 解析当前用户ID（网关注入 X-User-Id），防止越权注销他人账号
     * 2. 删除用户账号数据（复用 UserServiceImpl.deleteUser）
     * 3. 删除该用户所有设备类型的 token
     * 4. 发布全端踢线事件，通知 im-connect 关闭该用户连接
     *
     * @return 注销结果
     */
    /**
     * 忘记密码——通过手机号+短信验证码重置密码（ch7 账号管理）
     *
     * 流程与注册一致：先校验短信验证码（一次性，校验后删除），再按手机号重置密码
     *
     * @param req 入参（phone/verifyCode/newPassword）
     * @return WebBaseResponse
     */
    @PostMapping("/reset-password-by-phone")
    public WebBaseResponse<String> resetPasswordByPhone(@RequestBody ResetPasswordByPhoneDTO req) {
        try {
            verifyCodeService.validateCode(req.getPhone(), req.getVerifyCode());
            boolean result = userService.resetPasswordByPhone(req.getPhone(), req.getNewPassword());
            Assert.isTrue(result, "手机号未注册");
            return WebBaseResponse.returnResultSuccess("密码重置成功");
        } catch (Exception exception) {
            return WebBaseResponse.returnResultError("密码重置失败：" + exception.getMessage());
        }
    }

    @PostMapping("/delete")
    public WebBaseResponse<String> deleteAccount() {
        // 从token/getCurrentUserIdWithValidation 取当前用户ID（网关已解析到 X-User-Id 头）
        String userId = getCurrentUserIdWithValidation();
        if (userId == null) {
            log.warn("注销账号失败：用户未登录或token无效");
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }
        try {
            // 第一步：删除用户账号数据
            boolean deleted = userService.deleteUser(userId);
            Assert.isTrue(deleted, "注销失败：用户不存在");

            // 第二步：删除该用户所有设备类型的token
            int deletedTokens = deleteAllUserTokens(userId);

            // 第三步：发布全端踢线事件（deviceType=null），通知 im-connect 关闭该用户连接
            publishKickEvent(userId, null, "account_deleted");

            log.info("账号注销成功，userId: {}, 删除token数: {}", userId, deletedTokens);
            return WebBaseResponse.returnResultSuccess("账号注销成功");
        } catch (Exception e) {
            log.error("账号注销异常，userId: {}", userId, e);
            return WebBaseResponse.returnResultError("账号注销失败：" + e.getMessage());
        }
    }

    /**
     * 删除该用户所有设备类型的token并返回删除数量
     * <p>
     * 与 AuthController.batchLogout 的删 token 语义一致，但用一条 pattern（userId:*）
     * 一次扫描覆盖全部设备类型，也覆盖未来新增的设备类型。
     */
    private int deleteAllUserTokens(String userId) {
        try {
            List<String> keyList = tokenStoreHelper.listTokenKeys(userId, null);

            if (keyList != null) {
                if (!keyList.isEmpty()) {
                    redissonUtils.deleteKeys(keyList.toArray(new String[0]));
                    tokenStoreHelper.forgetTokenKeys(userId, keyList);
                    log.debug("注销删除用户{}的全部token，共{}个key", userId, keyList.size());
                    return keyList.size();
                }
            }
            return 0;
        } catch (Exception e) {
            log.warn("注销删除用户{}的token失败", userId, e);
            return 0;
        }
    }

    /**
     * 发布踢线事件（Redis pub/sub，ch7 登出/踢线事件机制；与 AuthController.publishKickEvent 等价实现）
     * 尽力而为：发布失败只记日志，不阻断注销主流程（账号与token已删除）
     *
     * @param userId         被踢用户ID
     * @param deviceTypeCode 设备类型code（ImTerminalType.getCode()），null 表示全端
     * @param reason         触发原因（account_deleted）
     */
    private void publishKickEvent(String userId, Integer deviceTypeCode, String reason) {
        try {
            String eventJson = KickEvent.toJson(userId, deviceTypeCode, reason);
            long subscribers = redissonUtils.publish(ImConstant.RedisKeyConstant.KICK_TOPIC, eventJson);
            log.info("踢线事件已发布，userId: {}, deviceType: {}, reason: {}, 订阅者数: {}",
                    userId, deviceTypeCode, reason, subscribers);
        } catch (Exception e) {
            log.error("发布踢线事件失败，userId: {}, deviceType: {}, reason: {}", userId, deviceTypeCode, reason, e);
        }
    }


}
