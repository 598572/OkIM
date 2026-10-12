-- ch08 v17：登记前检查"已送达墓碑"。
-- 跨节点转发超时歧义下，源节点补登记可能发生在目标节点已推送+已删除之后；
-- 墓碑（dack 删除时写入，TTL 120s）保证"已送达永不重推"。
-- 返回 -1=墓碑命中放弃登记；1=新入队；0=已存在。

local zset_key = KEYS[1]      -- C2C_MSG_RETRY_QUEUE (ZSet)
local hash_key = KEYS[2]      -- C2C_MSG_RETRY_INDEX (Hash)
local tomb_key = KEYS[3]      -- C2C_MSG_RETRY_DELIVERED (String, "del:"+msgId)

local compressed_data = ARGV[1]  -- LZ4压缩后的Base64数据
local score = ARGV[2]            -- 执行时间戳（字符串）
local msg_id = ARGV[3]           -- 消息ID

if redis.call('EXISTS', tomb_key) == 1 then
  return -1
end

local added = redis.call('ZADD', zset_key, 'NX', tonumber(score), msg_id)
if added == 1 then
  redis.call('HSET', hash_key, msg_id, compressed_data)
end

return added
