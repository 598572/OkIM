package com.xzll.connect.service;


/**
 * @Author: hzz
 * @Date: 2024/5/30 15:56:57
 * @Description:
 */
public interface UserStatusManagerService {


    public void userConnectSuccessAfter(Integer status, String uidStr, String channelId);

    /**
     * ch08批B3(R10)：channelId 非空时做原子守卫（新连接接管则跳过清理）；空/null 表示强制清理。
     */
    public void userDisconnectAfter(String uid, String channelId);
}
