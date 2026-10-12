local route_prefix = KEYS[1]        -- 用户登录的机器信息
local login_status_prefix = KEYS[2] -- 用户登录状态
local channel_prefix = KEYS[3]      -- 用户登录 channelId
local uid = ARGV[1]                 -- 用户id
local channel_id = ARGV[2]          -- 断开连接的 channelId（ch08批B3(R10)；空串=强制清理，如服务停机）

-- ch08批B3(R10)：断连清理原子化——旧连接清理任务与新连接登入并发时，
-- 仅当 Redis 中登记的 channelId 与断开连接一致（即没有新连接接管）才执行清理，
-- 消除"重连窗口内新连接路由被旧连接清理任务误删"的竞态。
local current_channel = redis.call('HGET', channel_prefix, uid)
if channel_id ~= '' and current_channel and current_channel ~= channel_id then
  return 0
end

redis.call("HDEL", route_prefix, uid)
redis.call("HDEL", login_status_prefix, uid)
redis.call("HDEL", channel_prefix, uid)
return 1
