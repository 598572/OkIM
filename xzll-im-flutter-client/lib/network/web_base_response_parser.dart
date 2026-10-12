/// 服务端 WebBaseResponse 统一解析结果。
///
/// [ok] 是否业务成功（code==1）；
/// [msg] 失败时的错误提示（成功时为 null）；
/// [data] 业务数据（body['data']，失败时为 null）。
typedef ParsedWebBaseResponse = ({bool ok, String? msg, dynamic data});

/// 统一解析服务端 WebBaseResponse 响应体（REQ-FIX-006/007）。
///
/// 服务端 im-auth/im-business/im-social 业务成败一律 HTTP 200 + body
/// `{"code": 1, "msg": "...", "data": ...}`，code==1 表示成功，
/// 其余 code（-200 业务失败 / -13 token 失效 / -23 等）均为失败。
///
/// 兜底约定（FIX-007）：
/// - 非 Map 响应体（空 body、纯字符串等）→ ok=false + msg='响应数据异常'，
///   不再让调用方 `data['msg']` 抛 NoSuchMethodError 被吞成「网络异常」；
/// - 失败时 msg 优先读服务端 `msg` 字段，兼容旧格式 `message` 字段，
///   非字符串或空串兜底为 '请求失败'。
ParsedWebBaseResponse parseWebBaseResponse(dynamic body) {
  if (body is! Map) {
    return (ok: false, msg: '响应数据异常', data: null);
  }
  final code = body['code'];
  if (code == 1) {
    return (ok: true, msg: null, data: body['data']);
  }
  final rawMsg = body['msg'] ?? body['message'];
  return (
    ok: false,
    msg: rawMsg is String && rawMsg.isNotEmpty ? rawMsg : '请求失败',
    data: null,
  );
}
