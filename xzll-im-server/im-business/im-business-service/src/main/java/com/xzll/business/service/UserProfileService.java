package com.xzll.business.service;

import com.xzll.common.pojo.request.UpdateUserProfileAO;
import com.xzll.common.pojo.response.UserProfileVO;

/**
 * 用户个人信息服务接口
 */
public interface UserProfileService {

    /**
     * 根据用户ID获取用户个人信息
     * @param userId 用户ID（业务ID，不是主键）
     * @return 用户个人信息
     */
    UserProfileVO getUserProfileByUserId(String userId);

    /**
     * 更新用户个人信息
     * @param userId 用户ID
     * @param updateAO 更新参数
     * @return 更新后的用户信息
     */
    UserProfileVO updateUserProfile(String userId, UpdateUserProfileAO updateAO);

    /**
     * 更新用户头像URL
     * @param userId 用户ID
     * @param avatarUrl 头像URL
     * @return 是否更新成功
     */
    boolean updateUserAvatar(String userId, String avatarUrl);

    /**
     * 把库内 head_image 原始值转换为可直接访问的短码 URL。
     * CH7W-050：合并转发头像此前下发裸相对路径，客户端直拼文件接口会被网关
     * 鉴权拦截（HTTP 200 + JSON code=-13 假成功），预览页头像必挂；这里统一转
     * fileBaseUrl + "s/&lt;base64&gt;" 网关白名单格式（与 getUserProfileByUserId 同源）。
     * @param rawHeadImage im_user.head_image 原始值（相对路径或历史完整 URL）
     * @return 可访问 URL；入参空白时返回空串
     */
    String buildAvatarAccessUrl(String rawHeadImage);
}
