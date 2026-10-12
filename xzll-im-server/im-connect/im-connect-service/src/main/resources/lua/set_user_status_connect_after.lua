local route_prefix = KEYS[1]         -- 用户登录的机器信息
local login_status_prefix = KEYS[2]  -- 用户登录状态
local channel_prefix = KEYS[3]       -- 用户登录 channelId（ch08批B3(R10) 断连原子清理用）
local uid = ARGV[1]
local ip_port = ARGV[2] -- 用户登录机器的ip端口
local status = ARGV[3]
local channel_id = ARGV[4] -- 本次连接的 channelId

redis.call('HSET', route_prefix, uid, ip_port)
redis.call('HSET', login_status_prefix, uid, status)
redis.call('HSET', channel_prefix, uid, channel_id)
return 1
