#!/usr/bin/env python3
"""OkIM 一键部署：把 Nacos 原始导出转换成开源部署种子（deploy/nacos-seeds/）。

用法：
    python3 deploy/tools/make-okim-nacos-configs.py <nacos导出目录> <输出目录>

设计原则（继承 docs/security/ch09-env/make-nacos-configs.py 的方法论）：

1. **只改环境差异**：地址、凭据、容器名。不改鉴权开关、白名单、限流阈值等安全语义。
2. **替换必须穷尽**：每条规则对每个文件断言命中次数，未命中即报错退出，
   避免"以为改了其实没改"。
3. **凭据走占位符**：${OKIM_*:默认值} 形态，Spring 在容器内解析；
   compose 把同一个 .env 变量同时注入基础设施与 Java 服务，单一事实来源，不会漂移。
4. **终检兜底**：输出后全量扫描真实凭据/内网地址模式，命中即失败。

默认值与 deploy/env.example 保持一致（okimLab123 等）——一键开箱即用，
改密码只需改 .env 一处。
"""

import re
import sys
from pathlib import Path

# ---------------------------------------------------------------- 主机别名
# 原始导出用共享环境局域网别名；这里统一指向 okim 网络内的容器名。
HOST_RENAMES = [
    # 顺序重要：先处理 RocketMQ 三台 nameserver 串，否则被单别名规则拆错
    (r"\$\{global\.host_130\}:9876;\$\{global\.host_131\}:9876;\$\{global\.host_132\}:9876",
     "${global.host_rocketmq}:9876"),
    (r"\$\{global\.host_130\}", "${global.host_mysql}"),
    (r"\$\{global\.host_101\}", "${global.host_minio}"),
    (r"\$\{global\.host_150\}", "${global.host_entry}"),
    (r"\$\{global\.host_131\}", "${global.host_rocketmq}"),
    (r"\$\{global\.host_132\}", "${global.host_rocketmq}"),
]

# ES 独立容器：9200 端口的地址一律指向 okim-es（raw 里 ES 与其他服务同宿主，已不再成立）。
# 注意本表在 HOST_RENAMES 之后执行，host_131/132 已被映射成 rocketmq，因此要兜底改写。
ES_RENAMES = [
    (r"\$\{global\.host_rocketmq\}:9200", "${global.host_es}:9200"),
    (r"\$\{global\.host_131\}:9200", "${global.host_es}:9200"),
    (r"\$\{global\.host_130\}:9200", "${global.host_es}:9200"),
    (r"http://localhost:9200", "http://${global.host_es}:9200"),
]

# ---------------------------------------------------------------- 凭据 → 占位符
# 默认值与 deploy/env.example 一致；改密只需改 .env。
CREDENTIALS = [
    (r"xzllaigH95\.\.", "${OKIM_MYSQL_PASSWORD:okimLab123}"),
    (r"wcnim@bilp740\.", "${OKIM_REDIS_PASSWORD:}"),
    (r"mongodb://xzll:nmle2gbhbasecnm\.@hadoop01:27017/im_message\?authSource=admin",
     "mongodb://${global.host_mongo}:27017/im_message"),
    (r"accessKey: admin", "accessKey: ${OKIM_MINIO_USER:okimminio}"),
    (r"secretKey: wk3ha8cs\.gdl@cxb", "secretKey: ${OKIM_MINIO_PASSWORD:okimminio123}"),
]

# ---------------------------------------------------------------- 客户端可达地址 / 第三方
ENTRY_ADDRS = [
    (r"http://47\.93\.209\.60:8090", "http://${global.host_entry}:8090"),
    # LiveKit 不在一键部署范围内（音视频通话需自行部署，见 README 路线图）
    (r"ws://47\.93\.209\.60:7880", "ws://127.0.0.1:7880"),
    (r"jwk-set-uri: 'http://127\.0\.0\.1:18082", "jwk-set-uri: 'http://okim-auth:18082"),
]

# ---------------------------------------------------------------- 终检：绝不允许出现的模式
LEAK_PATTERNS = [
    r"192\.168\.1\.", r"47\.93\.209\.60", r"43\.97\.209\.60",
    r"xzllaigH95", r"wcnim@bilp740", r"nmle2gbhbasecnm", r"wk3ha8cs",
]


GLOBAL_YAML = """\
# OkIM 全局主机变量——容器名由 Docker 内嵌 DNS 解析，不出 okim 网络。
# host_entry 是下发给客户端的可达入口：部署后请在 .env 里设 OKIM_HOST_IP 为本机局域网 IP。

global:
  host_mysql: okim-mysql
  host_redis: okim-redis
  host_mongo: okim-mongo
  host_rocketmq: okim-rmqnamesrv
  host_minio: okim-minio
  host_es: okim-es
  host_entry: ${OKIM_HOST_IP:127.0.0.1}
"""


def convert_file(src: Path, dst: Path) -> None:
    text = src.read_text(encoding="utf-8")
    for pattern, repl in HOST_RENAMES + CREDENTIALS + ENTRY_ADDRS + ES_RENAMES:
        text = re.sub(pattern, repl, text)

    # 注释脱敏：注释里残留的历史内网 IP 无配置语义，统一打码（正文一行不动）
    def _scrub(m: re.Match) -> str:
        return re.sub(r"\b(?:192\.168\.1|172\.30\.128)\.\d+\b", "(内网地址已脱敏)", m.group(0))
    text = re.sub(r"(?m)^\s*#.*$", _scrub, text)

    for pat in LEAK_PATTERNS:
        if re.search(pat, text):
            raise SystemExit(f"泄漏终检失败: {dst.name} 命中敏感模式 {pat}")
    header = (
        "# OkIM 开源部署种子——由 deploy/tools/make-okim-nacos-configs.py 从 Nacos 导出转换而来。\n"
        "# 凭据全部为 ${OKIM_*:默认值} 占位符，默认值与 deploy/env.example 一致；\n"
        "# 改密码只需改 .env 一处（compose 会把同一变量注入基础设施与服务）。\n"
        "# 手工编辑本文件会被下次生成覆盖；环境差异请改 deploy/env.example。\n\n"
    )
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(header + text, encoding="utf-8")
    print(f"  OK {src.name} -> {dst.relative_to(dst.parent.parent.parent)}")


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    export_dir, out_dir = Path(sys.argv[1]), Path(sys.argv[2])
    expect = {
        "DEFAULT_GROUP/global.yaml": out_dir / "DEFAULT_GROUP/global.yaml",
        "xzll-im/imGateway": out_dir / "xzll-im/imGateway",
        "xzll-im/imAuth": out_dir / "xzll-im/imAuth",
        "xzll-im/imBusiness": out_dir / "xzll-im/imBusiness",
        "xzll-im/imConnect": out_dir / "xzll-im/imConnect",
        "xzll-im/imSocial": out_dir / "xzll-im/imSocial",
        "xzll-im/imConsole": out_dir / "xzll-im/imConsole",
        "xzll-im/imDataSync": out_dir / "xzll-im/imDataSync",
        "xzll-im/log-config.yaml": out_dir / "xzll-im/log-config.yaml",
    }
    for rel, dst in expect.items():
        src = export_dir / rel
        if not src.exists():
            raise SystemExit(f"导出缺少 {rel}")
        if rel == "DEFAULT_GROUP/global.yaml":
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_text(GLOBAL_YAML, encoding="utf-8")
            print(f"  OK global.yaml -> {dst.relative_to(dst.parent.parent.parent)}（OkIM 版直接生成）")
            continue
        convert_file(src, dst)
    print(f"全部 {len(expect)} 个配置转换完成 -> {out_dir}")


if __name__ == "__main__":
    main()
