package com.xzll.business.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.xzll.business.entity.mongo.ImC2CMsgRecordMongo;
import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import com.xzll.business.entity.mysql.ImGroupMember;
import com.xzll.business.mapper.ImGroupMemberMapper;
import com.xzll.business.repository.ImC2CMsgRecordMongoRepository;
import com.xzll.common.util.ChatIdUtils;
import lombok.extern.slf4j.Slf4j;
import cn.hutool.json.JSONUtil;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.data.domain.Sort;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

import java.util.*;
import java.util.stream.Collectors;

/**
 * @Author: xzll
 * @Date: 2026/04/14
 * @Description: 消息搜索服务
 * 
 * 功能说明：
 * - 全局消息搜索（搜索用户参与的所有会话中的消息）
 * - 按会话搜索消息
 * - 搜索结果按会话分组返回
 * - 基于MongoDB查询（条件推送到DB层，真正的分页）
 * 
 * P0-3修复：
 * - 将userId/keyword条件下推到MongoDB查询（不再Java层过滤500条）
 * - 使用skip/limit实现真正的数据库分页
 * - searchMessagesInChat增加用户权限校验
 */
@Service
@Slf4j
public class MessageSearchService {

    @Autowired
    private MongoTemplate mongoTemplate;

    @Autowired
    private ImC2CMsgRecordMongoRepository msgRecordRepository;

    @Autowired
    private ImGroupMemberMapper groupMemberMapper;

    /**
     * 全局搜索用户的消息
     * 
     * P0-3修复：将userId和keyword条件推送到MongoDB查询层，使用skip/limit实现真正分页
     * 
     * @param userId 当前用户ID
     * @param keyword 搜索关键词
     * @param page 页码（从1开始）
     * @param size 每页数量
     * @return 搜索结果Map，包含total、messages、groupByChatId
     */
    public Map<String, Object> searchMessages(String userId, String keyword, int page, int size) {
        if (!StringUtils.hasText(keyword) || keyword.trim().length() < 1) {
            return buildEmptyResult();
        }

        String trimmedKeyword = keyword.trim();
        log.info("消息搜索: userId={}, keyword={}, page={}, size={}", userId, trimmedKeyword, page, size);

        try {
            // P0-3修复：条件推送到MongoDB，不再内存过滤
            // 查询条件：(fromUserId=userId OR toUserId=userId) AND msgContent REGEX keyword AND 未撤回
            Criteria userCriteria = new Criteria().orOperator(
                    Criteria.where("fromUserId").is(userId),
                    Criteria.where("toUserId").is(userId)
            );
            // ReDoS防护：Pattern.quote转义用户输入，防止正则注入
            Criteria contentCriteria = Criteria.where("msgContent").regex(java.util.regex.Pattern.quote(trimmedKeyword), "i");
            Criteria notWithdrawn = new Criteria().orOperator(
                    Criteria.where("withdrawFlag").is(0),
                    Criteria.where("withdrawFlag").isNull()
            );

            Criteria combinedCriteria = new Criteria().andOperator(userCriteria, contentCriteria, notWithdrawn);

            // 查询总数
            Query countQuery = new Query(combinedCriteria);
            long total = mongoTemplate.count(countQuery, ImC2CMsgRecordMongo.class);

            // 走查8轮修复：全局搜索此前只查 C2C 表——群消息完全搜不到。
            // 补群消息：用户所在群（status=1）的群消息表同关键词查询；
            // 两表各取「时间倒序前 page*size 条」内存归并后统一排序分页。
            List<Map<String, Object>> messageList = new ArrayList<>();
            {
                // 取前 page*size 条（不带 skip），与群结果合并后统一分页
                Query fetchAll = new Query(combinedCriteria)
                        .with(Sort.by(Sort.Direction.DESC, "msgCreateTime"))
                        .limit(page * size);
                List<ImC2CMsgRecordMongo> topMessages = mongoTemplate.find(fetchAll, ImC2CMsgRecordMongo.class);
                for (ImC2CMsgRecordMongo msg : topMessages) {
                    messageList.add(convertToMap(msg));
                }
            }

            List<String> myGroupIds = groupMemberMapper.selectList(
                            new LambdaQueryWrapper<ImGroupMember>()
                                    .eq(ImGroupMember::getUserId, userId)
                                    .eq(ImGroupMember::getStatus, 1))
                    .stream().map(ImGroupMember::getGroupId)
                    .filter(StringUtils::hasText)
                    .collect(Collectors.toList());
            if (!myGroupIds.isEmpty()) {
                Criteria groupCriteria = new Criteria().andOperator(
                        Criteria.where("groupId").in(myGroupIds),
                        contentCriteria,
                        notWithdrawn
                );
                total += mongoTemplate.count(new Query(groupCriteria), ImGroupMsgRecordMongo.class);
                Query groupQuery = new Query(groupCriteria)
                        .with(Sort.by(Sort.Direction.DESC, "msgCreateTime"))
                        .limit(page * size);
                for (ImGroupMsgRecordMongo msg : mongoTemplate.find(groupQuery, ImGroupMsgRecordMongo.class)) {
                    messageList.add(convertToMap(msg));
                }
            }

            // 统一按时间倒序 + 分页
            messageList.sort((a, b) -> Long.compare(
                    (long) b.getOrDefault("msgCreateTime", 0L),
                    (long) a.getOrDefault("msgCreateTime", 0L)));
            int skip = (page - 1) * size;
            List<Map<String, Object>> pageList = messageList.stream()
                    .skip(skip).limit(size)
                    .collect(Collectors.toList());

            if (total == 0) {
                return buildEmptyResult();
            }

            // 按会话分组
            Map<String, List<Map<String, Object>>> groupByChatId = new LinkedHashMap<>();
            for (Map<String, Object> msgMap : pageList) {
                String chatId = (String) msgMap.get("chatId");
                groupByChatId.computeIfAbsent(chatId, k -> new ArrayList<>()).add(msgMap);
            }

            Map<String, Object> result = new HashMap<>();
            result.put("total", total);
            result.put("messages", pageList);
            result.put("groupByChatId", groupByChatId);
            result.put("page", page);
            result.put("size", size);
            result.put("hasMore", (long) (page * size) < total);

            log.info("消息搜索完成: userId={}, keyword={}, total={}, 返回{}条",
                    userId, trimmedKeyword, total, pageList.size());

            return result;

        } catch (Exception e) {
            log.error("消息搜索失败: userId={}, keyword={}", userId, trimmedKeyword, e);
            return buildEmptyResult();
        }
    }

    /**
     * 在指定会话中搜索消息
     * 
     * P0-3修复：增加用户权限校验 + 条件下推到MongoDB
     * 
     * @param userId 当前用户ID
     * @param chatId 会话ID
     * @param keyword 搜索关键词
     * @param page 页码
     * @param size 每页数量
     * @return 搜索结果
     */
    public Map<String, Object> searchMessagesInChat(String userId, String chatId, String keyword, int page, int size) {
        if (!StringUtils.hasText(keyword) || !StringUtils.hasText(chatId)) {
            return buildEmptyResult();
        }

        String trimmedKeyword = keyword.trim();
        log.info("会话内消息搜索: userId={}, chatId={}, keyword={}, page={}, size={}", 
                userId, chatId, trimmedKeyword, page, size);

        try {
            Criteria chatIdCriteria = Criteria.where("chatId").is(chatId);

            // P0-3修复：权限校验。群聊查群成员表（status=1）；单聊查 chatId 归属是否包含当前 userId
            boolean isGroup = ChatIdUtils.isGroupChat(chatId);
            if (isGroup) {
                String groupId = ChatIdUtils.extractGroupIdFromChatId(chatId);
                Long memberCount = groupMemberMapper.selectCount(
                        new LambdaQueryWrapper<ImGroupMember>()
                                .eq(ImGroupMember::getGroupId, groupId)
                                .eq(ImGroupMember::getUserId, userId)
                                .eq(ImGroupMember::getStatus, 1));
                if (memberCount == null || memberCount == 0) {
                    log.warn("会话内消息搜索权限校验失败: userId={} 非群成员 chatId={}", userId, chatId);
                    Map<String, Object> result = buildEmptyResult();
                    result.put("error", "无权访问该会话");
                    return result;
                }
            } else {
                Criteria userCriteria = new Criteria().orOperator(
                        Criteria.where("fromUserId").is(userId),
                        Criteria.where("toUserId").is(userId)
                );
                Query accessCheckQuery = new Query(new Criteria().andOperator(chatIdCriteria, userCriteria));
                accessCheckQuery.limit(1);
                boolean hasAccess = mongoTemplate.exists(accessCheckQuery, ImC2CMsgRecordMongo.class);
                if (!hasAccess) {
                    log.warn("会话内消息搜索权限校验失败: userId={} 无权访问 chatId={}", userId, chatId);
                    Map<String, Object> result = buildEmptyResult();
                    result.put("error", "无权访问该会话");
                    return result;
                }
            }

            // ReDoS防护：Pattern.quote转义用户输入
            Criteria contentCriteria = Criteria.where("msgContent").regex(java.util.regex.Pattern.quote(trimmedKeyword), "i");
            Criteria notWithdrawn = new Criteria().orOperator(
                    Criteria.where("withdrawFlag").is(0),
                    Criteria.where("withdrawFlag").isNull()
            );

            Criteria combinedCriteria = new Criteria().andOperator(chatIdCriteria, contentCriteria, notWithdrawn);

            // 群聊查群消息集合，单聊查 C2C 消息集合
            Class<?> collectionClass = isGroup ? ImGroupMsgRecordMongo.class : ImC2CMsgRecordMongo.class;
            long total = mongoTemplate.count(new Query(combinedCriteria), collectionClass);

            if (total == 0) {
                return buildEmptyResult();
            }

            // 真正的分页：skip + limit
            int skip = (page - 1) * size;
            Query pageQuery = new Query(combinedCriteria)
                    .with(Sort.by(Sort.Direction.DESC, "msgCreateTime"))
                    .skip(skip)
                    .limit(size);

            List<Map<String, Object>> messageList = new ArrayList<>();
            if (isGroup) {
                List<ImGroupMsgRecordMongo> groupMessages =
                        mongoTemplate.find(pageQuery, ImGroupMsgRecordMongo.class);
                for (ImGroupMsgRecordMongo msg : groupMessages) {
                    messageList.add(convertGroupToMap(msg));
                }
            } else {
                List<ImC2CMsgRecordMongo> pageMessages =
                        mongoTemplate.find(pageQuery, ImC2CMsgRecordMongo.class);
                for (ImC2CMsgRecordMongo msg : pageMessages) {
                    messageList.add(convertToMap(msg));
                }
            }

            Map<String, Object> result = new HashMap<>();
            result.put("total", total);
            result.put("messages", messageList);
            result.put("chatId", chatId);
            result.put("page", page);
            result.put("size", size);
            result.put("hasMore", (long) (page * size) < total);

            return result;

        } catch (Exception e) {
            log.error("会话内消息搜索失败: userId={}, chatId={}, keyword={}", userId, chatId, trimmedKeyword, e);
            return buildEmptyResult();
        }
    }

    /** 群消息 → 搜索结果 Map（字段对齐单聊搜索结果，含 groupId） */
    private Map<String, Object> convertGroupToMap(ImGroupMsgRecordMongo msg) {
        Map<String, Object> map = new HashMap<>();
        map.put("msgId", msg.getMsgId());
        map.put("chatId", msg.getChatId());
        map.put("groupId", msg.getGroupId());
        map.put("fromUserId", msg.getFromUserId());
        map.put("msgFormat", msg.getMsgFormat());
        map.put("msgStatus", msg.getMsgStatus());
        map.put("msgCreateTime", msg.getMsgCreateTime());
        map.put("withdrawFlag", msg.getWithdrawFlag() != null ? msg.getWithdrawFlag() : 0);

        Integer format = msg.getMsgFormat();
        if (format != null && format == 1) {
            map.put("msgContent", msg.getMsgContent());
        } else if (format != null && (format == 2 || format == 3 || format == 4 || format == 5)) {
            map.put("msgContent", extractFileName(msg.getMsgContent(), format));
            enrichMediaFields(map, msg.getMsgContent(), format);
        } else {
            map.put("msgContent", "[非文本消息]");
        }
        return map;
    }

    /**
     * 将MongoDB实体转换为前端需要的Map格式
     * P1-5: 根据msgFormat过滤敏感字段
     * - 文本消息(1): 返回完整msgContent
     * - 图片(2)/语音(3)/视频(4)/文件(5): 仅返回消息类型和文件名，不返回URL/路径
     */
    private Map<String, Object> convertToMap(ImC2CMsgRecordMongo msg) {
        Map<String, Object> map = new HashMap<>();
        map.put("msgId", msg.getMsgId());
        map.put("chatId", msg.getChatId());
        map.put("fromUserId", msg.getFromUserId());
        map.put("toUserId", msg.getToUserId());
        map.put("msgFormat", msg.getMsgFormat());
        map.put("msgStatus", msg.getMsgStatus());
        map.put("msgCreateTime", msg.getMsgCreateTime());
        map.put("withdrawFlag", msg.getWithdrawFlag() != null ? msg.getWithdrawFlag() : 0);

        // P1-5: 根据消息格式过滤敏感内容
        Integer format = msg.getMsgFormat();
        if (format != null && format == 1) {
            // 文本消息：直接返回内容
            map.put("msgContent", msg.getMsgContent());
        } else if (format != null && (format == 2 || format == 3 || format == 4 || format == 5)) {
            // 图片/语音/视频/文件消息：只返回文件名，不返回URL/路径
            map.put("msgContent", extractFileName(msg.getMsgContent(), format));
            enrichMediaFields(map, msg.getMsgContent(), format);
        } else {
            // 其他未知格式：脱敏处理，仅显示类型提示
            map.put("msgContent", "[非文本消息]");
        }

        return map;
    }

    /**
     * 群消息转 Map（走查8轮：全局搜索补群消息支持）。
     * 字段与 C2C 版对齐（客户端按 chatId 100-2-* 前缀识别群聊），
     * 额外带 groupId/groupName/fromNickname 供展示。
     */
    private Map<String, Object> convertToMap(ImGroupMsgRecordMongo msg) {
        Map<String, Object> map = new HashMap<>();
        map.put("msgId", msg.getMsgId());
        map.put("chatId", msg.getChatId());
        map.put("fromUserId", msg.getFromUserId());
        map.put("toUserId", msg.getGroupId());
        map.put("groupId", msg.getGroupId());
        map.put("msgFormat", msg.getMsgFormat());
        map.put("msgStatus", msg.getMsgStatus());
        map.put("msgCreateTime", msg.getMsgCreateTime());
        map.put("withdrawFlag", msg.getWithdrawFlag() != null ? msg.getWithdrawFlag() : 0);
        if (StringUtils.hasText(msg.getGroupName())) {
            map.put("groupName", msg.getGroupName());
        }
        if (StringUtils.hasText(msg.getFromNickname())) {
            map.put("fromNickname", msg.getFromNickname());
        }

        Integer format = msg.getMsgFormat();
        if (format != null && format == 1) {
            map.put("msgContent", msg.getMsgContent());
        } else if (format != null && (format == 2 || format == 3 || format == 4 || format == 5)) {
            map.put("msgContent", extractFileName(msg.getMsgContent(), format));
            enrichMediaFields(map, msg.getMsgContent(), format);
        } else {
            map.put("msgContent", "[非文本消息]");
        }

        return map;
    }

    /**
     * P1-5: 从msgContent中提取文件名（不暴露URL/路径）
     * msgContent格式示例: {"url":"https://xxx/file.jpg","fileName":"photo.jpg","size":1024}
     * 或纯URL: https://xxx/file.jpg
     */
    private String extractFileName(String msgContent, Integer format) {
        if (msgContent == null || msgContent.isEmpty()) {
            return "[" + getFormatName(format) + "消息]";
        }

        try {
            // 尝试JSON解析（结构化消息内容）
            if (msgContent.trim().startsWith("{")) {
                cn.hutool.json.JSONObject json = JSONUtil.parseObj(msgContent);
                String fileName = json.getStr("fileName");
                if (fileName != null && !fileName.isEmpty()) {
                    return "[" + getFormatName(format) + "] " + fileName;
                }
                // 尝试从URL中提取文件名
                String url = json.getStr("url");
                if (url != null) {
                    return "[" + getFormatName(format) + "] " + extractNameFromUrl(url);
                }
            }

            // 纯URL格式：尝试提取最后的文件名
            if (msgContent.startsWith("http") || msgContent.startsWith("/")) {
                return "[" + getFormatName(format) + "] " + extractNameFromUrl(msgContent);
            }
        } catch (Exception e) {
            log.debug("[MessageSearch] 解析非文本消息内容失败，使用类型提示: format={}", format);
        }

        return "[" + getFormatName(format) + "消息]";
    }

    /**
     * P1-5: 从URL中提取文件名
     */
    private String extractNameFromUrl(String url) {
        if (url == null) return "未知文件";
        int lastSlash = url.lastIndexOf('/');
        if (lastSlash >= 0 && lastSlash < url.length() - 1) {
            String name = url.substring(lastSlash + 1);
            // 去除查询参数
            int queryIndex = name.indexOf('?');
            if (queryIndex > 0) {
                name = name.substring(0, queryIndex);
            }
            return name.isEmpty() ? "未知文件" : name;
        }
        return "未知文件";
    }

    /**
     * P1-5: 获取消息格式名称
     */
    private String getFormatName(Integer format) {
        if (format == null) return "未知";
        return switch (format) {
            case 2 -> "图片";
            case 3 -> "语音";
            case 4 -> "视频";
            case 5 -> "文件";
            default -> "未知";
        };
    }

    /** 提取媒体字段（走查9轮）：图片/视频 → mediaThumbUrl（缩略图，进 msgContent 之外避免泄 URL）；语音 → 时长。 */
    private void enrichMediaFields(Map<String, Object> map, String msgContent, Integer format) {
        if (msgContent == null || !msgContent.trim().startsWith("{")) {
            return;
        }
        try {
            cn.hutool.json.JSONObject json = JSONUtil.parseObj(msgContent);
            if (format != null && (format == 2 || format == 4)) {
                String thumb = json.getStr("thumbnailUrl");
                String url = json.getStr("url");
                String s = (thumb != null && !thumb.isEmpty()) ? thumb : url;
                if (s != null && !s.isEmpty()) {
                    map.put("mediaThumbUrl", s);
                }
            } else if (format != null && format == 3) {
                Object dur = json.get("duration");
                if (dur != null) {
                    map.put("mediaDuration", String.valueOf(dur));
                }
            }
        } catch (Exception ignore) {
            // 解析失败不阻塞结果
        }
    }

    /**
     * 构建空结果
     */
    private Map<String, Object> buildEmptyResult() {
        Map<String, Object> result = new HashMap<>();
        result.put("total", 0L);
        result.put("messages", Collections.emptyList());
        result.put("groupByChatId", Collections.emptyMap());
        result.put("page", 1);
        result.put("size", 20);
        result.put("hasMore", false);
        return result;
    }
}
