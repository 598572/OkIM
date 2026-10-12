package com.xzll.business.repository;

import com.xzll.business.entity.mongo.ImGroupMsgRecordMongo;
import org.springframework.data.domain.Pageable;
import org.springframework.data.mongodb.repository.MongoRepository;
import org.springframework.data.mongodb.repository.Query;
import org.springframework.stereotype.Repository;

import java.util.List;
import java.util.Optional;

/**
 * @Author: hzz
 * @Date: 2026/04/28
 * @Description: 群聊消息记录 MongoDB Repository
 */
@Repository
public interface ImGroupMsgRecordMongoRepository extends MongoRepository<ImGroupMsgRecordMongo, String> {

    Optional<ImGroupMsgRecordMongo> findByMsgId(String msgId);

    List<ImGroupMsgRecordMongo> findByChatIdOrderByMsgCreateTimeDesc(String chatId, Pageable pageable);

    List<ImGroupMsgRecordMongo> findByChatIdOrderByMsgCreateTimeAsc(String chatId, Pageable pageable);

    Optional<ImGroupMsgRecordMongo> findFirstByChatIdOrderByMsgCreateTimeDesc(String chatId);

    @Query("{'chatId': ?0, 'msgCreateTime': {$lt: ?1}}")
    List<ImGroupMsgRecordMongo> findByChatIdAndMsgCreateTimeLessThan(String chatId, Long msgCreateTime, Pageable pageable);

    @Query("{'chatId': ?0, 'msgCreateTime': {$gt: ?1}}")
    List<ImGroupMsgRecordMongo> findByChatIdAndMsgCreateTimeGreaterThan(String chatId, Long msgCreateTime, Pageable pageable);

    long countByChatId(String chatId);

    @Query("{'chatId': {$in: ?0}}")
    List<ImGroupMsgRecordMongo> findByChatIdIn(List<String> chatIds);

    Optional<ImGroupMsgRecordMongo> findByClientMsgId(String clientMsgId);

    @Query("{'chatId': ?0, 'msgId': {'$in': ?1}}")
    List<ImGroupMsgRecordMongo> findByChatIdAndMsgIdIn(String chatId, List<String> msgIds);
}
