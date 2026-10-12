package com.xzll.social.service.impl;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.social.entity.mysql.SocialGreeting;
import com.xzll.social.mapper.ImUserMapper;
import com.xzll.social.mapper.SocialGreetingMapper;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.when;

/**
 * PP-071：招呼列表发送者身份恒空白。
 *
 * 原实现 `getReceivedGreetings` / `getSentGreetings` 直接返回裸 `SocialGreeting` 实体
 * （只有 id/fromUserId/toUserId/content/status/createdAt），客户端读 `nickname`/`avatar`
 * 恒为空串 → 用户只看到一句招呼内容，**不知道是谁打的**，接受/拒绝只能盲选。
 *
 * 本组用例钉住：收到的填发送者、发出的填接收者、无全称回退登录名、查不到不抛异常。
 */
@ExtendWith(MockitoExtension.class)
class GreetingServiceImplProfileTest {

    @Mock
    private SocialGreetingMapper socialGreetingMapper;

    @Mock
    private ImUserMapper imUserMapper;

    @InjectMocks
    private GreetingServiceImpl greetingService;

    @BeforeAll
    static void initMybatisPlusTableInfo() {
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), SocialGreeting.class);
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), ImUserDO.class);
    }

    private static SocialGreeting greeting(long from, long to) {
        SocialGreeting g = new SocialGreeting();
        g.setFromUserId(from);
        g.setToUserId(to);
        g.setContent("你好呀");
        g.setStatus(0);
        return g;
    }

    private static ImUserDO user(String userId, String fullName, String userName, String headImage) {
        ImUserDO u = new ImUserDO();
        u.setUserId(userId);
        u.setUserFullName(fullName);
        u.setUserName(userName);
        u.setHeadImage(headImage);
        return u;
    }

    @SuppressWarnings("unchecked")
    private void stubGreetingPage(SocialGreeting... records) {
        Page<SocialGreeting> page = new Page<>(1, 20);
        page.setRecords(List.of(records));
        when(socialGreetingMapper.selectPage(any(), any())).thenReturn(page);
    }

    @Test
    void 收到的招呼_填充发送者昵称与头像() {
        stubGreetingPage(greeting(100L, 200L));
        when(imUserMapper.selectList(any())).thenReturn(
                List.of(user("100", "张三丰", "zhangsan", "http://x/a.png")));

        List<SocialGreeting> result = greetingService.getReceivedGreetings("200", 1, 20);

        assertEquals(1, result.size());
        assertEquals("张三丰", result.get(0).getNickname(), "收到的招呼要显示是谁打的");
        assertEquals("http://x/a.png", result.get(0).getAvatar());
    }

    @Test
    void 发出的招呼_填充接收者昵称与头像() {
        stubGreetingPage(greeting(200L, 100L));
        when(imUserMapper.selectList(any())).thenReturn(
                List.of(user("100", "李四", "lisi", "http://x/b.png")));

        List<SocialGreeting> result = greetingService.getSentGreetings("200", 1, 20);

        assertEquals(1, result.size());
        assertEquals("李四", result.get(0).getNickname(), "发出的招呼要显示打给谁");
        assertEquals("http://x/b.png", result.get(0).getAvatar());
    }

    @Test
    void 无全称时_回退登录名() {
        stubGreetingPage(greeting(100L, 200L));
        when(imUserMapper.selectList(any())).thenReturn(
                List.of(user("100", null, "zhangsan", null)));

        List<SocialGreeting> result = greetingService.getReceivedGreetings("200", 1, 20);

        assertEquals("zhangsan", result.get(0).getNickname());
        assertNull(result.get(0).getAvatar(), "头像为空就留空，由客户端占位兜底");
    }

    @Test
    void 查不到用户_不抛异常且不填充() {
        stubGreetingPage(greeting(999L, 200L));
        when(imUserMapper.selectList(any())).thenReturn(List.of());

        List<SocialGreeting> result = assertDoesNotThrow(
                () -> greetingService.getReceivedGreetings("200", 1, 20));

        assertEquals(1, result.size());
        assertNull(result.get(0).getNickname());
    }

    @Test
    void 空列表_不查用户表() {
        stubGreetingPage();

        List<SocialGreeting> result = greetingService.getReceivedGreetings("200", 1, 20);

        assertEquals(0, result.size());
    }
}
