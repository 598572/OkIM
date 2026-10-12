-- ch08 v17：删除重试条目并写"已送达墓碑"（TTL 120s）。
-- 墓碑保证：跨节点转发超时歧义下，源节点迟到的补登记不会复活已删除条目
-- （"已送达永不重推"不变量）。返回 1=本次删除；0=条目不存在（墓碑仍写入）。

local zset_key = KEYS[1]      -- C2C_MSG_RETRY_QUEUE (ZSet)
local hash_key = KEYS[2]      -- C2C_MSG_RETRY_INDEX (Hash)
local tomb_key = KEYS[3]      -- C2C_MSG_RETRY_DELIVERED:"..msgId

local msg_id = ARGV[1]

-- 墓碑无条件写入：dack 即送达凭证，无论条目当前是否存在（可能已被认领/过期）
redis.call('SET', tomb_key, '1', 'EX', 120)

if redis.call('HEXISTS', hash_key, msg_id) == 1 then
    redis.call('ZREM', zset_key, msg_id)
    redis.call('HDEL', hash_key, msg_id)
    return 1
end
return 0
