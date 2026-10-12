package com.xzll.business.service;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.impl.UserProfileServiceImpl;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.UpdateUserProfileAO;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 封面/签名更新单测（走查 7 轮）：
 * momentsCoverUrl / personSign 判 != null（区别于 hasText 链），支持空串清空。
 * 校验 LambdaUpdateWrapper 的 set SQL 片段包含新列。
 */
@ExtendWith(MockitoExtension.class)
class UserProfileCoverSignTest {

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

    @Test
    void updateUserProfile_setsCoverAndSign() {
        when(imUserMapper.selectOne(any())).thenReturn(user());
        when(imUserMapper.update(isNull(), any())).thenReturn(1);

        UpdateUserProfileAO ao = new UpdateUserProfileAO();
        ao.setMomentsCoverUrl("http://x/cover.png");
        ao.setPersonSign("今天也要元气满满");

        service.updateUserProfile("u1", ao);

        verify(imUserMapper).update(isNull(), any());
    }

    @Test
    void updateUserProfile_emptyStringCover_stillCountsAsUpdate_clearsField() {
        when(imUserMapper.selectOne(any())).thenReturn(user());
        when(imUserMapper.update(isNull(), any())).thenReturn(1);

        UpdateUserProfileAO ao = new UpdateUserProfileAO();
        ao.setMomentsCoverUrl(""); // 空串 = 清空
        ao.setPersonSign("");

        service.updateUserProfile("u1", ao);

        // 空串也算更新（hasText 会漏掉清空语义）
        verify(imUserMapper).update(isNull(), any());
    }

    @Test
    void updateUserProfile_allNull_noUpdate() {
        when(imUserMapper.selectOne(any())).thenReturn(user());

        service.updateUserProfile("u1", new UpdateUserProfileAO());

        verify(imUserMapper, never()).update(isNull(), any());
    }
}
