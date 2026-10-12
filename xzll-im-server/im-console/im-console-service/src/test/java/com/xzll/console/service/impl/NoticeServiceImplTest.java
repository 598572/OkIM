package com.xzll.console.service.impl;

import com.baomidou.mybatisplus.core.MybatisConfiguration;
import com.baomidou.mybatisplus.core.conditions.Wrapper;
import com.baomidou.mybatisplus.core.conditions.update.LambdaUpdateWrapper;
import com.baomidou.mybatisplus.core.metadata.TableInfoHelper;
import com.xzll.console.entity.SystemNoticeDO;
import com.xzll.console.mapper.SystemNoticeMapper;
import org.apache.ibatis.builder.MapperBuilderAssistant;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * NoticeServiceImpl 单测（CH7W-070）：
 * 1. update 只 set 非空字段（title/content/noticeType）
 * 2. update 不接受任何 status 字段，发布/撤回必须走专用接口
 * 3. 已发布(1) 允许改 title/content/noticeType
 * 4. 已撤回(2) 允许改 title/content/noticeType
 * 5. 公告不存在抛异常（update/getById/delete）
 * 校验方式：捕获 update 的 LambdaUpdateWrapper，断言 SQL set 片段是否含目标列。
 */
@ExtendWith(MockitoExtension.class)
class NoticeServiceImplTest {

    @Mock
    private SystemNoticeMapper systemNoticeMapper;

    @InjectMocks
    private NoticeServiceImpl noticeService;

    @BeforeAll
    static void initTableInfo() {
        // LambdaUpdateWrapper 需要实体元数据缓存（纯单测无 Spring/MyBatis 启动）
        TableInfoHelper.initTableInfo(new MapperBuilderAssistant(new MybatisConfiguration(), ""), SystemNoticeDO.class);
    }

    private SystemNoticeDO exist(int status) {
        SystemNoticeDO notice = new SystemNoticeDO();
        notice.setId(1L);
        notice.setTitle("旧标题");
        notice.setContent("旧内容");
        notice.setNoticeType(1);
        notice.setStatus(status);
        return notice;
    }

    private String captureSqlSet() {
        ArgumentCaptor<Wrapper<SystemNoticeDO>> captor = ArgumentCaptor.forClass(Wrapper.class);
        verify(systemNoticeMapper).update(isNull(), captor.capture());
        return ((LambdaUpdateWrapper<SystemNoticeDO>) captor.getValue()).getSqlSet();
    }

    // ==================== 非空字段只 set 非空 ====================

    @Test
    void update_onlyNonNullFields_set() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(exist(0));

        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setTitle("新标题");
        patch.setContent("新内容");
        // status / noticeType 均为 null，不得进入 SET

        noticeService.update(1L, patch, "admin1");

        String sqlSet = captureSqlSet();
        assertTrue(sqlSet.contains("title"), "title 非空必须更新");
        assertTrue(sqlSet.contains("content"), "content 非空必须更新");
        assertTrue(sqlSet.contains("update_time"), "updateTime 必须手动设置");
        assertFalse(sqlSet.contains("status"), "status 为空不得更新");
        assertFalse(sqlSet.contains("notice_type"), "noticeType 为空不得更新");
        assertFalse(sqlSet.contains("publish_time"), "未发布不得更新 publishTime");
    }

    @Test
    void update_noticeTypeNonNull_set() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(exist(0));

        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setNoticeType(2);

        noticeService.update(1L, patch, "admin1");

        String sqlSet = captureSqlSet();
        assertTrue(sqlSet.contains("notice_type"), "noticeType 非空必须更新");
        assertFalse(sqlSet.contains("title"), "title 为空不得更新");
    }

    // ==================== status 只允许专用接口变更 ====================

    @Test
    void update_draftWithPublishStatus_throws() {
        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setStatus(1);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> noticeService.update(1L, patch, "admin1"));
        assertEquals("公告状态请使用发布或撤回接口变更", ex.getMessage());
    }

    @Test
    void update_draftWithRevokeStatus_throws() {
        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setStatus(2); // 草稿直接撤回，不产生发布时间

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> noticeService.update(1L, patch, "admin1"));
        assertEquals("公告状态请使用发布或撤回接口变更", ex.getMessage());
    }

    @Test
    void update_evenUnchangedStatus_throws() {
        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setStatus(1);
        patch.setContent("仅改内容");

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> noticeService.update(1L, patch, "admin1"));
        assertEquals("公告状态请使用发布或撤回接口变更", ex.getMessage());
    }

    // ==================== 已发布(1) 约束 ====================

    @Test
    void update_published_changeContent_ok() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(exist(1));

        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setContent("已发布公告改内容");

        assertDoesNotThrow(() -> noticeService.update(1L, patch, "admin1"));

        String sqlSet = captureSqlSet();
        assertTrue(sqlSet.contains("content"));
        assertFalse(sqlSet.contains("status"), "已发布公告只允许改 title/content/noticeType");
    }

    @Test
    void update_published_changeStatus_throws() {
        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setStatus(2); // 已发布 → 撤回，只能走 revoke 接口

        RuntimeException ex = assertThrows(RuntimeException.class, () -> noticeService.update(1L, patch, "admin1"));
        assertEquals("公告状态请使用发布或撤回接口变更", ex.getMessage());
    }

    // ==================== 已撤回(2) 约束 ====================

    @Test
    void update_revoked_changeContent_ok() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(exist(2));

        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setTitle("撤回后改标题");

        assertDoesNotThrow(() -> noticeService.update(1L, patch, "admin1"));

        String sqlSet = captureSqlSet();
        assertTrue(sqlSet.contains("title"));
        assertFalse(sqlSet.contains("status"), "已撤回公告只可改标题内容");
    }

    @Test
    void update_revoked_changeStatus_throws() {
        SystemNoticeDO patch = new SystemNoticeDO();
        patch.setStatus(1);

        RuntimeException ex = assertThrows(RuntimeException.class, () -> noticeService.update(1L, patch, "admin1"));
        assertEquals("公告状态请使用发布或撤回接口变更", ex.getMessage());
    }

    // ==================== 新增强制草稿 ====================

    @Test
    void save_携带已发布状态_强制落库为草稿() {
        SystemNoticeDO notice = exist(1); // 入参携带 status=1

        noticeService.save(notice);

        ArgumentCaptor<SystemNoticeDO> captor = ArgumentCaptor.forClass(SystemNoticeDO.class);
        verify(systemNoticeMapper).insert(captor.capture());
        assertEquals(0, captor.getValue().getStatus(), "新增公告必须强制草稿，发布只能走专用接口");
        assertNotNull(captor.getValue().getCreateTime());
    }

    @Test
    void save_无状态_默认草稿() {
        SystemNoticeDO notice = new SystemNoticeDO();
        notice.setTitle("新公告");
        notice.setContent("新内容");

        noticeService.save(notice);

        ArgumentCaptor<SystemNoticeDO> captor = ArgumentCaptor.forClass(SystemNoticeDO.class);
        verify(systemNoticeMapper).insert(captor.capture());
        assertEquals(0, captor.getValue().getStatus());
    }

    // ==================== 新增自动生成 noticeId ====================

    @Test
    void save_未带noticeId_自动生成雪花ID() {
        SystemNoticeDO notice = new SystemNoticeDO();
        notice.setTitle("新公告");
        notice.setContent("新内容");

        noticeService.save(notice);

        ArgumentCaptor<SystemNoticeDO> captor = ArgumentCaptor.forClass(SystemNoticeDO.class);
        verify(systemNoticeMapper).insert(captor.capture());
        assertNotNull(captor.getValue().getNoticeId(), "notice_id 库端无默认值，服务端必须生成");
        assertFalse(captor.getValue().getNoticeId().isBlank());
    }

    @Test
    void save_已带noticeId_保留不覆盖() {
        SystemNoticeDO notice = new SystemNoticeDO();
        notice.setTitle("新公告");
        notice.setContent("新内容");
        notice.setNoticeId("NOTICE-CUSTOM-001");

        noticeService.save(notice);

        ArgumentCaptor<SystemNoticeDO> captor = ArgumentCaptor.forClass(SystemNoticeDO.class);
        verify(systemNoticeMapper).insert(captor.capture());
        assertEquals("NOTICE-CUSTOM-001", captor.getValue().getNoticeId());
    }

    // ==================== 公告不存在 ====================

    @Test
    void update_notExists_throws() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> noticeService.update(1L, new SystemNoticeDO(), "admin1"));
        assertEquals("公告不存在", ex.getMessage());
    }

    @Test
    void getById_exists_returnsNotice() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(exist(1));

        SystemNoticeDO notice = noticeService.getById(1L);

        assertEquals("旧标题", notice.getTitle());
        assertEquals(1, notice.getStatus());
    }

    @Test
    void getById_notExists_throws() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class, () -> noticeService.getById(1L));
        assertEquals("公告不存在", ex.getMessage());
    }

    // ==================== 物理删除 ====================

    @Test
    void delete_exists_removeById() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(exist(0));

        noticeService.delete(1L);

        verify(systemNoticeMapper).deleteById(1L);
    }

    @Test
    void delete_notExists_throws() {
        when(systemNoticeMapper.selectById(1L)).thenReturn(null);

        RuntimeException ex = assertThrows(RuntimeException.class, () -> noticeService.delete(1L));
        assertEquals("公告不存在", ex.getMessage());
    }
}
