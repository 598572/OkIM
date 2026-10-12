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
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;
import java.util.stream.Collectors;

/**
 * @Author: hzz
 * @Date: 2026-08-20
 * @Description: 打卡服务（ch7 一起打卡）：
 * 今日状态查询 / 打卡 / 取消打卡 / 好友今日打卡数（简化）
 */
@Slf4j
@Service
public class CheckinService {

    @Resource
    private CheckinRecordMapper checkinRecordMapper;

    @Resource
    private ImFriendRelationMapper imFriendRelationMapper;

    @Resource
    private ImUserMapper imUserMapper;

    // 文件服务基础URL配置（头像短链转换，与 ImFriendServiceImpl 一致）
    @Value("${minio.file.upload.base-url:http://localhost:8080/im-business/api/file/}")
    private String fileBaseUrl;

    /** 可注入的"今天"时钟（测试固定日期用），默认取系统日期 */
    private Supplier<LocalDate> todaySupplier = LocalDate::now;

    void setTodaySupplier(Supplier<LocalDate> todaySupplier) {
        this.todaySupplier = todaySupplier;
    }

    private LocalDate today() {
        return todaySupplier.get();
    }

    /**
     * 今日状态查询：习惯列表（种子）+ 今日是否已打卡 + 连续天数
     */
    public List<CheckinHabitStatusDTO> getTodayStatus(String userId) {
        LocalDate today = today();

        List<CheckinRecord> records = checkinRecordMapper.selectList(
                new LambdaQueryWrapper<CheckinRecord>()
                        .eq(CheckinRecord::getUserId, userId)
        );

        Map<String, List<LocalDate>> datesByHabit = records.stream()
                .collect(Collectors.groupingBy(
                        CheckinRecord::getHabitKey,
                        Collectors.mapping(CheckinRecord::getCheckinDate, Collectors.toList())
                ));

        List<CheckinHabitStatusDTO> result = new ArrayList<>();
        for (CheckinStreakCalculator.HabitDef habit : CheckinStreakCalculator.HABIT_SEEDS) {
            List<LocalDate> dates = datesByHabit.getOrDefault(habit.getHabitKey(), List.of());
            CheckinHabitStatusDTO dto = new CheckinHabitStatusDTO();
            dto.setHabitKey(habit.getHabitKey());
            dto.setHabitName(habit.getHabitName());
            dto.setTodayChecked(CheckinStreakCalculator.isCheckedToday(dates, today));
            dto.setStreakDays(CheckinStreakCalculator.computeStreakDays(dates, today));
            result.add(dto);
        }
        return result;
    }

    /**
     * 打卡：今日重复打卡拒绝（查询前置 + 唯一键兜底）
     */
    public void doCheckin(String userId, String habitKey) {
        validateHabit(habitKey);
        LocalDate today = today();

        Long count = checkinRecordMapper.selectCount(
                new LambdaQueryWrapper<CheckinRecord>()
                        .eq(CheckinRecord::getUserId, userId)
                        .eq(CheckinRecord::getHabitKey, habitKey)
                        .eq(CheckinRecord::getCheckinDate, today)
        );
        if (count != null && count > 0) {
            throw new RuntimeException("今天已经打过卡啦");
        }

        CheckinRecord record = new CheckinRecord();
        record.setUserId(userId);
        record.setHabitKey(habitKey);
        record.setCheckinDate(today);
        record.setCreatedAt(LocalDateTime.now());
        try {
            checkinRecordMapper.insert(record);
            log.info("[打卡] 打卡成功 - userId:{}, habitKey:{}, date:{}", userId, habitKey, today);
        } catch (DuplicateKeyException e) {
            // 并发重复打卡撞唯一键，按已打卡处理
            log.warn("[打卡] 重复打卡（唯一键兜底） - userId:{}, habitKey:{}, date:{}", userId, habitKey, today);
            throw new RuntimeException("今天已经打过卡啦");
        }
    }

    /**
     * 取消今日打卡：今日无记录则拒绝
     */
    public void cancelCheckin(String userId, String habitKey) {
        validateHabit(habitKey);
        LocalDate today = today();

        int deleted = checkinRecordMapper.delete(
                new LambdaQueryWrapper<CheckinRecord>()
                        .eq(CheckinRecord::getUserId, userId)
                        .eq(CheckinRecord::getHabitKey, habitKey)
                        .eq(CheckinRecord::getCheckinDate, today)
        );
        if (deleted == 0) {
            throw new RuntimeException("今天还没有打卡记录");
        }
        log.info("[打卡] 取消打卡成功 - userId:{}, habitKey:{}, date:{}", userId, habitKey, today);
    }

    /**
     * 好友最近打卡动态（简化）：好友中今日已打卡的人数
     */
    public int getFriendsTodayCheckinCount(String userId) {
        List<String> friendIds = findFriendIds(userId);
        if (friendIds.isEmpty()) {
            return 0;
        }

        Long count = checkinRecordMapper.selectCount(
                new LambdaQueryWrapper<CheckinRecord>()
                        .in(CheckinRecord::getUserId, friendIds)
                        .eq(CheckinRecord::getCheckinDate, today())
        );
        return count == null ? 0 : Math.toIntExact(count);
    }

    /**
     * 好友今日打卡明细（走查 7 轮：看到哪位朋友打卡了）：昵称/头像/习惯/时间
     */
    public List<CheckinFriendTodayDTO> getFriendsTodayCheckinDetail(String userId) {
        List<String> friendIds = findFriendIds(userId);
        if (friendIds.isEmpty()) {
            return List.of();
        }

        List<CheckinRecord> records = checkinRecordMapper.selectList(
                new LambdaQueryWrapper<CheckinRecord>()
                        .in(CheckinRecord::getUserId, friendIds)
                        .eq(CheckinRecord::getCheckinDate, today())
                        .orderByDesc(CheckinRecord::getCreatedAt)
        );
        if (records.isEmpty()) {
            return List.of();
        }

        // 批量取好友用户信息
        Map<String, ImUserDO> userMap = imUserMapper.selectList(
                        new LambdaQueryWrapper<ImUserDO>().in(ImUserDO::getUserId, friendIds))
                .stream()
                .collect(Collectors.toMap(ImUserDO::getUserId, u -> u));

        Map<String, String> habitNames = CheckinStreakCalculator.HABIT_SEEDS.stream()
                .collect(Collectors.toMap(
                        CheckinStreakCalculator.HabitDef::getHabitKey,
                        CheckinStreakCalculator.HabitDef::getHabitName));

        List<CheckinFriendTodayDTO> result = new ArrayList<>(records.size());
        for (CheckinRecord record : records) {
            CheckinFriendTodayDTO dto = new CheckinFriendTodayDTO();
            dto.setFriendId(record.getUserId());
            dto.setHabitKey(record.getHabitKey());
            dto.setHabitName(habitNames.getOrDefault(record.getHabitKey(), record.getHabitKey()));
            dto.setCheckinTime(record.getCreatedAt());

            ImUserDO friend = userMap.get(record.getUserId());
            if (friend != null) {
                dto.setFriendName(friend.getUserName());
                dto.setFriendFullName(friend.getUserFullName());
                if (friend.getHeadImage() != null && !friend.getHeadImage().isEmpty()) {
                    String shortCode = java.util.Base64.getEncoder()
                            .encodeToString(friend.getHeadImage().getBytes());
                    dto.setFriendAvatar(fileBaseUrl + "s/" + shortCode);
                }
            }
            result.add(dto);
        }
        log.info("[打卡] 好友今日打卡明细 - userId:{}, 明细数:{}", userId, result.size());
        return result;
    }

    private List<String> findFriendIds(String userId) {
        List<ImFriendRelation> relations = imFriendRelationMapper.selectList(
                new LambdaQueryWrapper<ImFriendRelation>()
                        .eq(ImFriendRelation::getUserId, userId)
                        .eq(ImFriendRelation::getDelFlag, false)
        );
        return relations.stream()
                .map(ImFriendRelation::getFriendId)
                .distinct()
                .collect(Collectors.toList());
    }

    private void validateHabit(String habitKey) {
        if (!CheckinStreakCalculator.isValidHabitKey(habitKey)) {
            throw new RuntimeException("无效的习惯标识");
        }
    }
}
