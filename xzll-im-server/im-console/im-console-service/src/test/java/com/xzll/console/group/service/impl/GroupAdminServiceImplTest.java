package com.xzll.console.group.service.impl;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.common.utils.RedissonUtils;
import com.xzll.console.annotation.OperationLog;
import com.xzll.console.entity.ImUserDO;
import com.xzll.console.group.controller.GroupAdminController;
import com.xzll.console.group.entity.ImGroupDO;
import com.xzll.console.group.entity.ImGroupMemberDO;
import com.xzll.console.group.mapper.ImGroupMapper;
import com.xzll.console.group.mapper.ImGroupMemberMapper;
import com.xzll.console.group.vo.GroupMemberVO;
import com.xzll.console.group.vo.GroupVO;
import com.xzll.console.mapper.ImUserMapper;
import com.xzll.console.service.OperationLogService;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.transaction.annotation.Transactional;

import java.lang.reflect.Method;
import java.util.Date;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * @Author: hzz
 * @Date: 2026/08/31
 * @Description: 群管理服务单元测试（纯函数 + Mockito mock mapper，无 Spring 上下文）
 */
@ExtendWith(MockitoExtension.class)
class GroupAdminServiceImplTest {

    @Mock
    private ImGroupMapper imGroupMapper;

    @Mock
    private ImGroupMemberMapper imGroupMemberMapper;

    @Mock
    private ImUserMapper imUserMapper;

    @Mock
    private RedissonUtils redissonUtils;

    @Mock
    private OperationLogService operationLogService;

    @InjectMocks
    private GroupAdminServiceImpl groupAdminService;

    /**
     * 纯 JUnit 环境没有 MyBatis 运行时，LambdaWrapper 的 select/set 需要 TableInfo 元数据，
     * 这里手动初始化实体表信息（MP 官方纯单测做法）
     */
    @BeforeAll
    static void initMybatisPlusTableInfo() {
        MapperBuilderAssistant assistant = new MapperBuilderAssistant(new MybatisConfiguration(), "");
        TableInfoHelper.initTableInfo(assistant, ImGroupDO.class);
        TableInfoHelper.initTableInfo(assistant, ImGroupMemberDO.class);
        TableInfoHelper.initTableInfo(assistant, ImUserDO.class);
    }

    // ==================== 纯函数：状态描述映射 ====================

    @Test
    void statusDesc_正常群映射正常() {
        assertEquals("正常", GroupAdminServiceImpl.statusDesc(1));
    }

    @Test
    void statusDesc_已解散群映射已解散() {
        assertEquals("已解散", GroupAdminServiceImpl.statusDesc(2));
    }

    @Test
    void statusDesc_未知值映射未知() {
        assertEquals("未知", GroupAdminServiceImpl.statusDesc(0));
        assertEquals("未知", GroupAdminServiceImpl.statusDesc(9));
        assertEquals("未知", GroupAdminServiceImpl.statusDesc(null));
    }

    // ==================== 纯函数：成员角色描述映射 ====================

    @Test
    void memberRoleDesc_三种角色映射正确() {
        assertEquals("群主", GroupAdminServiceImpl.memberRoleDesc(1));
        assertEquals("管理员", GroupAdminServiceImpl.memberRoleDesc(2));
        assertEquals("普通", GroupAdminServiceImpl.memberRoleDesc(3));
    }

    @Test
    void memberRoleDesc_未知值映射未知() {
        assertEquals("未知", GroupAdminServiceImpl.memberRoleDesc(0));
        assertEquals("未知", GroupAdminServiceImpl.memberRoleDesc(null));
    }

    // ==================== 纯函数：缓存 key 拼装 ====================

    @Test
    void buildCacheKeys_前缀拼装正确() {
        assertEquals("user:groups:u1", GroupAdminServiceImpl.buildUserGroupsKey("u1"));
        assertEquals("group:members:g1", GroupAdminServiceImpl.buildGroupMembersKey("g1"));
        assertEquals("group:info:g1", GroupAdminServiceImpl.buildGroupInfoKey("g1"));
    }

    // ==================== 解散群：成功路径 ====================

    @Test
    void dissolveGroup_事务三写加缓存清理加操作日志() throws NoSuchMethodException {
        // 群信息（status=1 正常）
        ImGroupDO group = new ImGroupDO();
        group.setGroupId("g1");
        group.setOwnerId("u1");
        group.setStatus(1);
        group.setCurrentCount(2);
        when(imGroupMapper.selectOne(any())).thenReturn(group);

        // 活跃成员 u1/u2
        ImGroupMemberDO m1 = new ImGroupMemberDO();
        m1.setGroupId("g1");
        m1.setUserId("u1");
        m1.setStatus(1);
        ImGroupMemberDO m2 = new ImGroupMemberDO();
        m2.setGroupId("g1");
        m2.setUserId("u2");
        m2.setStatus(1);
        when(imGroupMemberMapper.selectList(any())).thenReturn(List.of(m1, m2));

        groupAdminService.dissolveGroup("g1", "违规内容", "admin1");

        // 事务三写①：群状态置 2
        ArgumentCaptor<ImGroupDO> groupCaptor = ArgumentCaptor.forClass(ImGroupDO.class);
        verify(imGroupMapper, times(2)).updateById(groupCaptor.capture());
        assertEquals(2, groupCaptor.getAllValues().get(0).getStatus());

        // 事务三写②：成员状态 1→3 批量更新
        verify(imGroupMemberMapper, times(1)).update(any(), any());

        // 事务三写③：成员数清零
        assertEquals(0, groupCaptor.getAllValues().get(1).getCurrentCount());

        // 缓存清理：遍历活跃成员删 user:groups: 前缀 key
        verify(redissonUtils, times(1)).deleteString("user:groups:u1");
        verify(redissonUtils, times(1)).deleteString("user:groups:u2");
        // 删群成员列表/群信息 key
        verify(redissonUtils, times(1)).deleteString("group:members:g1");
        verify(redissonUtils, times(1)).deleteString("group:info:g1");

        // 审计由 Controller 切面读取认证后的请求上下文，Service 不再写死来源 IP
        verify(operationLogService, never()).recordLog(
                any(), any(), any(), any(), any(), any(), any(), any(), any());
        Method controllerMethod = GroupAdminController.class.getMethod(
                "dissolveGroup", String.class, String.class, String.class);
        OperationLog operationLog = controllerMethod.getAnnotation(OperationLog.class);
        assertNotNull(operationLog, "群解散必须由请求切面记录真实来源 IP 和认证管理员");
        assertEquals("GROUP_DISSOLVE", operationLog.operationType());

        // 事务注解在方法上
        Method method = GroupAdminServiceImpl.class.getMethod("dissolveGroup", String.class, String.class, String.class);
        assertNotNull(method.getAnnotation(Transactional.class), "dissolveGroup 必须带 @Transactional");
    }

    // ==================== 解散群：异常分支 ====================

    @Test
    void dissolveGroup_群不存在抛异常() {
        when(imGroupMapper.selectOne(any())).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> groupAdminService.dissolveGroup("g1", "reason", "admin1"));
        assertEquals("群不存在或已解散", ex.getMessage());

        // 不落任何写操作
        verify(imGroupMapper, never()).updateById(any());
        verify(imGroupMemberMapper, never()).update(any(), any());
        verify(redissonUtils, never()).deleteString(any());
    }

    @Test
    void dissolveGroup_群已解散抛异常() {
        // 查询条件带 status=1，已解散群查不到
        when(imGroupMapper.selectOne(any())).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> groupAdminService.dissolveGroup("g1", "reason", "admin1"));
        assertEquals("群不存在或已解散", ex.getMessage());

        verify(imGroupMemberMapper, never()).update(any(), any());
        verify(redissonUtils, never()).deleteString(any());
    }

    @Test
    void dissolveGroup_缓存清理失败异常上抛以回滚事务() throws NoSuchMethodException {
        // 正常群 + 一个活跃成员
        ImGroupDO group = new ImGroupDO();
        group.setGroupId("g1");
        group.setOwnerId("u1");
        group.setStatus(1);
        group.setCurrentCount(1);
        when(imGroupMapper.selectOne(any())).thenReturn(group);
        ImGroupMemberDO m1 = new ImGroupMemberDO();
        m1.setGroupId("g1");
        m1.setUserId("u1");
        m1.setStatus(1);
        when(imGroupMemberMapper.selectList(any())).thenReturn(List.of(m1));

        // Redis 不可用：缓存删除抛异常
        when(redissonUtils.deleteString(any()))
                .thenThrow(new RuntimeException("redis connection refused"));

        // 异常必须向上抛出（服务层不得吞掉），配合 @Transactional 触发三处写入回滚
        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> groupAdminService.dissolveGroup("g1", "reason", "admin1"));
        assertEquals("redis connection refused", ex.getMessage());

        // 回滚语义由事务注解保证：rollbackFor 覆盖 Exception，缓存失败不会让解散提交
        Method method = GroupAdminServiceImpl.class.getMethod(
                "dissolveGroup", String.class, String.class, String.class);
        Transactional transactional = method.getAnnotation(Transactional.class);
        assertNotNull(transactional, "dissolveGroup 必须带 @Transactional");
        assertArrayEquals(new Class[]{Exception.class}, transactional.rollbackFor(),
                "缓存清理失败（RuntimeException）必须触发回滚");
    }

    // ==================== 群列表分页 ====================

    @Test
    void pageGroups_联查群主信息并映射状态描述() {
        ImGroupDO g1 = new ImGroupDO();
        g1.setGroupId("g1");
        g1.setGroupName("群一");
        g1.setOwnerId("u1");
        g1.setStatus(1);
        g1.setCreateTime(new Date());
        ImGroupDO g2 = new ImGroupDO();
        g2.setGroupId("g2");
        g2.setGroupName("群二");
        g2.setOwnerId("u2");
        g2.setStatus(2);

        Page<ImGroupDO> result = new Page<>(1, 10);
        result.setTotal(2);
        result.setRecords(List.of(g1, g2));

        ImUserDO u1 = new ImUserDO();
        u1.setUserId("u1");
        u1.setUserFullName("群主一");
        u1.setHeadImage("img1");
        ImUserDO u2 = new ImUserDO();
        u2.setUserId("u2");
        u2.setUserFullName("群主二");
        u2.setHeadImage("img2");

        when(imGroupMapper.selectPage(any(), any())).thenReturn(result);
        when(imUserMapper.selectList(any())).thenReturn(List.of(u1, u2));

        Page<GroupVO> voPage = groupAdminService.pageGroups(1, 10, "群", 1);

        assertEquals(2, voPage.getRecords().size());
        assertEquals(2L, voPage.getTotal());

        GroupVO vo1 = voPage.getRecords().get(0);
        assertEquals("g1", vo1.getGroupId());
        assertEquals("群主一", vo1.getOwnerName());
        assertEquals("img1", vo1.getOwnerAvatar());
        assertEquals("正常", vo1.getStatusDesc());

        GroupVO vo2 = voPage.getRecords().get(1);
        assertEquals("已解散", vo2.getStatusDesc());
    }

    // ==================== 群详情 ====================

    @Test
    void getGroupDetail_群不存在返回null() {
        when(imGroupMapper.selectOne(any())).thenReturn(null);
        assertNull(groupAdminService.getGroupDetail("g1"));
    }

    @Test
    void getGroupDetail_联查群主信息() {
        ImGroupDO group = new ImGroupDO();
        group.setGroupId("g1");
        group.setOwnerId("u1");
        group.setStatus(1);

        ImUserDO owner = new ImUserDO();
        owner.setUserId("u1");
        owner.setUserFullName("群主一");
        owner.setHeadImage("img1");

        when(imGroupMapper.selectOne(any())).thenReturn(group);
        when(imUserMapper.selectList(any())).thenReturn(List.of(owner));

        GroupVO vo = groupAdminService.getGroupDetail("g1");

        assertNotNull(vo);
        assertEquals("g1", vo.getGroupId());
        assertEquals("群主一", vo.getOwnerName());
        assertEquals("img1", vo.getOwnerAvatar());
        assertEquals("正常", vo.getStatusDesc());
    }

    // ==================== 群成员分页 ====================

    @Test
    void pageGroupMembers_只查有效成员并联查用户信息() {
        ImGroupMemberDO m1 = new ImGroupMemberDO();
        m1.setGroupId("g1");
        m1.setUserId("u1");
        m1.setMemberRole(1);
        m1.setMuteFlag(0);
        m1.setNickname("群昵称一");
        m1.setJoinTime(1700000000000L);
        m1.setStatus(1);
        ImGroupMemberDO m2 = new ImGroupMemberDO();
        m2.setGroupId("g1");
        m2.setUserId("u2");
        m2.setMemberRole(3);
        m2.setMuteFlag(1);
        m2.setJoinTime(1700000001000L);
        m2.setStatus(1);

        Page<ImGroupMemberDO> result = new Page<>(1, 10);
        result.setTotal(2);
        result.setRecords(List.of(m1, m2));

        ImUserDO u1 = new ImUserDO();
        u1.setUserId("u1");
        u1.setUserName("zhangsan");
        u1.setUserFullName("张三");
        u1.setHeadImage("img1");
        ImUserDO u2 = new ImUserDO();
        u2.setUserId("u2");
        u2.setUserName("lisi");
        u2.setUserFullName("李四");
        u2.setHeadImage("img2");

        when(imGroupMemberMapper.selectPage(any(), any())).thenReturn(result);
        when(imUserMapper.selectList(any())).thenReturn(List.of(u1, u2));

        Page<GroupMemberVO> voPage = groupAdminService.pageGroupMembers("g1", 1, 10);

        assertEquals(2, voPage.getRecords().size());

        GroupMemberVO vo1 = voPage.getRecords().get(0);
        assertEquals("u1", vo1.getUserId());
        assertEquals("zhangsan", vo1.getUserName());
        assertEquals("张三", vo1.getUserFullName());
        assertEquals("img1", vo1.getHeadImage());
        assertEquals("群主", vo1.getMemberRoleDesc());
        assertEquals("群昵称一", vo1.getNickname());
        assertEquals(1700000000000L, vo1.getJoinTime());

        GroupMemberVO vo2 = voPage.getRecords().get(1);
        assertEquals("普通", vo2.getMemberRoleDesc());
        assertEquals("李四", vo2.getUserFullName());
    }
}
