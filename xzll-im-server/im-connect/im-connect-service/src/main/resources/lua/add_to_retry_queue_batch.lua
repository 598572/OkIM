-- ch08 v17：批量登记（含"已送达墓碑"检查，语义同单条版）。
-- ARGV = msgId,score,compressedValue 三元组展开；KEYS[3] = 墓碑 key 前缀。
-- 返回实际新增条数（墓碑命中/已存在不计入）。

local zset_key = KEYS[1]      -- C2C_MSG_RETRY_QUEUE (ZSet)
local hash_key = KEYS[2]      -- C2C_MSG_RETRY_INDEX (Hash)
local tomb_prefix = KEYS[3]   -- C2C_MSG_RETRY_DELIVERED

local added = 0
for i = 1, #ARGV, 3 do
    local msg_id = ARGV[i]
    local score = tonumber(ARGV[i + 1])
    local compressed_data = ARGV[i + 2]
    -- 墓碑命中：dack 已删过该条目（跨节点转发超时歧义的补登记），放弃
    if redis.call('EXISTS', tomb_prefix .. msg_id) == 0 then
        local ok = redis.call('ZADD', zset_key, 'NX', score, msg_id)
        if ok == 1 then
            redis.call('HSET', hash_key, msg_id, compressed_data)
            added = added + 1
        end
    end
end
return added
