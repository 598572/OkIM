package com.xzll.business.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.xzll.business.entity.mysql.AssistantTask;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

import java.io.IOException;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * 个人 SSE 通道枢纽（A 批）。
 *
 * 职责：
 * - 管理 taskId → 订阅者（SseEmitter）；
 * - 首个订阅者到达时启动对 Python 执行事件流的代理线程（开发方案 §5.2 订阅执行事件）；
 * - 断流恢复：Python 侧快照（status + 已累积文本）经此转发，不要求逐 Token 精确回放；
 * - 个人结果只发给任务发起人：订阅前已由 Controller 校验任务归属。
 */
@Slf4j
@Service
public class AssistantSseHub {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    /** SSE 连接最长保持时间（毫秒）；到期客户端重连拿快照续传 */
    private static final long EMITTER_TIMEOUT_MS = 15 * 60 * 1000L;

    @Resource
    private AiServiceClient aiServiceClient;

    private static class Sink {
        final SseEmitter emitter;
        final String userId;

        Sink(SseEmitter emitter, String userId) {
            this.emitter = emitter;
            this.userId = userId;
        }
    }

    private static class TaskStream {
        final List<Sink> sinks = new CopyOnWriteArrayList<>();
        final AtomicBoolean proxyRunning = new AtomicBoolean(false);
        volatile Thread proxyThread;
    }

    private final Map<String, TaskStream> streams = new ConcurrentHashMap<>();

    /** 订阅任务事件流。调用方已完成任务归属校验。 */
    public SseEmitter subscribe(AssistantTask task) {
        SseEmitter emitter = new SseEmitter(EMITTER_TIMEOUT_MS);
        Sink sink = new Sink(emitter, task.getUserId());
        TaskStream stream = streams.computeIfAbsent(task.getId().toString(), k -> new TaskStream());
        stream.sinks.add(sink);

        Runnable cleanup = () -> {
            stream.sinks.remove(sink);
            if (stream.sinks.isEmpty()) {
                streams.remove(task.getId().toString(), stream);
                stopProxy(stream);
            }
        };
        emitter.onCompletion(cleanup);
        emitter.onTimeout(cleanup);
        emitter.onError(e -> cleanup.run());

        // 统一先发服务端快照（契约 §1）：重连/迟订阅/第二设备都能恢复到已保存状态
        try {
            String snapshot = MAPPER.writeValueAsString(buildSnapshot(task));
            emitter.send(SseEmitter.event().name("snapshot").data(snapshot));
        } catch (IOException e) {
            log.warn("发送快照失败 taskId={}", task.getId(), e);
        }

        // 终态任务：快照已带 result/error，直接关闭，不启动代理
        if (isTerminal(task.getStatus())) {
            emitter.complete();
            return emitter;
        }

        if (stream.proxyRunning.compareAndSet(false, true)) {
            startProxy(task.getId().toString(), stream);
        }
        return emitter;
    }

    /** 任务表快照：状态 + 代次 + 已保存结果/失败原因（断流恢复的权威来源） */
    private Map<String, Object> buildSnapshot(AssistantTask task) {
        Map<String, Object> snap = new java.util.HashMap<>();
        snap.put("taskId", task.getId().toString());
        snap.put("status", task.getStatus());
        snap.put("generation", task.getGeneration() == null ? 0 : task.getGeneration());
        snap.put("seq", 0);
        if (task.getResultJson() != null) {
            try {
                snap.put("result", MAPPER.readTree(task.getResultJson()));
            } catch (Exception e) {
                log.warn("快照结果解析失败 taskId={}", task.getId(), e);
            }
        }
        if (task.getErrorCode() != null || task.getErrorMsg() != null) {
            Map<String, Object> error = new java.util.HashMap<>();
            error.put("code", task.getErrorCode());
            error.put("message", task.getErrorMsg());
            error.put("retryable", false);
            snap.put("error", error);
        }
        return snap;
    }

    /** 回调落库后由任务服务调用：确保等待中的订阅者收到终态并关闭。 */
    public void completeTask(String taskId, String status, int generation) {
        TaskStream stream = streams.get(taskId);
        if (stream == null) {
            return;
        }
        try {
            String data = MAPPER.writeValueAsString(Map.of(
                    "taskId", taskId, "status", status, "generation", generation));
            for (Sink sink : stream.sinks) {
                try {
                    sink.emitter.send(SseEmitter.event().name("status").data(data));
                    sink.emitter.complete();
                } catch (Exception e) {
                    log.debug("关闭SSE失败（订阅端可能已断开） taskId={}", taskId);
                }
            }
        } catch (Exception e) {
            log.warn("completeTask 序列化失败 taskId={}", taskId, e);
        }
        streams.remove(taskId, stream);
        stopProxy(stream);
    }

    private void startProxy(String taskId, TaskStream stream) {
        Thread thread = new Thread(() -> {
            try {
                aiServiceClient.streamEvents(taskId, event -> {
                    String type = event[0];
                    String data = event[1];
                    for (Sink sink : List.copyOf(stream.sinks)) {
                        try {
                            sink.emitter.send(SseEmitter.event().name(type).data(data));
                        } catch (Exception e) {
                            stream.sinks.remove(sink);
                        }
                    }
                });
            } catch (Exception e) {
                log.warn("AI事件代理中断 taskId={}", taskId, e);
            } finally {
                stream.proxyRunning.set(false);
                // 代理结束后若无订阅者，清理；有订阅者但任务未终态：由回调/补查触发 completeTask
                if (stream.sinks.isEmpty()) {
                    streams.remove(taskId, stream);
                }
            }
        }, "assistant-sse-" + taskId);
        stream.proxyThread = thread;
        thread.setDaemon(true);
        thread.start();
    }

    private void stopProxy(TaskStream stream) {
        Thread t = stream.proxyThread;
        if (t != null && t.isAlive()) {
            t.interrupt();
        }
    }

    private static boolean isTerminal(String status) {
        return AssistantTask.STATUS_SUCCEEDED.equals(status)
                || AssistantTask.STATUS_FAILED.equals(status)
                || AssistantTask.STATUS_CANCELLED.equals(status);
    }
}
