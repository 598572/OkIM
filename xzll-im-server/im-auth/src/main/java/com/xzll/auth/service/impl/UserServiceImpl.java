package com.xzll.auth.service.impl;

import cn.hutool.core.collection.CollUtil;

import cn.hutool.core.lang.Assert;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.google.common.collect.Lists;
import com.xzll.auth.constant.AuthConstant;
import com.xzll.auth.constant.MessageConstant;
import com.xzll.auth.domain.SecurityUser;
import com.xzll.auth.domain.UserDTO;
import com.xzll.auth.mapper.ImUserMapper;
import com.xzll.auth.service.UserService;
import com.xzll.common.constant.answercode.AnswerCode;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.util.msgId.SnowflakeIdService;
import lombok.extern.slf4j.Slf4j;
import org.apache.commons.lang3.StringUtils;
import org.springframework.beans.BeanUtils;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.security.authentication.AccountExpiredException;
import org.springframework.security.authentication.CredentialsExpiredException;
import org.springframework.security.authentication.DisabledException;
import org.springframework.security.authentication.LockedException;
import org.springframework.security.core.userdetails.UserDetails;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.security.core.userdetails.UsernameNotFoundException;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import jakarta.annotation.Resource;
import java.time.LocalDateTime;
import java.util.List;
import java.util.regex.Pattern;


/**
 * @Author: hzz
 * @Date: 2024/6/10 11:05:14
 * @Description: 用户管理业务类
 */
@Slf4j
@Service
public class UserServiceImpl implements UserDetailsService, UserService {

    private List<UserDTO> userList;
    @Resource
    private PasswordEncoder passwordEncoder;

    @Autowired
    private ImUserMapper imUserMapper;
    
    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private com.xzll.auth.mapper.ImAdminUserMapper imAdminUserMapper;
    @org.springframework.beans.factory.annotation.Autowired(required = false)
    private com.xzll.auth.mapper.ImEnterpriseAdminMapper imEnterpriseAdminMapper;

    // 用户名正则表达式：4-20位字母数字下划线
    private static final Pattern USERNAME_PATTERN = Pattern.compile("^[a-zA-Z0-9_]{" + AuthConstant.USERNAME_MIN_LENGTH + "," + AuthConstant.USERNAME_MAX_LENGTH + "}$");
    // 密码正则表达式：至少8位，包含字母和数字
    private static final Pattern PASSWORD_PATTERN = Pattern.compile("^(?=.*[A-Za-z])(?=.*\\d)[A-Za-z\\d@$!%*?&]{" + AuthConstant.PASSWORD_MIN_LENGTH + ",}$");
    // 手机号正则表达式：11位数字，1开头
    private static final Pattern PHONE_PATTERN = Pattern.compile("^1[3-9]\\d{9}$");

    @Override
    public UserDetails loadUserByUsername(String username) throws UsernameNotFoundException {
        log.debug("加载用户信息入参:{}", username);
        
        // 参数验证
        if (StringUtils.isBlank(username)) {
            log.error("用户名为空");
            throw new UsernameNotFoundException("用户名不能为空");
        }
        
        long __q0 = System.nanoTime();
        ImUserDO imUser = imUserMapper.selectOne(new QueryWrapper<ImUserDO>().eq("user_name", username));
        long __q1 = System.nanoTime();
        // v71 埋点：定位 authenticate 阶段 2s 耗时的构成（DB 查询 vs 其他）
        log.info("登录DB查询耗时: {}ms, user={}", (__q1 - __q0) / 1_000_000, username);
        // 如果没有找到用户，抛出异常
        if (imUser == null) {
            log.warn("用户不存在，用户名: {}", username);
            throw new UsernameNotFoundException(MessageConstant.USERNAME_NOT_EXIST);
        }
        
        // 数据完整性验证
        if (StringUtils.isBlank(imUser.getUserId())) {
            log.error("用户ID为空，用户名: {}", username);
            throw new RuntimeException("用户数据异常：用户ID为空");
        }
        
        if (StringUtils.isBlank(imUser.getPassword())) {
            log.error("用户密码为空，用户名: {}", username);
            throw new RuntimeException("用户数据异常：密码为空");
        }
        
        UserDTO userDTO = new UserDTO();
        try {
            // 设置用户ID - 这是关键修复
            userDTO.setId(Long.parseLong(imUser.getUserId()));
        } catch (NumberFormatException e) {
            log.error("用户ID格式错误，userId: {}, 用户名: {}", imUser.getUserId(), username);
            throw new RuntimeException("用户数据异常：用户ID格式错误");
        }
        
        userDTO.setUserName(imUser.getUserName());
        userDTO.setPassword(imUser.getPassword());
        userDTO.setStatus(AuthConstant.DEFAULT_USER_STATUS);
        // SEC-22: 角色按 im_admin_user 表判定（CWE-269 修复）——不再无条件 ADMIN。
        // 关键语义：JWT authorities 经网关 JwtGrantedAuthoritiesConverter 加一次 ROLE_ 前缀，
        // 资源表 roles 经 AuthorizationManager 再加一次 ROLE_ 前缀——两侧前缀相互抵消，
        // 因此 auth 写入值必须与资源表 DB 值逐字相等（无前缀："ADMIN"/"USER"）。
        // admin 表查询异常 fail-closed 降为 USER（不因 DB 故障提权）。
        // 书稿 9.3.3: 角色集合化——白名单逐表追加，互不影响：
        //   im_admin_user -> ADMIN（平台运维）；im_enterprise_admin -> ENTERPRISE_ADMIN（企业成员管理）。
        //   两表皆不在 -> USER。查询异常 fail-closed 不提权（沿用 SEC-22 语义）。
        java.util.List<String> roles = new java.util.ArrayList<>();
        if (isAdminUser(imUser.getUserId())) {
            roles.add(AuthConstant.ADMIN_ROLE);
        }
        if (isEnterpriseAdminUser(imUser.getUserId())) {
            roles.add(AuthConstant.ENTERPRISE_ADMIN_ROLE);
        }
        if (roles.isEmpty()) {
            roles.add(AuthConstant.DEFAULT_USER_ROLE);
        }
        userDTO.setRoles(roles);
        
        SecurityUser securityUser = new SecurityUser(userDTO);
        
        // 用户状态验证
        if (!securityUser.isEnabled()) {
            log.warn("用户账户已禁用，用户名: {}", username);
            throw new DisabledException(MessageConstant.ACCOUNT_DISABLED);
        } else if (!securityUser.isAccountNonLocked()) {
            log.warn("用户账户已锁定，用户名: {}", username);
            throw new LockedException(MessageConstant.ACCOUNT_LOCKED);
        } else if (!securityUser.isAccountNonExpired()) {
            log.warn("用户账户已过期，用户名: {}", username);
            throw new AccountExpiredException(MessageConstant.ACCOUNT_EXPIRED);
        } else if (!securityUser.isCredentialsNonExpired()) {
            log.warn("用户凭证已过期，用户名: {}", username);
            throw new CredentialsExpiredException(MessageConstant.CREDENTIALS_EXPIRED);
        }
        
        log.debug("用户信息加载成功，用户名: {}, 用户ID: {}", username, userDTO.getId());
        return securityUser;
    }

    /**
     * SEC-22: 判定用户是否为管理员（im_admin_user 表，user_id PK）。
     * 查询异常/不在表 → false（fail-closed，不因故障提权）。
     */
    private boolean isAdminUser(String userId) {
        try {
            return imAdminUserMapper.selectById(userId) != null;
        } catch (Exception e) {
            log.error("【SEC-22】admin 表查询失败，按普通用户处理（fail-closed） - userId: {}", userId, e);
            return false;
        }
    }

    /**
     * 书稿 9.3.3: 判定用户是否为企业管理员（im_enterprise_admin 表，user_id PK）。
     * 查询异常/不在表 -> false（fail-closed，不因故障提权）。
     */
    private boolean isEnterpriseAdminUser(String userId) {
        try {
            return imEnterpriseAdminMapper.selectById(userId) != null;
        } catch (Exception e) {
            log.error("【9.3.3】enterprise_admin 表查询失败，按普通用户处理（fail-closed） - userId: {}", userId, e);
            return false;
        }
    }


    /**
     * 用户注册
     *
     * @param userDTO
     * @return
     */
    @Override
    @Transactional(rollbackFor = Exception.class)
    public boolean registerUser(UserDTO userDTO) {
        try {
            // 1. 验证用户输入
            validateUserInput(userDTO);

            // 2. 验证用户名是否已存在
            Assert.isTrue(!checkUserNameExists(userDTO.getUserName()), AnswerCode.USER_EXIST.getMessage());

            // 3. 验证手机号是否已注册
            Assert.isTrue(!checkPhoneExists(userDTO.getPhone()), "该手机号已注册");

            // 4. 创建新用户并加密密码
            ImUserDO user = createUserFromDTO(userDTO);
            
            // 5. 保存用户
            int row = imUserMapper.insert(user);
            // 脱敏（pressure-test-data-api-v1）：不整对象序列化——旧实现这里 JSON 落全部字段，
            // 含 BCrypt hash 与手机号；只记行数与业务 userId。
            log.info("注册用户成功，row:{}, userId:{}", row, user.getUserId());
            return row == 1;
        } catch (Exception e) {
            // 脱敏：旧实现这里 JSON 落整个 userDTO（明文密码+验证码）；只记用户名。
            log.error("用户注册失败，username:{}", userDTO == null ? null : userDTO.getUserName(), e);
            throw e;
        }
    }
    
    /**
     * 验证用户输入
     */
    private void validateUserInput(UserDTO userDTO) {
        // 验证手机号
        Assert.isTrue(StringUtils.isNotBlank(userDTO.getPhone()), "手机号不能为空");
        Assert.isTrue(PHONE_PATTERN.matcher(userDTO.getPhone()).matches(),
            "手机号格式不正确");

        // 验证用户名
        Assert.isTrue(StringUtils.isNotBlank(userDTO.getUserName()), "用户名不能为空");
        Assert.isTrue(USERNAME_PATTERN.matcher(userDTO.getUserName()).matches(),
            "用户名格式不正确，应为4-20位字母数字下划线");

        // 验证密码
        Assert.isTrue(StringUtils.isNotBlank(userDTO.getPassword()), "密码不能为空");
        Assert.isTrue(PASSWORD_PATTERN.matcher(userDTO.getPassword()).matches(),
            "密码格式不正确，至少8位，包含字母和数字");
    }
    
    /**
     * 从DTO创建用户实体
     */
    private ImUserDO createUserFromDTO(UserDTO userDTO) {
        ImUserDO user = new ImUserDO();
        BeanUtils.copyProperties(userDTO, user);

        // 生成用户ID - 使用压缩雪花算法（10-12位数字，比原版减少约40%）
        user.setUserId(snowflakeIdService.generateCompactUserId());
        
        // 加密密码
        user.setPassword(passwordEncoder.encode(userDTO.getPassword()));
        
        // 设置时间
        LocalDateTime now = LocalDateTime.now();
        user.setRegisterTime(now);
        user.setLastLoginTime(now);
        user.setCreateTime(now);
        user.setUpdateTime(now);
        
        // 设置默认值
        if (user.getSex() == null) {
            user.setSex(AuthConstant.DEFAULT_SEX); // 未知性别
        }
        if (user.getRegisterTerminalType() == null) {
            user.setRegisterTerminalType(AuthConstant.DEFAULT_REGISTER_TERMINAL_TYPE); // 默认web端
        }
        
        return user;
    }

    /**
     * 检查用户名是否已存在,存在返回true 不存在返回false
     */
    protected boolean checkUserNameExists(String username) {
        LambdaQueryWrapper<ImUserDO> queryWrapper = new LambdaQueryWrapper<>();
        queryWrapper.eq(ImUserDO::getUserName, username);
        return imUserMapper.exists(queryWrapper);
    }

    /**
     * 检查手机号是否已注册，已注册返回true
     */
    protected boolean checkPhoneExists(String phone) {
        if (StringUtils.isBlank(phone)) {
            return false;
        }
        LambdaQueryWrapper<ImUserDO> queryWrapper = new LambdaQueryWrapper<>();
        queryWrapper.eq(ImUserDO::getPhone, phone);
        return imUserMapper.exists(queryWrapper);
    }

    /**
     * 根据用户ID获取用户信息
     *
     * @param userId 用户ID
     * @return UserDTO
     */
    @Override
    public UserDTO getUserById(String userId) {
        ImUserDO imUser = imUserMapper.selectById(userId);
        if (imUser == null) {
            return null;
        }
        return convertToUserDTO(imUser);
    }

    /**
     * 更新用户信息
     *
     * @param userDTO 用户信息
     * @return 是否更新成功
     */
    @Override
    public boolean updateUser(UserDTO userDTO) {
        Assert.notNull(userDTO.getId(), AnswerCode.PARAMETER_ERROR.getMessage());
        
        ImUserDO imUser = imUserMapper.selectById(userDTO.getId());
        if (imUser == null) {
            return false;
        }

        ImUserDO updateUser = new ImUserDO();
        updateUser.setUserId(imUser.getUserId());
        if (StringUtils.isNotBlank(userDTO.getUserName())) {
            updateUser.setUserName(userDTO.getUserName());
        }
        if (StringUtils.isNotBlank(userDTO.getPassword())) {
            updateUser.setPassword(passwordEncoder.encode(userDTO.getPassword()));
        }
        updateUser.setUpdateTime(LocalDateTime.now());
        
        int row = imUserMapper.updateById(updateUser);
        return row == 1;
    }

    /**
     * 删除用户
     *
     * @param userId 用户ID
     * @return 是否删除成功
     */
    @Override
    public boolean deleteUser(String userId) {
        Assert.notNull(userId, AnswerCode.PARAMETER_ERROR.getMessage());
        int row = imUserMapper.deleteById(userId);
        return row == 1;
    }

    /**
     * 分页查询用户列表
     *
     * @param pageNum 页码
     * @param pageSize 每页大小
     * @param username 用户名（可选）
     * @return 用户列表
     */
    @Override
    public List<UserDTO> listUsers(Integer pageNum, Integer pageSize, String username) {
        LambdaQueryWrapper<ImUserDO> queryWrapper = new LambdaQueryWrapper<>();
        if (StringUtils.isNotBlank(username)) {
            queryWrapper.like(ImUserDO::getUserName, username);
        }
        queryWrapper.orderByDesc(ImUserDO::getCreateTime);
        
        List<ImUserDO> userList = imUserMapper.selectList(queryWrapper);
        return userList.stream()
                .map(this::convertToUserDTO)
                .collect(java.util.stream.Collectors.toList());
    }

    /**
     * 修改用户密码
     *
     * @param userId 用户ID
     * @param oldPassword 旧密码
     * @param newPassword 新密码
     * @return 是否修改成功
     */
    @Override
    public boolean updatePassword(String userId, String oldPassword, String newPassword) {
        Assert.isTrue(StringUtils.isNotBlank(oldPassword) && StringUtils.isNotBlank(newPassword),
            AnswerCode.PARAMETER_ERROR.getMessage());

        // 走查12项#3 第二层存量 bug：userId 是业务标识（im_user.user_id 列），
        // 表主键是自增 id——selectById 按主键查业务 id 恒 0 行 → 恒「密码修改失败」。
        // 登录链路同款按 user_id 查询（本类 :445 按 phone 同模式）。
        ImUserDO user = imUserMapper.selectOne(new LambdaQueryWrapper<ImUserDO>()
                .eq(ImUserDO::getUserId, userId).last("LIMIT 1"));
        if (user == null) {
            return false;
        }

        // 验证旧密码
        if (!passwordEncoder.matches(oldPassword, user.getPassword())) {
            throw new RuntimeException("旧密码不正确");
        }

        // 更新新密码（updateById 走主键 id，不是业务 userId）
        ImUserDO updateUser = new ImUserDO();
        updateUser.setId(user.getId());
        updateUser.setPassword(passwordEncoder.encode(newPassword));
        updateUser.setUpdateTime(LocalDateTime.now());

        int row = imUserMapper.updateById(updateUser);
        return row == 1;
    }

    /**
     * 重置用户密码（管理员功能）
     *
     * @param userId 用户ID
     * @param newPassword 新密码
     * @return 是否重置成功
     */
    @Override
    public boolean resetPassword(String userId, String newPassword) {
        Assert.isTrue(StringUtils.isNotBlank(newPassword), AnswerCode.PARAMETER_ERROR.getMessage());

        // 走查12项#3 同根因：按业务 userId 列查询（selectById 查主键恒 0 行）
        ImUserDO user = imUserMapper.selectOne(new LambdaQueryWrapper<ImUserDO>()
                .eq(ImUserDO::getUserId, userId).last("LIMIT 1"));
        if (user == null) {
            return false;
        }

        // 验证新密码格式
        if (!PASSWORD_PATTERN.matcher(newPassword).matches()) {
            throw new RuntimeException("密码格式不正确，至少8位，包含字母和数字");
        }

        // 更新新密码（updateById 走主键 id）
        ImUserDO updateUser = new ImUserDO();
        updateUser.setId(user.getId());
        updateUser.setPassword(passwordEncoder.encode(newPassword));
        updateUser.setUpdateTime(LocalDateTime.now());

        int row = imUserMapper.updateById(updateUser);
        log.info("管理员重置用户密码成功，用户ID: {}", userId);
        return row == 1;
    }

    /**
     * 忘记密码——通过手机号重置密码（验证码由调用方先校验）
     *
     * @param phone 手机号
     * @param newPassword 新密码
     * @return 是否重置成功（手机号未注册返回false）
     */
    @Override
    public boolean resetPasswordByPhone(String phone, String newPassword) {
        Assert.isTrue(StringUtils.isNotBlank(phone), "手机号不能为空");
        Assert.isTrue(PHONE_PATTERN.matcher(phone).matches(), "手机号格式不正确");

        ImUserDO user = imUserMapper.selectOne(
                new LambdaQueryWrapper<ImUserDO>().eq(ImUserDO::getPhone, phone));
        if (user == null) {
            return false;
        }
        boolean result = resetPassword(user.getUserId(), newPassword);
        if (result) {
            log.info("忘记密码重置成功，手机号已验证，用户ID: {}", user.getUserId());
        }
        return result;
    }

    /**
     * 将 ImUserDO 转换为 UserDTO
     */
    private UserDTO convertToUserDTO(ImUserDO imUser) {
        if (imUser == null) {
            return null;
        }
        UserDTO userDTO = new UserDTO();
        userDTO.setId(Long.parseLong(imUser.getUserId()));
        userDTO.setUserName(imUser.getUserName());
        userDTO.setPassword(imUser.getPassword());
        userDTO.setStatus(1);
        userDTO.setRoles(Lists.newArrayList());
        return userDTO;
    }

}
