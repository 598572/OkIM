package com.xzll.business.service;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.conditions.Wrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.impl.UserProfileServiceImpl;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.UpdateUserProfileAO;
import com.xzll.common.pojo.response.UserProfileVO;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * userStatus 读写单测（user-status-sync 1.5/2.1）：
 * 1. userStatus=0 是有效值必须落库（!=null 分支，区别于 hasText 链）
 * 2. 不带 userStatus 字段 → 不更新该列
 * 3. userStatus=5 更新
 * 4. getUserProfile 返回 userStatus（BeanUtils 复制）
 * 校验方式：捕获 update 的 LambdaUpdateWrapper，断言 SQL set 片段是否含 user_status。
 */
@ExtendWith(MockitoExtension.class)
class UserProfileUserStatusTest {

    @Mock
    private ImUserMapper imUserMapper;

    @InjectMocks
    private UserProfileServiceImpl service;

    @BeforeAll
    static void initTableInfo() {
        // LambdaUpdateWrapper 需要实体元数据缓存（纯单测无 Spring/MyBatis 启动）
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImUserDO.class);
    }

    private ImUserDO user() {
        ImUserDO u = new ImUserDO();
        u.setUserId("u1");
        return u;
    }

    private String captureSqlSet() {
        ArgumentCaptor<Wrapper<ImUserDO>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(imUserMapper).update(isNull(), captor.capture());
        // MyBatis-Plus 3.5.11：getSqlSet() 返回 SQL 片段字符串（非旧版 Map）
        return ((LambdaUpdateWrapper<ImUserDO>) captor.getValue()).getSqlSet();
    }

    @Test
    void updateUserProfile_userStatusZero_persists() {
        when(imUserMapper.selectOne(any())).thenReturn(user());
        when(imUserMapper.update(isNull(), any())).thenReturn(1);

        UpdateUserProfileAO ao = new UpdateUserProfileAO();
        ao.setUserStatus(0); // 0=在线，是有效值必须落库

        service.updateUserProfile("u1", ao);

        String sqlSet = captureSqlSet();
        assertTrue(sqlSet.contains("user_status"), "userStatus=0 必须进入更新 SQL");
    }

    @Test
    void updateUserProfile_userStatusFive_updates() {
        when(imUserMapper.selectOne(any())).thenReturn(user());
        when(imUserMapper.update(isNull(), any())).thenReturn(1);

        UpdateUserProfileAO ao = new UpdateUserProfileAO();
        ao.setUserStatus(5); // 5=离线

        service.updateUserProfile("u1", ao);

        String sqlSet = captureSqlSet();
        assertTrue(sqlSet.contains("user_status"), "userStatus=5 必须进入更新 SQL");
    }

    @Test
    void updateUserProfile_userStatusMissing_keepsUnchanged() {
        when(imUserMapper.selectOne(any())).thenReturn(user());
        when(imUserMapper.update(isNull(), any())).thenReturn(1);

        UpdateUserProfileAO ao = new UpdateUserProfileAO();
        ao.setUserName("新昵称"); // 仅带昵称，不带 userStatus

        service.updateUserProfile("u1", ao);

        String sqlSet = captureSqlSet();
        assertFalse(sqlSet.contains("user_status"), "不带 userStatus 时不得更新该列");
    }

    @Test
    void getUserProfile_returnsUserStatus() {
        ImUserDO u = user();
        u.setUserStatus(4);
        when(imUserMapper.selectOne(any())).thenReturn(u);

        UserProfileVO vo = service.getUserProfileByUserId("u1");

        assertEquals(4, vo.getUserStatus(), "profile 需返回 userStatus");
    }

    // ==================== buildAvatarAccessUrl（CH7W-050 媒体 URL 根修） ====================

    @Test
    void buildAvatarAccessUrl_relativePath_becomesShortCodeFullLink() {
        org.springframework.test.util.ReflectionTestUtils.setField(service, "fileBaseUrl",
                "http://47.93.209.60:8090/im-business/api/file/");

        String url = service.buildAvatarAccessUrl("148047210496/avatar/x.jpg");

        String expected = "http://47.93.209.60:8090/im-business/api/file/s/"
                + java.util.Base64.getEncoder().encodeToString(
                        "148047210496/avatar/x.jpg".getBytes(java.nio.charset.StandardCharsets.UTF_8));
        assertEquals(expected, url, "相对路径必须转网关白名单 s/<base64> 短码完整 URL");
    }

    @Test
    void buildAvatarAccessUrl_fullUrlPassthrough_andBlankReturnsEmpty() {
        String full = "http://h/im-business/api/file/s/YWJj";
        assertEquals(full, service.buildAvatarAccessUrl(full),
                "历史完整 URL（uploadAvatar 写回的短码全链接）原样返回防二次包装");
        assertEquals("", service.buildAvatarAccessUrl(null));
        assertEquals("", service.buildAvatarAccessUrl("  "));
    }

    @Test
    void getUserProfile_headImageRelativePath_rewritesToShortCode() {
        ReflectionTestUtils.setField(service, "fileBaseUrl",
                "http://47.93.209.60:8090/im-business/api/file/");
        ImUserDO u = user();
        u.setHeadImage("148047210496/avatar/y.jpg");
        when(imUserMapper.selectOne(any())).thenReturn(u);

        UserProfileVO vo = service.getUserProfileByUserId("u1");

        assertTrue(vo.getHeadImage().contains("/api/file/s/"),
                "profile 下发头像必须是短码格式：" + vo.getHeadImage());
    }
}
