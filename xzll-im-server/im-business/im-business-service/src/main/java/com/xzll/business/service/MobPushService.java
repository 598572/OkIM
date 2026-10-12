package com.xzll.business.service;

import com.xzll.business.config.nacos.MobPushConfig;
import com.fasterxml.jackson.databind.ObjectMapper;
import jakarta.annotation.PostConstruct;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.*;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestTemplate;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.locks.ReentrantLock;

/**
 * MobPush 推送服务
 */
@Slf4j
@Service
public class MobPushService {

    private static final String API_BASE_URL = "http://api.push.mob.com";
    private static final String PUSH_API = "/v3/push/createPush";

    @Resource
    private MobPushConfig mobPushConfig;

    private final RestTemplate restTemplate = new RestTemplate();
    private final ObjectMapper objectMapper = new ObjectMapper();

    // ==================== 聚合去重：同群消息5秒内合并为一条通知 ====================
    /** 聚合缓冲区：key=groupId, value=待推送的别名集合 */
    private final ConcurrentHashMap<String, Set<String>> aggregateBuffer = new ConcurrentHashMap<>();
    /** 聚合元数据：key=groupId, value=最后一条消息的推送内容 */
    private final ConcurrentHashMap<String, Map<String, Object>> aggregateMetadata = new ConcurrentHashMap<>();
    private final ReentrantLock aggregateLock = new ReentrantLock();
    private static final long AGGREGATE_DELAY_MS = 5000; // 5秒聚合窗口
    private final ScheduledExecutorService aggregateScheduler = Executors.newSingleThreadScheduledExecutor(
        r -> { Thread t = new Thread(r, "mobpush-aggregate"); t.setDaemon(true); return t; });
    /** 记录每个群的定时任务，避免重复调度 */
    private final ConcurrentHashMap<String, ScheduledFuture<?>> scheduledTasks = new ConcurrentHashMap<>();

    @PostConstruct
    public void init() {
        if (mobPushConfig.isEnabled()) {
            log.info("[MobPush] 初始化成功: appKey={}, production={}",
                    mobPushConfig.getAppKey(), mobPushConfig.isProduction());
        } else {
            log.info("[MobPush] 未启用");
        }
    }

    /**
     * 推送通知给指定用户（通过别名 alias，即 userId）
     */
    public boolean pushToAlias(String alias, String title, String content, Map<String, String> extras) {
        if (!mobPushConfig.isEnabled()) {
            log.debug("[MobPush] 未启用，跳过推送");
            return false;
        }
        return pushToAliases(Collections.singletonList(alias), title, content, extras);
    }

    /**
     * 推送通知给多个用户（通过别名）
     */
    public boolean pushToAliases(List<String> aliases, String title, String content, Map<String, String> extras) {
        if (!mobPushConfig.isEnabled()) {
            log.debug("[MobPush] 未启用，跳过推送");
            return false;
        }
        if (aliases == null || aliases.isEmpty()) {
            log.warn("[MobPush] 别名为空，跳过推送");
            return false;
        }
        try {
            Map<String, Object> requestBody = buildPushRequest(aliases, title, content, extras);
            return sendPush(requestBody, "Aliases count: " + aliases.size());
        } catch (Exception e) {
            log.error("[MobPush] 推送异常: aliases={}", aliases, e);
            return false;
        }
    }

    /**
     * 推送通知给指定 RegistrationId
     */
    public boolean pushToRegistrationId(String registrationId, String title, String content, Map<String, String> extras) {
        if (!mobPushConfig.isEnabled()) {
            log.debug("[MobPush] 未启用，跳过推送");
            return false;
        }
        try {
            Map<String, Object> requestBody = buildPushByRidRequest(registrationId, title, content, extras);
            return sendPush(requestBody, "RegistrationId: " + registrationId);
        } catch (Exception e) {
            log.error("[MobPush] 推送异常: registrationId={}", registrationId, e);
            return false;
        }
    }

    public boolean isEnabled() {
        return mobPushConfig.isEnabled();
    }

    /**
     * 聚合推送：同一群5秒内的多条消息合并为一条通知
     * 避免群聊频繁消息导致用户被轰炸式推送
     *
     * @param groupId  群ID（聚合key）
     * @param aliases  离线成员别名列表
     * @param title    推送标题
     * @param content  推送内容
     * @param extras   额外参数
     */
    public void pushToAliasesAggregated(String groupId, List<String> aliases, String title, String content, Map<String, String> extras) {
        if (!mobPushConfig.isEnabled() || aliases == null || aliases.isEmpty()) {
            return;
        }

        aggregateLock.lock();
        try {
            // 合并别名到缓冲区
            aggregateBuffer.computeIfAbsent(groupId, k -> ConcurrentHashMap.newKeySet()).addAll(aliases);
            // 更新元数据（始终用最新的消息内容）
            Map<String, Object> meta = new HashMap<>();
            meta.put("title", title);
            meta.put("content", content);
            meta.put("extras", extras);
            aggregateMetadata.put(groupId, meta);

            // 如果这个群还没有定时任务，创建一个5秒后执行的flush
            if (!scheduledTasks.containsKey(groupId)) {
                ScheduledFuture<?> future = aggregateScheduler.schedule(
                    () -> flushAggregatedPush(groupId), AGGREGATE_DELAY_MS, TimeUnit.MILLISECONDS);
                scheduledTasks.put(groupId, future);
            }
        } finally {
            aggregateLock.unlock();
        }
    }

    /** 刷新聚合缓冲区，执行实际推送 */
    @SuppressWarnings("unchecked")
    private void flushAggregatedPush(String groupId) {
        Set<String> aliases;
        Map<String, Object> meta;

        aggregateLock.lock();
        try {
            aliases = aggregateBuffer.remove(groupId);
            meta = aggregateMetadata.remove(groupId);
            scheduledTasks.remove(groupId);
        } finally {
            aggregateLock.unlock();
        }

        if (aliases == null || aliases.isEmpty() || meta == null) {
            return;
        }

        try {
            String title = (String) meta.get("title");
            String content = (String) meta.get("content");
            Map<String, String> extras = (Map<String, String>) meta.get("extras");
            // 更新内容显示为聚合样式
            if (aliases.size() > 1) {
                content = "[" + aliases.size() + "条新消息] " + content;
            }
            pushToAliases(new ArrayList<>(aliases), title, content, extras);
            log.info("[MobPush] 聚合推送完成: groupId={}, aliasCount={}", groupId, aliases.size());
        } catch (Exception e) {
            log.error("[MobPush] 聚合推送失败: groupId={}", groupId, e);
        }
    }

    // ==================== 私有方法 ====================

    private Map<String, Object> buildPushRequest(List<String> aliases, String title, String content, Map<String, String> extras) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("source", "webapi");
        body.put("appkey", mobPushConfig.getAppKey());

        Map<String, Object> pushTarget = new LinkedHashMap<>();
        pushTarget.put("target", 2); // 2: 别名推送
        pushTarget.put("alias", aliases);
        body.put("pushTarget", pushTarget);

        body.put("pushNotify", buildPushNotify(title, content, extras));
        return body;
    }

    private Map<String, Object> buildPushByRidRequest(String registrationId, String title, String content, Map<String, String> extras) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("source", "webapi");
        body.put("appkey", mobPushConfig.getAppKey());

        Map<String, Object> pushTarget = new LinkedHashMap<>();
        pushTarget.put("target", 4); // 4: rid 推送
        pushTarget.put("rids", Collections.singletonList(registrationId));
        body.put("pushTarget", pushTarget);

        body.put("pushNotify", buildPushNotify(title, content, extras));
        return body;
    }

    private Map<String, Object> buildPushNotify(String title, String content, Map<String, String> extras) {
        Map<String, Object> pushNotify = new LinkedHashMap<>();
        pushNotify.put("plats", Arrays.asList(1, 2)); // 1: Android, 2: iOS
        pushNotify.put("type", 1); // 1: 通知
        pushNotify.put("title", title);
        pushNotify.put("content", content);
        pushNotify.put("iosProduction", mobPushConfig.isProduction() ? 1 : 0);

        if (extras != null && !extras.isEmpty()) {
            List<Map<String, String>> extrasMapList = new ArrayList<>();
            for (Map.Entry<String, String> entry : extras.entrySet()) {
                Map<String, String> item = new LinkedHashMap<>();
                item.put("key", entry.getKey());
                item.put("value", entry.getValue());
                extrasMapList.add(item);
            }
            pushNotify.put("extrasMapList", extrasMapList);
        }
        return pushNotify;
    }

    private boolean sendPush(Map<String, Object> requestBody, String target) {
        try {
            String jsonBody = objectMapper.writeValueAsString(requestBody);
            String sign = calculateSign(jsonBody);

            HttpHeaders headers = new HttpHeaders();
            headers.setContentType(MediaType.APPLICATION_JSON);
            headers.set("key", mobPushConfig.getAppKey());
            headers.set("sign", sign);

            HttpEntity<String> entity = new HttpEntity<>(jsonBody, headers);
            String url = API_BASE_URL + PUSH_API;

            log.debug("[MobPush] 请求: url={}, body={}", url, jsonBody);

            ResponseEntity<String> response = restTemplate.exchange(url, HttpMethod.POST, entity, String.class);

            if (response.getStatusCode() == HttpStatus.OK) {
                Map<String, Object> responseBody = objectMapper.readValue(response.getBody(), Map.class);
                Integer status = (Integer) responseBody.get("status");
                if (status != null && status == 200) {
                    log.info("[MobPush] 推送成功: target={}", target);
                    return true;
                } else {
                    log.error("[MobPush] 推送失败: target={}, status={}, error={}",
                            target, status, responseBody.get("error"));
                    return false;
                }
            } else {
                log.error("[MobPush] 推送失败: target={}, httpStatus={}", target, response.getStatusCode());
                return false;
            }
        } catch (Exception e) {
            log.error("[MobPush] 推送异常: target={}", target, e);
            return false;
        }
    }

    private String calculateSign(String jsonBody) {
        try {
            String data = jsonBody + mobPushConfig.getAppSecret();
            MessageDigest md = MessageDigest.getInstance("MD5");
            byte[] digest = md.digest(data.getBytes(StandardCharsets.UTF_8));
            StringBuilder sb = new StringBuilder();
            for (byte b : digest) {
                sb.append(String.format("%02x", b));
            }
            return sb.toString();
        } catch (Exception e) {
            log.error("[MobPush] 计算MD5 sign失败", e);
            return "";
        }
    }
}
