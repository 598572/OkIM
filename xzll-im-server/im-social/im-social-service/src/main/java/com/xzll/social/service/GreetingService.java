package com.xzll.social.service;

import com.baomidou.mybatisplus.extension.service.IService;
import com.xzll.social.entity.mysql.SocialGreeting;

import java.util.List;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 搭讪服务接口
 */
public interface GreetingService extends IService<SocialGreeting> {

    /**
     * 发送搭讪
     *
     * @param greeting 搭讪信息
     * @return 是否成功
     */
    boolean sendGreeting(SocialGreeting greeting);

    /**
     * 接受搭讪
     *
     * @param greetingId 搭讪ID
     * @param userId     接收者用户ID
     * @return 是否成功
     */
    boolean acceptGreeting(String greetingId, String userId);

    /**
     * 忽略搭讪
     *
     * @param greetingId 搭讪ID
     * @param userId     接收者用户ID
     * @return 是否成功
     */
    boolean ignoreGreeting(String greetingId, String userId);

    /**
     * 查询收到的搭讪列表
     *
     * @param userId      用户ID
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 搭讪列表
     */
    List<SocialGreeting> getReceivedGreetings(String userId, int currentPage, int pageSize);

    /**
     * 查询发出的搭讪列表
     *
     * @param userId      用户ID
     * @param currentPage 当前页码
     * @param pageSize    每页大小
     * @return 搭讪列表
     */
    List<SocialGreeting> getSentGreetings(String userId, int currentPage, int pageSize);
}
