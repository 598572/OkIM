package com.xzll.business.service.impl;

import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * feat-call-robustness-quality 任务组 5（D6）：双挂断竞态真库集成测试。
 *
 * 验证目标（单测 mock 钉不住的部分）：MySQL 下「FOR UPDATE 锁定快照判定」能让两笔并发挂断
 * 串行化——后提交者在锁上看到前者已置 3，只有一方判定 COUNT(status=1) 归零并迁移 session 1→2。
 * 对照缺陷（im-review P1-3）：普通快照读（RR 隔离）互相看不到对方未提交的 1→3，双双误判
 * 「仍有人在线」，通话永久卡 status=1。
 *
 * 受控运行方式（默认跳过，不进常规测试基线）：
 *   1. 建隧道：ssh -L 13306:127.0.0.1:3306 root@192.168.1.130
 *   2. 设环境变量：IT_MYSQL_URL=jdbc:mysql://127.0.0.1:13306/xzll_im_db_0 \
 *                 IT_MYSQL_USER=<用户> IT_MYSQL_PASS=<密码>
 *   3. mvn -pl im-business/im-business-service test -Dtest=VideoCallForUpdateConcurrencyIT
 *   （凭据不入库，只从环境读）
 *
 * 边界说明：本用例直用 JDBC 复刻 endGroupCall 成员挂断分支的 SQL 形态（锁读→置 3→COUNT→CAS），
 * 验证的是 SQL 语义与隔离级别下的正确性；Java 编排路径由 VideoCallServiceImplTest 单测钉住。
 */
@EnabledIfEnvironmentVariable(named = "IT_MYSQL_URL", matches = ".+")
class VideoCallForUpdateConcurrencyIT {

    private static final String URL = System.getenv("IT_MYSQL_URL");
    private static final String USER = System.getenv("IT_MYSQL_USER");
    private static final String PASS = System.getenv("IT_MYSQL_PASS");
    private static final String CALL_ID = "it_" + System.currentTimeMillis();

    @BeforeAll
    static void prepareData() throws Exception {
        try (Connection c = conn()) {
            c.setAutoCommit(false);
            try (Statement st = c.createStatement()) {
            st.execute("DELETE FROM video_call_session WHERE call_id='" + CALL_ID + "'");
            st.execute("DELETE FROM video_call_member WHERE call_id='" + CALL_ID + "'");
            st.execute("INSERT INTO video_call_session (call_id, caller_id, room_name, media_type, scene, status) VALUES ('"
                    + CALL_ID + "', '1001', 'room_" + CALL_ID + "', 1, 2, 1)");
            st.execute("INSERT INTO video_call_member (call_id, user_id, role, status) VALUES ('" + CALL_ID + "', '2001', 2, 1)");
            st.execute("INSERT INTO video_call_member (call_id, user_id, role, status) VALUES ('" + CALL_ID + "', '2002', 2, 1)");
            c.commit();
            }
        }
    }

    @AfterAll
    static void cleanup() throws Exception {
        try (Connection c = conn()) {
            c.setAutoCommit(false);
            try (Statement st = c.createStatement()) {
            st.execute("DELETE FROM video_call_session WHERE call_id='" + CALL_ID + "'");
            st.execute("DELETE FROM video_call_member WHERE call_id='" + CALL_ID + "'");
            c.commit();
            }
        }
    }

    @Test
    void concurrentDoubleHangup_terminatesExactlyOnce() throws Exception {
        CountDownLatch start = new CountDownLatch(1);
        CountDownLatch done = new CountDownLatch(2);
        AtomicInteger sessionTerminated = new AtomicInteger();

        Runnable hangup = () -> {
            try (Connection c = conn()) {
                start.await();
                // 复刻 endGroupCall 成员挂断分支：锁读在线行（FOR UPDATE）
                int onlineAfterSelf;
                String selfId = Thread.currentThread().getName();
                c.setAutoCommit(false);
                try (PreparedStatement lock = c.prepareStatement(
                        "SELECT user_id FROM video_call_member WHERE call_id=? AND status=1 FOR UPDATE")) {
                    lock.setString(1, CALL_ID);
                    try (ResultSet rs = lock.executeQuery()) {
                        int remaining = 0;
                        boolean selfFound = false;
                        while (rs.next()) {
                            if (rs.getString(1).equals(selfId)) {
                                selfFound = true;
                            } else {
                                remaining++;
                            }
                        }
                        if (!selfFound) {
                            onlineAfterSelf = -1; // 本人已不在（前序判定边界）
                        } else {
                            // 置本人离开
                            try (PreparedStatement up = c.prepareStatement(
                                    "UPDATE video_call_member SET status=3, leave_time=NOW() WHERE call_id=? AND user_id=?")) {
                                up.setString(1, CALL_ID);
                                up.setString(2, selfId);
                                up.executeUpdate();
                            }
                            onlineAfterSelf = remaining;
                        }
                    }
                }
                if (onlineAfterSelf == 0) {
                    // CAS 1→2：仅最后一人（在锁上判定）迁移 session
                    try (PreparedStatement cas = c.prepareStatement(
                            "UPDATE video_call_session SET status=2, end_time=NOW() WHERE call_id=? AND status=1")) {
                        cas.setString(1, CALL_ID);
                        if (cas.executeUpdate() > 0) {
                            sessionTerminated.incrementAndGet();
                        }
                    }
                }
                c.commit();
            } catch (Exception e) {
                throw new RuntimeException(e);
            } finally {
                done.countDown();
            }
        };

        Thread t1 = new Thread(hangup, "2001");
        Thread t2 = new Thread(hangup, "2002");
        t1.start();
        t2.start();
        start.countDown();
        done.await();
        t1.join();
        t2.join();

        // 断言：恰好一次 session 1→2；两 member 均 3；无 status=1 残留
        org.junit.jupiter.api.Assertions.assertEquals(1, sessionTerminated.get(),
                "并发双挂断必须恰好判定一次「最后一人」，FOR UPDATE 串行化生效");
        try (Connection c = conn(); Statement st = c.createStatement()) {
            ResultSet rs = st.executeQuery("SELECT status FROM video_call_session WHERE call_id='" + CALL_ID + "'");
            org.junit.jupiter.api.Assertions.assertTrue(rs.next());
            org.junit.jupiter.api.Assertions.assertEquals(2, rs.getInt("status"), "session 最终已结束");
            rs = st.executeQuery("SELECT COUNT(*) FROM video_call_member WHERE call_id='" + CALL_ID + "' AND status=1");
            org.junit.jupiter.api.Assertions.assertTrue(rs.next());
            org.junit.jupiter.api.Assertions.assertEquals(0, rs.getInt(1), "无 status=1 残留");
            rs = st.executeQuery("SELECT COUNT(*) FROM video_call_member WHERE call_id='" + CALL_ID + "' AND status=3");
            org.junit.jupiter.api.Assertions.assertTrue(rs.next());
            org.junit.jupiter.api.Assertions.assertEquals(2, rs.getInt(1), "两名成员均已置 3");
        }
    }

    private static Connection conn() throws SQLException {
        Connection c = DriverManager.getConnection(URL, USER, PASS);
        return c;
    }
}
