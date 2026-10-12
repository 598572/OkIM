local zset_key = KEYS[1]      -- C2C_MSG_RETRY_QUEUE (ZSet)

-- ch08批B3审查(P2-2) 部署实锤修复：积压 >8000（LUAI_MAXCSTACK）时 unpack 崩溃
-- （RedisException: too many results to unpack），认领永久失效。
-- 改为分块 ZREM：每块 500，杜绝栈上限；返回值仍为完整 msgId 列表（RESP multi-bulk 无此限制）。
local now = tonumber(ARGV[1])
local limit = tonumber(ARGV[2])

if limit == nil or limit <= 0 then
    return {}
end

local msg_ids = redis.call('ZRANGEBYSCORE', zset_key, 0, now, 'LIMIT', 0, limit)
if #msg_ids == 0 then
    return {}
end

local CHUNK = 500
for i = 1, #msg_ids, CHUNK do
    local chunk = {}
    local last = math.min(i + CHUNK - 1, #msg_ids)
    for j = i, last do
        chunk[#chunk + 1] = msg_ids[j]
    end
    redis.call('ZREM', zset_key, unpack(chunk))
end

return msg_ids
