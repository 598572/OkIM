package com.xzll.business.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.dto.response.CheckinFriendTodayDTO;
import com.xzll.business.dto.response.CheckinHabitStatusDTO;
import com.xzll.business.entity.mysql.CheckinRecord;
import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.mapper.CheckinRecordMapper;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.common.pojo.entity.ImUserDO;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.List;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * CheckinService 单测（D3 一起打卡）
 *
 * 覆盖：今日状态查询（习惯列表 + 今日已打卡 + 连续天数）/ 重复打卡拒绝 /
 *       打卡插入 / 取消打卡（无记录拒绝）/ 好友今日打卡数
 */
@ExtendWith(MockitoExtension.class)
class CheckinServiceTest {

    @Mock
    private CheckinRecordMapper checkinRecordMapper;

    @Mock
    private ImFriendRelationMapper imFriendRelationMapper;

    @Mock
    private ImUserMapper imUserMapper;

    @InjectMocks
    private CheckinService service;

    @BeforeEach
    void fixToday() {
        // 固定"今天"为 2026-08-20，避免跨日 flaky（record() 的数据以这天为基准）
        service.setTodaySupplier(() -> LocalDate.of(2026, 8, 20));
    }

    private CheckinRecord record(String habitKey, int day) {
        CheckinRecord r = new CheckinRecord();
        r.setUserId("u1");
        r.setHabitKey(habitKey);
        r.setCheckinDate(LocalDate.of(2026, 8, day));
        return r;
    }

    @Test
    void getTodayStatus_returnsThreeHabitsWithStreakAndChecked() {
        // u1：sleep 19/20 连续两天（今天已打卡）；fitness/reading 无记录
        when(checkinRecordMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(record("sleep", 19), record("sleep", 20)));

        List<CheckinHabitStatusDTO> status = service.getTodayStatus("u1");

        assertEquals(3, status.size());
        CheckinHabitStatusDTO sleep = status.get(0);
        assertEquals("sleep", sleep.getHabitKey());
        assertEquals("早睡", sleep.getHabitName());
        assertTrue(sleep.getTodayChecked());
        assertEquals(2, sleep.getStreakDays());
        // 未打卡习惯：checked=false / streak=0
        assertEquals(false, status.get(1).getTodayChecked());
        assertEquals(0, status.get(1).getStreakDays());
        assertEquals("reading", status.get(2).getHabitKey());
    }

    @Test
    void doCheckin_duplicateToday_throwsAlreadyChecked() {
        when(checkinRecordMapper.selectCount(any(LambdaQueryWrapper.class))).thenReturn(1L);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.doCheckin("u1", "sleep"));
        assertTrue(ex.getMessage().contains("已经打过卡"));
        verify(checkinRecordMapper, never()).insert(any());
    }

    @Test
    void doCheckin_success_insertsRecord() {
        when(checkinRecordMapper.selectCount(any(LambdaQueryWrapper.class))).thenReturn(0L);

        service.doCheckin("u1", "sleep");

        verify(checkinRecordMapper, times(1)).insert(any(CheckinRecord.class));
    }

    @Test
    void doCheckin_unknownHabit_rejected() {
        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.doCheckin("u1", "unknown"));
        assertTrue(ex.getMessage().contains("习惯"));
        verify(checkinRecordMapper, never()).selectCount(any(LambdaQueryWrapper.class));
    }

    @Test
    void cancelCheckin_noRecordToday_rejected() {
        when(checkinRecordMapper.delete(any(LambdaQueryWrapper.class))).thenReturn(0);

        RuntimeException ex = assertThrows(RuntimeException.class,
                () -> service.cancelCheckin("u1", "sleep"));
        assertTrue(ex.getMessage().contains("今天还没有打卡记录"));
    }

    @Test
    void cancelCheckin_success_deletesRow() {
        when(checkinRecordMapper.delete(any(LambdaQueryWrapper.class))).thenReturn(1);

        service.cancelCheckin("u1", "sleep");

        verify(checkinRecordMapper, times(1)).delete(any(LambdaQueryWrapper.class));
    }

    @Test
    void getFriendsTodayCheckinCount_countsFriendRecords() {
        ImFriendRelation r1 = new ImFriendRelation();
        r1.setFriendId("u2");
        ImFriendRelation r2 = new ImFriendRelation();
        r2.setFriendId("u3");
        when(imFriendRelationMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(r1, r2));
        when(checkinRecordMapper.selectCount(any(LambdaQueryWrapper.class))).thenReturn(5L);

        assertEquals(5, service.getFriendsTodayCheckinCount("u1"));
    }

    @Test
    void getFriendsTodayCheckinCount_noFriends_returnsZeroWithoutQuery() {
        when(imFriendRelationMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of());

        assertEquals(0, service.getFriendsTodayCheckinCount("u1"));
        verify(checkinRecordMapper, never()).selectCount(any(LambdaQueryWrapper.class));
    }

    // ===== 好友今日打卡明细（走查 7 轮） =====

    private ImFriendRelation friend(String id) {
        ImFriendRelation r = new ImFriendRelation();
        r.setFriendId(id);
        return r;
    }

    private ImUserDO user(String id, String name, String fullName, String headImage) {
        ImUserDO u = new ImUserDO();
        u.setUserId(id);
        u.setUserName(name);
        u.setUserFullName(fullName);
        u.setHeadImage(headImage);
        return u;
    }

    @Test
    void getFriendsTodayCheckinDetail_mapsNicknameAvatarHabitAndTime() {
        when(imFriendRelationMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(friend("u2"), friend("u3")));

        CheckinRecord r2 = new CheckinRecord();
        r2.setUserId("u2");
        r2.setHabitKey("sleep");
        r2.setCheckinDate(LocalDate.of(2026, 8, 20));
        r2.setCreatedAt(LocalDateTime.of(2026, 8, 20, 8, 0));
        when(checkinRecordMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(r2));
        when(imUserMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(user("u2", "小明", "小明同学", "/img/u2.png")));

        List<CheckinFriendTodayDTO> detail = service.getFriendsTodayCheckinDetail("u1");

        assertEquals(1, detail.size());
        CheckinFriendTodayDTO dto = detail.get(0);
        assertEquals("u2", dto.getFriendId());
        assertEquals("小明", dto.getFriendName());
        assertEquals("小明同学", dto.getFriendFullName());
        assertEquals("sleep", dto.getHabitKey());
        assertEquals("早睡", dto.getHabitName());
        assertEquals(LocalDateTime.of(2026, 8, 20, 8, 0), dto.getCheckinTime());
        // 头像短链转换：base64(路径)（fileBaseUrl 在纯单测环境未注入，断言短码后缀即可）
        String expectedShortCode = java.util.Base64.getEncoder().encodeToString("/img/u2.png".getBytes());
        assertEquals("s/" + expectedShortCode, dto.getFriendAvatar().substring(dto.getFriendAvatar().length() - expectedShortCode.length() - 2));
    }

    @Test
    void getFriendsTodayCheckinDetail_noFriends_returnsEmpty() {
        when(imFriendRelationMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of());
        assertEquals(List.of(), service.getFriendsTodayCheckinDetail("u1"));
    }

    @Test
    void getFriendsTodayCheckinDetail_noRecordsToday_returnsEmpty() {
        when(imFriendRelationMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(friend("u2")));
        when(checkinRecordMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of());

        assertEquals(List.of(), service.getFriendsTodayCheckinDetail("u1"));
    }

    @Test
    void getFriendsTodayCheckinDetail_userMissing_nicknameNullButHabitMapped() {
        when(imFriendRelationMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(friend("u2")));
        CheckinRecord r2 = new CheckinRecord();
        r2.setUserId("u2");
        r2.setHabitKey("fitness");
        r2.setCheckinDate(LocalDate.of(2026, 8, 20));
        when(checkinRecordMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of(r2));
        when(imUserMapper.selectList(any(LambdaQueryWrapper.class)))
                .thenReturn(List.of()); // 用户已注销：查不到

        List<CheckinFriendTodayDTO> detail = service.getFriendsTodayCheckinDetail("u1");

        assertEquals(1, detail.size());
        assertEquals(null, detail.get(0).getFriendName());
        assertEquals("健身", detail.get(0).getHabitName());
    }
}
