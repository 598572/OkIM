package com.xzll.social.controller;

import com.xzll.social.entity.mysql.HealthMedication;
import com.xzll.social.entity.mysql.SocialActivity;
import com.xzll.social.entity.mysql.SocialCircle;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.service.ActivityService;
import com.xzll.social.service.CircleService;
import com.xzll.social.service.MedicationService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-11 F3 im-social detail 族归属校验单测：
 * medication detail/update（round 4 实测记录劫持）、circle/detail、activity/detail
 * 必须限定资源属主本人，拒绝风格沿用 post/detail 既有模式。
 * 纯 Mockito + 匿名子类固定当前用户，不起 Spring 上下文。
 */
class SocialDetailOwnershipTest {

    private static final String OWNER = "111";      // 记录属主 A
    private static final String ATTACKER = "222";   // 越权用户 B

    private MedicationController medicationController;
    private MedicationService medicationService;
    private CircleController circleController;
    private CircleService circleService;
    private ActivityController activityController;
    private ActivityService activityService;

    @BeforeEach
    void setUp() {
        medicationService = mock(MedicationService.class);
        medicationController = new MedicationController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return OWNER;
            }
        };
        ReflectionTestUtils.setField(medicationController, "medicationService", medicationService);

        circleService = mock(CircleService.class);
        circleController = new CircleController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return OWNER;
            }
        };
        ReflectionTestUtils.setField(circleController, "circleService", circleService);

        activityService = mock(ActivityService.class);
        activityController = new ActivityController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return OWNER;
            }
        };
        ReflectionTestUtils.setField(activityController, "activityService", activityService);
    }

    private HealthMedication medicationOf(Long ownerUserId) {
        HealthMedication m = new HealthMedication();
        m.setId(10L);
        m.setUserId(ownerUserId);
        m.setMedicineName("阿莫西林");
        return m;
    }

    /** B 读 A 的用药记录 → 拒绝 */
    @Test
    void sec11f3_medicationDetailNonOwnerRejected() {
        ReflectionTestUtils.setField(medicationController, "medicationService", medicationService);
        when(medicationService.getMedicationById(10L)).thenReturn(medicationOf(111L));

        // 越权视角：把控制器当前用户固定为 ATTACKER 的匿名子类
        MedicationController attacker = new MedicationController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return ATTACKER;
            }
        };
        ReflectionTestUtils.setField(attacker, "medicationService", medicationService);

        WebBaseResponse<?> resp = attacker.getMedicationDetail(10L);

        assertNotEquals(1, resp.getCode());
    }

    /** A 读自己的用药记录 → 正常（回归守卫） */
    @Test
    void sec11f3_medicationDetailOwnerAllowed() {
        when(medicationService.getMedicationById(10L)).thenReturn(medicationOf(111L));

        WebBaseResponse<?> resp = medicationController.getMedicationDetail(10L);

        assertEquals(1, resp.getCode());
    }

    /** B 改 A 的用药记录 → 拒绝且不触发更新（防记录劫持） */
    @Test
    void sec11f3_medicationUpdateNonOwnerRejectedAndNotExecuted() {
        when(medicationService.getMedicationById(10L)).thenReturn(medicationOf(111L));

        MedicationController attacker = new MedicationController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return ATTACKER;
            }
        };
        ReflectionTestUtils.setField(attacker, "medicationService", medicationService);

        com.xzll.social.dto.AddMedicationAO ao = new com.xzll.social.dto.AddMedicationAO();
        ao.setId(10L);
        ao.setMedicineName("hacked");

        WebBaseResponse<?> resp = attacker.updateMedication(ao);

        assertNotEquals(1, resp.getCode());
        verify(medicationService, never()).updateMedication(any());
    }

    /** A 改自己的记录 → 正常，且更新对象的 userId 保持属主本人（不被改写） */
    @Test
    void sec11f3_medicationUpdateOwnerKeepsUserId() {
        when(medicationService.getMedicationById(10L)).thenReturn(medicationOf(111L));
        when(medicationService.updateMedication(any(HealthMedication.class))).thenReturn(true);

        com.xzll.social.dto.AddMedicationAO ao = new com.xzll.social.dto.AddMedicationAO();
        ao.setId(10L);
        ao.setMedicineName("布洛芬");

        WebBaseResponse<?> resp = medicationController.updateMedication(ao);

        assertEquals(1, resp.getCode());
        org.mockito.ArgumentCaptor<HealthMedication> captor =
                org.mockito.ArgumentCaptor.forClass(HealthMedication.class);
        verify(medicationService).updateMedication(captor.capture());
        assertEquals(111L, captor.getValue().getUserId());
    }

    /** B 读 A 创建的圈子 → 拒绝 */
    @Test
    void sec11f3_circleDetailNonOwnerRejected() {
        SocialCircle circle = new SocialCircle();
        circle.setId(20L);
        circle.setOwnerId(111L);
        when(circleService.getCircleById("20")).thenReturn(circle);

        CircleController attacker = new CircleController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return ATTACKER;
            }
        };
        ReflectionTestUtils.setField(attacker, "circleService", circleService);

        WebBaseResponse<?> resp = attacker.getCircleDetail(20L);

        assertNotEquals(1, resp.getCode());
    }

    /** 属主读自己的圈子 → 正常（回归守卫） */
    @Test
    void sec11f3_circleDetailOwnerAllowed() {
        SocialCircle circle = new SocialCircle();
        circle.setId(20L);
        circle.setOwnerId(111L);
        when(circleService.getCircleById("20")).thenReturn(circle);

        WebBaseResponse<?> resp = circleController.getCircleDetail(20L);

        assertEquals(1, resp.getCode());
    }

    /** B 读 A 创建的活动 → 拒绝 */
    @Test
    void sec11f3_activityDetailNonOwnerRejected() {
        SocialActivity activity = new SocialActivity();
        activity.setId(30L);
        activity.setUserId(111L);
        when(activityService.getActivityById("30")).thenReturn(activity);

        ActivityController attacker = new ActivityController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return ATTACKER;
            }
        };
        ReflectionTestUtils.setField(attacker, "activityService", activityService);

        WebBaseResponse<?> resp = attacker.getActivityDetail(30L);

        assertNotEquals(1, resp.getCode());
    }

    /** 属主读自己的活动 → 正常（回归守卫） */
    @Test
    void sec11f3_activityDetailOwnerAllowed() {
        SocialActivity activity = new SocialActivity();
        activity.setId(30L);
        activity.setUserId(111L);
        when(activityService.getActivityById("30")).thenReturn(activity);

        WebBaseResponse<?> resp = activityController.getActivityDetail(30L);

        assertEquals(1, resp.getCode());
    }

    /** medication 记录不存在 → 原有文案不变（回归守卫） */
    @Test
    void sec11f3_medicationDetailMissingRecordUnchanged() {
        when(medicationService.getMedicationById(99L)).thenReturn(null);

        WebBaseResponse<?> resp = medicationController.getMedicationDetail(99L);

        assertNotEquals(1, resp.getCode());
        verify(medicationService, never()).updateMedication(any());
        assertEquals("用药记录不存在", resp.getMsg());
    }
}
