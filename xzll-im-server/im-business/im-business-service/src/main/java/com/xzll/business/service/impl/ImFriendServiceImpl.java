package com.xzll.business.service.impl;

import cn.hutool.core.util.IdUtil;
import cn.hutool.json.JSONUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.google.common.collect.Lists;
import com.xzll.business.entity.mysql.ImFriendRelation;
import com.xzll.business.entity.mysql.ImFriendRequest;
import com.xzll.business.mapper.ImFriendRelationMapper;
import com.xzll.business.mapper.ImFriendRequestMapper;
import com.xzll.business.mapper.ImUserMapper;
import com.xzll.business.service.ImFriendService;
import com.xzll.business.service.FriendRequestPushService;
import com.xzll.business.service.ImC2CMsgRecordService;
import com.xzll.business.service.ImChatService;
import com.xzll.business.service.ChatListService;
import com.xzll.common.constant.ImConstant;
import com.xzll.common.constant.MsgFormatEnum;
import com.xzll.common.pojo.entity.ImUserDO;
import com.xzll.common.pojo.request.*;
import com.xzll.common.pojo.response.FriendInfoVO;
import com.xzll.common.pojo.response.FriendRequestVO;
import com.xzll.common.util.ChatIdUtils;
import com.xzll.common.util.msgId.SnowflakeIdService;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.CollectionUtils;
import org.springframework.util.StringUtils;

import jakarta.annotation.Resource;
import java.time.LocalDateTime;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;
import org.springframework.beans.factory.annotation.Value;

/**
 * @Author: hzz
 * @Date: 2024/09/17
 * @Description: 好友服务实现类
 */
@Service
@Slf4j
public class ImFriendServiceImpl implements ImFriendService {

    @Resource
    private ImFriendRequestMapper friendRequestMapper;

    @Resource
    private ImFriendRelationMapper friendRelationMapper;

    @Resource
    private ImUserMapper userMapper;

    @Resource
    private FriendRequestPushService friendRequestPushService;

    @Resource
    private SnowflakeIdService snowflakeIdService;

    @Resource
    private ImC2CMsgRecordService imC2CMsgRecordService;

    @Resource
    private ImChatService imChatService;

    @Resource
    private ChatListService chatListService;

    @Resource
    private com.xzll.common.utils.RedissonUtils redissonUtils;

    @Resource
    private com.xzll.business.service.UserFriendCacheService userFriendCacheService;

    // 文件服务基础URL配置
    @Value("${minio.file.upload.base-url:http://localhost:8080/im-business/api/file/}")
    private String fileBaseUrl;

    @Override
    @Transactional(propagation = Propagation.REQUIRED, rollbackFor = Exception.class)
    public String sendFriendRequest(FriendRequestSendAO ao) {
        log.info("发送好友申请_入参:{}", JSONUtil.toJsonStr(ao));

        try {
            // 1. 参数校验
            if (!StringUtils.hasText(ao.getFromUserId()) || !StringUtils.hasText(ao.getToUserId())) {
                log.error("发送好友申请失败，用户ID不能为空");
                throw new IllegalArgumentException("用户ID不能为空");
            }

            if (ao.getFromUserId().equals(ao.getToUserId())) {
                log.error("发送好友申请失败，不能向自己发送好友申请");
                throw new IllegalArgumentException("不能向自己发送好友申请");
            }

            // 2. 检查是否已经是好友
            if (isAlreadyFriend(ao.getFromUserId(), ao.getToUserId())) {
                log.error("发送好友申请失败，{}和{}已经是好友关系", ao.getFromUserId(), ao.getToUserId());
                throw new IllegalArgumentException("你们已经是好友了");
            }

            // 3. 检查是否已有待处理的申请
            ImFriendRequest existingRequest = getExistingPendingRequest(ao.getFromUserId(), ao.getToUserId());
            if (existingRequest != null) {
                log.error("发送好友申请失败，{}向{}的好友申请已存在且待处理", ao.getFromUserId(), ao.getToUserId());
                throw new IllegalArgumentException("已发送过好友申请，请等待对方处理");
            }

            // 4. 创建好友申请记录
            String requestId = java.util.UUID.randomUUID().toString(); // 使用标准UUID格式（带横杠）
            ImFriendRequest friendRequest = new ImFriendRequest();
            friendRequest.setRequestId(requestId);
            friendRequest.setFromUserId(ao.getFromUserId());
            friendRequest.setToUserId(ao.getToUserId());
            friendRequest.setRequestMessage(ao.getRequestMessage() != null ? ao.getRequestMessage() : "");
            friendRequest.setStatus(0); // 0-待处理
            friendRequest.setCreateTime(LocalDateTime.now());
            friendRequest.setUpdateTime(LocalDateTime.now());

            int insertResult = friendRequestMapper.insert(friendRequest);
            
            if (insertResult > 0) {
                log.info("发送好友申请成功，申请ID:{}, 从{}到{}", requestId, ao.getFromUserId(), ao.getToUserId());
                
                // 推送好友申请消息
                try {
                    ImUserDO fromUser = getUserById(ao.getFromUserId());
                    friendRequestPushService.pushFriendRequest(friendRequest, fromUser);
                } catch (Exception e) {
                    log.error("推送好友申请消息失败，申请ID:{}", requestId, e);
                    // 推送失败不影响主流程
                }
                
                return requestId;
            } else {
                log.error("发送好友申请失败，数据库插入失败");
                throw new RuntimeException("发送好友申请失败");
            }

        } catch (Exception e) {
            log.error("发送好友申请异常", e);
            throw e;
        }
    }

    @Override
    @Transactional(propagation = Propagation.REQUIRED, rollbackFor = Exception.class)
    public boolean handleFriendRequest(FriendRequestHandleAO ao) {
        log.info("处理好友申请_入参:{}", JSONUtil.toJsonStr(ao));

        try {
            // 1. 参数校验
            if (!StringUtils.hasText(ao.getRequestId()) || !StringUtils.hasText(ao.getUserId())) {
                log.error("处理好友申请失败，申请ID或用户ID不能为空");
                throw new IllegalArgumentException("申请ID或用户ID不能为空");
            }

            if (ao.getHandleResult() == null || (ao.getHandleResult() != 1 && ao.getHandleResult() != 2)) {
                log.error("处理好友申请失败，处理结果只能是1(同意)或2(拒绝)");
                throw new IllegalArgumentException("处理结果只能是1(同意)或2(拒绝)");
            }

            // 2. 查询好友申请记录
            LambdaQueryWrapper<ImFriendRequest> queryWrapper = Wrappers.lambdaQuery(ImFriendRequest.class)
                    .eq(ImFriendRequest::getRequestId, ao.getRequestId());
            ImFriendRequest friendRequest = friendRequestMapper.selectOne(queryWrapper);

            if (friendRequest == null) {
                log.error("处理好友申请失败，申请记录不存在，申请ID:{}", ao.getRequestId());
                throw new IllegalArgumentException("好友申请记录不存在");
            }

            // 3. 验证操作权限（只有被申请人可以处理）
            if (!friendRequest.getToUserId().equals(ao.getUserId())) {
                log.error("处理好友申请失败，{}无权处理申请{}", ao.getUserId(), ao.getRequestId());
                throw new IllegalArgumentException("您无权处理此好友申请");
            }

            // 4. 检查申请状态
            if (friendRequest.getStatus() != 0) {
                log.error("处理好友申请失败，申请已被处理，当前状态:{}", friendRequest.getStatus());
                throw new IllegalArgumentException("该好友申请已被处理");
            }

            // 5. 更新申请状态
            friendRequest.setStatus(ao.getHandleResult());
            friendRequest.setHandleTime(LocalDateTime.now());
            friendRequest.setUpdateTime(LocalDateTime.now());

            int updateResult = friendRequestMapper.updateById(friendRequest);
            if (updateResult <= 0) {
                log.error("处理好友申请失败，更新申请状态失败");
                throw new RuntimeException("处理好友申请失败");
            }

            // 6. 如果同意申请，建立好友关系
            if (ao.getHandleResult() == 1) {
                boolean createResult = createFriendRelation(friendRequest.getFromUserId(), friendRequest.getToUserId());
                if (!createResult) {
                    log.error("处理好友申请失败，建立好友关系失败");
                    throw new RuntimeException("建立好友关系失败");
                }
                log.info("好友申请处理成功，{}和{}成为好友", friendRequest.getFromUserId(), friendRequest.getToUserId());

                // 6.1 发送好友通过系统消息，创建会话
                try {
                    sendFriendAcceptedSystemMessage(friendRequest.getFromUserId(), friendRequest.getToUserId());
                } catch (Exception e) {
                    log.error("发送好友通过系统消息失败，fromUserId:{}, toUserId:{}", friendRequest.getFromUserId(), friendRequest.getToUserId(), e);
                }
            } else {
                log.info("好友申请被拒绝，申请ID:{}", ao.getRequestId());
            }

            // 7. 推送处理结果给申请人
            try {
                ImUserDO fromUser = getUserById(friendRequest.getFromUserId());
                ImUserDO toUser = getUserById(friendRequest.getToUserId());
                friendRequestPushService.pushFriendRequestHandleResult(friendRequest, fromUser, toUser);
            } catch (Exception e) {
                log.error("推送好友申请处理结果失败，申请ID:{}", ao.getRequestId(), e);
                // 推送失败不影响主流程
            }

            return true;

        } catch (Exception e) {
            log.error("处理好友申请异常", e);
            throw e;
        }
    }

    @Override
    public List<FriendRequestVO> findFriendRequestList(FriendRequestListAO ao) {
        log.info("查询好友申请列表_入参:{}", JSONUtil.toJsonStr(ao));

        try {
            // 1. 参数校验和设置默认值
            if (!StringUtils.hasText(ao.getUserId())) {
                log.error("查询好友申请列表失败，用户ID不能为空");
                throw new IllegalArgumentException("用户ID不能为空");
            }

            if (ao.getCurrentPage() == null || ao.getCurrentPage() <= 0) {
                ao.setCurrentPage(1);
            }
            if (ao.getPageSize() == null || ao.getPageSize() <= 0) {
                ao.setPageSize(20);
            }
            if (ao.getPageSize() > 100) {
                ao.setPageSize(100);
            }

            // 2. 构建查询条件
            LambdaQueryWrapper<ImFriendRequest> queryWrapper = Wrappers.lambdaQuery(ImFriendRequest.class);
            
            if (ao.getRequestType() == 1) {
                // 我发出的申请
                queryWrapper.eq(ImFriendRequest::getFromUserId, ao.getUserId());
            } else {
                // 我收到的申请（默认）
                queryWrapper.eq(ImFriendRequest::getToUserId, ao.getUserId());
            }

            queryWrapper.orderByDesc(ImFriendRequest::getCreateTime);

            // 3. 分页查询
            Page<ImFriendRequest> page = new Page<>(ao.getCurrentPage(), ao.getPageSize());
            Page<ImFriendRequest> resultPage = friendRequestMapper.selectPage(page, queryWrapper);

            if (CollectionUtils.isEmpty(resultPage.getRecords())) {
                log.info("用户{}的好友申请列表为空", ao.getUserId());
                return Lists.newArrayList();
            }

            // 4. 获取相关用户信息
            List<String> userIds = Lists.newArrayList();
            for (ImFriendRequest request : resultPage.getRecords()) {
                userIds.add(request.getFromUserId());
                userIds.add(request.getToUserId());
            }

            List<ImUserDO> userList = getUsersByIds(userIds);
            Map<String, ImUserDO> userMap = userList.stream()
                    .collect(Collectors.toMap(ImUserDO::getUserId, user -> user));

            // 5. 组装返回结果
            List<FriendRequestVO> result = resultPage.getRecords().stream()
                    .map(request -> {
                        FriendRequestVO vo = new FriendRequestVO();
                        vo.setRequestId(request.getRequestId());
                        vo.setFromUserId(request.getFromUserId());
                        vo.setToUserId(request.getToUserId());
                        vo.setRequestMessage(request.getRequestMessage());
                        vo.setStatus(request.getStatus());
                        vo.setStatusText(getStatusText(request.getStatus()));
                        vo.setHandleTime(request.getHandleTime());
                        vo.setCreateTime(request.getCreateTime());

                        // 设置申请人信息
                        ImUserDO fromUser = userMap.get(request.getFromUserId());
                        if (fromUser != null) {
                            vo.setFromUserName(fromUser.getUserFullName());
                            vo.setFromUserAvatar(fromUser.getHeadImage());
                        }

                        return vo;
                    })
                    .collect(Collectors.toList());

            log.info("查询好友申请列表成功，用户ID:{}, 返回{}条记录", ao.getUserId(), result.size());
            return result;

        } catch (Exception e) {
            log.error("查询好友申请列表异常", e);
            throw e;
        }
    }

    @Override
    public List<FriendInfoVO> findFriendList(FriendListAO ao) {
        log.info("查询好友列表_入参:{}", JSONUtil.toJsonStr(ao));

        try {
            // 1. 参数校验和设置默认值
            if (!StringUtils.hasText(ao.getUserId())) {
                log.error("查询好友列表失败，用户ID不能为空");
                throw new IllegalArgumentException("用户ID不能为空");
            }

            if (ao.getCurrentPage() == null || ao.getCurrentPage() <= 0) {
                ao.setCurrentPage(1);
            }
            if (ao.getPageSize() == null || ao.getPageSize() <= 0) {
                ao.setPageSize(20);
            }
            if (ao.getPageSize() > 100) {
                ao.setPageSize(100);
            }

            // 2. 查询好友关系
            LambdaQueryWrapper<ImFriendRelation> queryWrapper = Wrappers.lambdaQuery(ImFriendRelation.class)
                    .eq(ImFriendRelation::getUserId, ao.getUserId())
                    .eq(ImFriendRelation::getDelFlag, false) // 未删除
                    .orderByDesc(ImFriendRelation::getCreateTime);

            Page<ImFriendRelation> page = new Page<>(ao.getCurrentPage(), ao.getPageSize());
            Page<ImFriendRelation> resultPage = friendRelationMapper.selectPage(page, queryWrapper);

            if (CollectionUtils.isEmpty(resultPage.getRecords())) {
                log.info("用户{}的好友列表为空", ao.getUserId());
                return Lists.newArrayList();
            }

            // 3. 获取好友用户信息
            List<String> friendIds = resultPage.getRecords().stream()
                    .map(ImFriendRelation::getFriendId)
                    .collect(Collectors.toList());

            List<ImUserDO> friendUsers = getUsersByIds(friendIds);
            Map<String, ImUserDO> userMap = friendUsers.stream()
                    .collect(Collectors.toMap(ImUserDO::getUserId, user -> user));

            // 在线状态：按登录路由 hash 批量判定。
            // 路由字段是 Redisson 默认编码写入的二进制串（实锤 \x03<uid>\xb0），
            // 必须用默认编码读（与 SmartGrpcClientManager.getHash 一致），StringCodec 读必全 miss
            Map<String, String> onlineRoutesTmp;
            try {
                onlineRoutesTmp = redissonUtils.batchGetHash(
                        ImConstant.RedisKeyConstant.ROUTE_PREFIX, friendIds);
            } catch (Exception e) {
                log.warn("批量查询好友在线路由失败，默认全部离线: {}", e.getMessage());
                onlineRoutesTmp = Map.of();
            }
            final Map<String, String> onlineRoutes = onlineRoutesTmp;

            // 4. 组装返回结果
            List<FriendInfoVO> result = resultPage.getRecords().stream()
                    .map(relation -> {
                        FriendInfoVO vo = new FriendInfoVO();
                        vo.setFriendId(relation.getFriendId());
                        vo.setRemark(relation.getRemark());
                        vo.setBlackFlag(relation.getBlackFlag());
                        vo.setCreateTime(relation.getCreateTime());

                        // 设置好友用户信息
                        ImUserDO friendUser = userMap.get(relation.getFriendId());
                        if (friendUser != null) {
                            vo.setFriendName(friendUser.getUserName());
                            vo.setFriendFullName(friendUser.getUserFullName());
                            
                            // 转换头像路径为完整访问URL（短链接）
                            if (StringUtils.hasText(friendUser.getHeadImage())) {
                                String shortCode = generateShortCode(friendUser.getHeadImage());
                                String fullAvatarUrl = fileBaseUrl + "s/" + shortCode;
                                vo.setFriendAvatar(fullAvatarUrl);
                                log.debug("好友头像URL转换 - 用户ID: {}, 原路径: {}, 短码: {}, 完整URL: {}", 
                                    friendUser.getUserId(), friendUser.getHeadImage(), shortCode, fullAvatarUrl);
                            } else {
                                vo.setFriendAvatar(null);
                            }
                            
                            vo.setFriendSex(friendUser.getSex());
                            vo.setPersonSign(friendUser.getPersonSign());
                            // user-status-sync：展示状态服务端定调——
                            // 连接离线一律归一为「离线(5)」；连接在线透出原始
                            // 手动状态（null 按 0=在线）。online 保持连接原语。
                            Integer displayStatus = friendUser.getUserStatus();
                            if (displayStatus == null) displayStatus = 0;
                            boolean online = onlineRoutes.containsKey(relation.getFriendId());
                            if (!online) displayStatus = 5;
                            vo.setOnline(online);
                            vo.setUserStatus(displayStatus);
                        } else {
                            // 复核-P2：好友关系存在但用户表缺行（数据不一致/已删用户）——
                            // online 保持原语义（路由判定），不因移入分支内变 null
                            vo.setOnline(onlineRoutes.containsKey(relation.getFriendId()));
                        }

                        return vo;
                    })
                    .collect(Collectors.toList());

            log.info("查询好友列表成功，用户ID:{}, 返回{}条记录", ao.getUserId(), result.size());
            return result;

        } catch (Exception e) {
            log.error("查询好友列表异常", e);
            throw e;
        }
    }

    @Override
    @Transactional(propagation = Propagation.REQUIRED, rollbackFor = Exception.class)
    public boolean deleteFriend(String userId, String friendId) {
        log.info("删除好友，用户ID:{}, 好友ID:{}", userId, friendId);

        try {
            // 删除双向好友关系
            boolean result1 = deleteFriendRelation(userId, friendId);
            boolean result2 = deleteFriendRelation(friendId, userId);

            boolean success = result1 && result2;
            if (success) {
                // CH7W-057：好友关系从 Redis 缓存移除（user:friends:）
                userFriendCacheService.removeFriendFromCache(userId, friendId);
                log.info("删除好友成功，用户ID:{}, 好友ID:{}", userId, friendId);
            } else {
                log.error("删除好友失败，用户ID:{}, 好友ID:{}", userId, friendId);
            }

            return success;

        } catch (Exception e) {
            log.error("删除好友异常", e);
            throw e;
        }
    }

    @Override
    @Transactional(propagation = Propagation.REQUIRED, rollbackFor = Exception.class)
    public boolean blockFriend(String userId, String friendId, boolean blackFlag) {
        log.info("{}好友，用户ID:{}, 好友ID:{}", blackFlag ? "拉黑" : "取消拉黑", userId, friendId);

        try {
            LambdaQueryWrapper<ImFriendRelation> queryWrapper = Wrappers.lambdaQuery(ImFriendRelation.class)
                    .eq(ImFriendRelation::getUserId, userId)
                    .eq(ImFriendRelation::getFriendId, friendId)
                    .eq(ImFriendRelation::getDelFlag, false);

            ImFriendRelation relation = friendRelationMapper.selectOne(queryWrapper);
            if (relation == null) {
                log.error("{}好友失败，好友关系不存在", blackFlag ? "拉黑" : "取消拉黑");
                throw new IllegalArgumentException("好友关系不存在");
            }

            relation.setBlackFlag(blackFlag);
            relation.setUpdateTime(LocalDateTime.now());

            int updateResult = friendRelationMapper.updateById(relation);
            boolean success = updateResult > 0;

            if (success) {
                log.info("{}好友成功，用户ID:{}, 好友ID:{}", blackFlag ? "拉黑" : "取消拉黑", userId, friendId);
            } else {
                log.error("{}好友失败，用户ID:{}, 好友ID:{}", blackFlag ? "拉黑" : "取消拉黑", userId, friendId);
            }

            return success;

        } catch (Exception e) {
            log.error("{}好友异常", blackFlag ? "拉黑" : "取消拉黑", e);
            throw e;
        }
    }

    @Override
    @Transactional(propagation = Propagation.REQUIRED, rollbackFor = Exception.class)
    public boolean updateFriendRemark(String userId, String friendId, String remark) {
        log.info("设置好友备注，用户ID:{}, 好友ID:{}, 备注:{}", userId, friendId, remark);

        try {
            // 只更新当前用户视角的一行（userId=当前用户, friendId=目标好友），非双向
            LambdaQueryWrapper<ImFriendRelation> queryWrapper = Wrappers.lambdaQuery(ImFriendRelation.class)
                    .eq(ImFriendRelation::getUserId, userId)
                    .eq(ImFriendRelation::getFriendId, friendId)
                    .eq(ImFriendRelation::getDelFlag, false);

            ImFriendRelation relation = friendRelationMapper.selectOne(queryWrapper);
            if (relation == null) {
                log.error("设置好友备注失败，好友关系不存在，用户ID:{}, 好友ID:{}", userId, friendId);
                throw new IllegalArgumentException("好友关系不存在");
            }

            // 空备注（null/空串/空白串）视为清除，置 null
            relation.setRemark(StringUtils.hasText(remark) ? remark : null);
            relation.setUpdateTime(LocalDateTime.now());

            int updateResult = friendRelationMapper.updateById(relation);
            boolean success = updateResult > 0;

            if (success) {
                log.info("设置好友备注成功，用户ID:{}, 好友ID:{}, 备注:{}", userId, friendId, remark);
            } else {
                log.error("设置好友备注失败，用户ID:{}, 好友ID:{}", userId, friendId);
            }

            return success;

        } catch (Exception e) {
            log.error("设置好友备注异常", e);
            throw e;
        }
    }

    /**
     * 检查是否已经是好友
     */
    private boolean isAlreadyFriend(String userId, String friendId) {
        LambdaQueryWrapper<ImFriendRelation> queryWrapper = Wrappers.lambdaQuery(ImFriendRelation.class)
                .eq(ImFriendRelation::getUserId, userId)
                .eq(ImFriendRelation::getFriendId, friendId)
                .eq(ImFriendRelation::getDelFlag, false);

        return friendRelationMapper.selectCount(queryWrapper) > 0;
    }

    /**
     * 获取已存在的待处理申请
     */
    private ImFriendRequest getExistingPendingRequest(String fromUserId, String toUserId) {
        LambdaQueryWrapper<ImFriendRequest> queryWrapper = Wrappers.lambdaQuery(ImFriendRequest.class)
                .eq(ImFriendRequest::getFromUserId, fromUserId)
                .eq(ImFriendRequest::getToUserId, toUserId)
                .eq(ImFriendRequest::getStatus, 0); // 待处理状态

        return friendRequestMapper.selectOne(queryWrapper);
    }

    /**
     * 创建双向好友关系
     */
    private boolean createFriendRelation(String userId1, String userId2) {
        try {
            // 创建 userId1 -> userId2 的关系
            ImFriendRelation relation1 = new ImFriendRelation();
            relation1.setUserId(userId1);
            relation1.setFriendId(userId2);
            relation1.setBlackFlag(false);
            relation1.setDelFlag(false);
            relation1.setCreateTime(LocalDateTime.now());
            relation1.setUpdateTime(LocalDateTime.now());

            // 创建 userId2 -> userId1 的关系
            ImFriendRelation relation2 = new ImFriendRelation();
            relation2.setUserId(userId2);
            relation2.setFriendId(userId1);
            relation2.setBlackFlag(false);
            relation2.setDelFlag(false);
            relation2.setCreateTime(LocalDateTime.now());
            relation2.setUpdateTime(LocalDateTime.now());

            int insert1 = friendRelationMapper.insert(relation1);
            int insert2 = friendRelationMapper.insert(relation2);

            boolean success = insert1 > 0 && insert2 > 0;
            if (success) {
                // CH7W-057：好友关系写入 Redis 缓存（user:friends:），供 im-connect 在线状态推送
                userFriendCacheService.addFriendToCache(userId1, userId2);
            }
            return success;

        } catch (Exception e) {
            log.error("创建好友关系失败，用户1:{}, 用户2:{}", userId1, userId2, e);
            return false;
        }
    }

    /**
     * 删除好友关系（标记删除）
     */
    private boolean deleteFriendRelation(String userId, String friendId) {
        try {
            LambdaQueryWrapper<ImFriendRelation> queryWrapper = Wrappers.lambdaQuery(ImFriendRelation.class)
                    .eq(ImFriendRelation::getUserId, userId)
                    .eq(ImFriendRelation::getFriendId, friendId);

            ImFriendRelation relation = friendRelationMapper.selectOne(queryWrapper);
            if (relation != null) {
                relation.setDelFlag(true);
                relation.setUpdateTime(LocalDateTime.now());
                return friendRelationMapper.updateById(relation) > 0;
            }

            return true; // 关系不存在也认为删除成功

        } catch (Exception e) {
            log.error("删除好友关系失败，用户ID:{}, 好友ID:{}", userId, friendId, e);
            return false;
        }
    }

    /**
     * 根据用户ID列表获取用户信息
     */
    private List<ImUserDO> getUsersByIds(List<String> userIds) {
        if (CollectionUtils.isEmpty(userIds)) {
            return Lists.newArrayList();
        }

        // 去重
        List<String> distinctUserIds = userIds.stream().distinct().collect(Collectors.toList());

        LambdaQueryWrapper<ImUserDO> queryWrapper = Wrappers.lambdaQuery(ImUserDO.class)
                .in(ImUserDO::getUserId, distinctUserIds);

        return userMapper.selectList(queryWrapper);
    }

    /**
     * 根据用户ID获取用户信息
     */
    private ImUserDO getUserById(String userId) {
        if (!StringUtils.hasText(userId)) {
            return null;
        }

        LambdaQueryWrapper<ImUserDO> queryWrapper = Wrappers.lambdaQuery(ImUserDO.class)
                .eq(ImUserDO::getUserId, userId);

        return userMapper.selectOne(queryWrapper);
    }

    /**
     * 获取状态文本
     */
    private String getStatusText(Integer status) {
        if (status == null) {
            return "未知";
        }

        switch (status) {
            case 0:
                return "待处理";
            case 1:
                return "已同意";
            case 2:
                return "已拒绝";
            case 3:
                return "已过期";
            default:
                return "未知";
        }
    }

    /**
     * 生成短码（Base64编码文件路径）
     */
    private String generateShortCode(String filePath) {
        return java.util.Base64.getEncoder().encodeToString(filePath.getBytes());
    }

    /**
     * 好友申请通过后，发送系统消息并创建会话
     * 使双方会话列表自动出现该会话，无需手动从通讯录发起聊天
     */
    private void sendFriendAcceptedSystemMessage(String fromUserId, String toUserId) {
        log.info("发送好友通过系统消息，fromUserId:{}, toUserId:{}", fromUserId, toUserId);

        String msgId = snowflakeIdService.generateSimpleMessageId();
        String chatId = ChatIdUtils.buildC2CChatId(ImConstant.DEFAULT_BIZ_TYPE, Long.parseLong(fromUserId), Long.parseLong(toUserId));
        long currentTime = System.currentTimeMillis();

        C2CSendMsgAO systemMsg = new C2CSendMsgAO();
        systemMsg.setMsgId(msgId);
        systemMsg.setChatId(chatId);
        systemMsg.setFromUserId(fromUserId);
        systemMsg.setToUserId(toUserId);
        systemMsg.setMsgFormat(MsgFormatEnum.SYSTEM_MSG.getCode());
        systemMsg.setMsgContent("你们已成为好友，可以开始聊天了");
        systemMsg.setMsgCreateTime(currentTime);
        systemMsg.setClientMsgId(java.util.UUID.randomUUID().toString());

        com.xzll.business.service.C2CSaveResult saved = imC2CMsgRecordService.saveC2CMsg(systemMsg);
        if (!saved.isPersisted()) {
            log.error("保存好友通过系统消息到MongoDB失败，chatId:{}, msgId:{}", chatId, msgId);
            return;
        }

        try {
            imChatService.saveOrUpdateC2CChat(systemMsg);
        } catch (Exception e) {
            log.error("创建好友会话记录失败，chatId:{}", chatId, e);
        }

        chatListService.updateChatListMetadata(fromUserId, chatId, msgId, fromUserId, currentTime);
        chatListService.updateChatListMetadata(toUserId, chatId, msgId, fromUserId, currentTime);

        log.info("好友通过系统消息发送成功，chatId:{}, msgId:{}", chatId, msgId);
    }
}
