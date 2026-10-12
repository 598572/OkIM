-- ch08 v17：批量删除重试条目 + 写"已送达墓碑"（TTL 120s）。
-- 语义与单条版一致：墓碑无条件写入（dack 即送达凭证），HEXISTS 命中才删。
-- 返回实际删除条数。

local zset_key = KEYS[1]      -- C2C_MSG_RETRY_QUEUE (ZSet)
local hash_key = KEYS[2]      -- C2C_MSG_RETRY_INDEX (Hash)
local tomb_prefix = KEYS[3]   -- C2C_MSG_RETRY_DELIVERED

local removed = 0
for i = 1, #ARGV do
    local msg_id = ARGV[i]
    redis.call('SET', tomb_prefix .. msg_id, '1', 'EX', 120)
    if redis.call('HEXISTS', hash_key, msg_id) == 1 then
        redis.call('ZREM', zset_key, msg_id)
        redis.call('HDEL', hash_key, msg_id)
        removed = removed + 1
    end
end
return removed
