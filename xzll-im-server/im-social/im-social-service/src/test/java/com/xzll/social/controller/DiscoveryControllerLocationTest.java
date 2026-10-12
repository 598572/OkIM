package com.xzll.social.controller;

import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.dto.UpdateLocationAO;
import com.xzll.social.service.DiscoveryService;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import java.math.BigDecimal;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.anyDouble;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 位置上报端点（POST /social/discovery/location）单测。
 *
 * 参照 im-business GroupControllerResponseTest 的写法：
 * 直接实例化 Controller（匿名子类覆盖 getCurrentUserIdWithValidation），
 * ReflectionTestUtils 注入 mock 的 DiscoveryService，不启 Spring 上下文。
 */
class DiscoveryControllerLocationTest {

    @Test
    void updateLocationShouldCallServiceWithTokenUserId() {
        DiscoveryService discoveryService = mock(DiscoveryService.class);
        when(discoveryService.updateUserLocation(eq("1001"), anyDouble(), anyDouble()))
                .thenReturn(true);

        DiscoveryController controller = new DiscoveryController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return "1001";
            }
        };
        ReflectionTestUtils.setField(controller, "discoveryService", discoveryService);

        UpdateLocationAO ao = new UpdateLocationAO();
        ao.setLng(new BigDecimal("116.397128"));
        ao.setLat(new BigDecimal("39.916527"));

        WebBaseResponse<Boolean> response = controller.updateUserLocation(ao);

        assertEquals(1, response.getCode());
        verify(discoveryService).updateUserLocation("1001", 116.397128, 39.916527);
    }

    @Test
    void updateLocationReturnsErrorWhenServiceFails() {
        DiscoveryService discoveryService = mock(DiscoveryService.class);
        when(discoveryService.updateUserLocation(eq("1001"), anyDouble(), anyDouble()))
                .thenReturn(false);

        DiscoveryController controller = new DiscoveryController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return "1001";
            }
        };
        ReflectionTestUtils.setField(controller, "discoveryService", discoveryService);

        UpdateLocationAO ao = new UpdateLocationAO();
        ao.setLng(new BigDecimal("116.397128"));
        ao.setLat(new BigDecimal("39.916527"));

        WebBaseResponse<Boolean> response = controller.updateUserLocation(ao);

        assertEquals(-200, response.getCode());
    }

    @Test
    void updateLocationRejectsWhenNotLoggedIn() {
        DiscoveryController controller = new DiscoveryController() {
            @Override
            protected String getCurrentUserIdWithValidation() {
                return null;
            }
        };

        UpdateLocationAO ao = new UpdateLocationAO();
        ao.setLng(new BigDecimal("116.397128"));
        ao.setLat(new BigDecimal("39.916527"));

        WebBaseResponse<Boolean> response = controller.updateUserLocation(ao);

        assertEquals(-200, response.getCode());
    }
}
