package com.xzll.social.client;

import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.request.FriendListAO;
import com.xzll.common.pojo.response.FriendInfoVO;
import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;

import java.util.List;

/**
 * 跨服务好友查询通道：声明式调用 im-business 的 POST /api/friend/list。
 *
 * 鉴权穿透：FeignConfig#userContextRequestInterceptor 把当前请求的 X-User-Id
 * （网关注入）透传给 im-business，im-business 侧 BaseController 据此识别当前用户。
 * DTO 复用 im-common 的 FriendListAO/FriendInfoVO（im-social-service 已依赖 im-common），零新增 DTO。
 */
@FeignClient(name = "imBusiness")
public interface FriendClient {

    /**
     * 查询当前用户好友列表（分页，im-business 侧 pageSize 上限 100）。
     *
     * @param ao 分页参数（userId 由 im-business 从 X-User-Id 头取，body 中的值会被覆盖）
     * @return 好友列表
     */
    @PostMapping("/api/friend/list")
    WebBaseResponse<List<FriendInfoVO>> findFriendList(@RequestBody FriendListAO ao);
}
