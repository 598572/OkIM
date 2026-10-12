# AI 服务镜像：宿主机 Python 太老（3.6.8），服务必须容器化部署。
FROM python:3.12-slim

WORKDIR /srv/app

# 131 runner 出口受限（国际方向不通）：pip 下载走国内 pypi 镜像（PIP_INDEX_URL 只管 pip；
# uv 的依赖索引已钉进 pyproject [[tool.uv.index]]，uv.lock 与之同源生成——
# 环境变量覆盖默认索引会让 lockfile --locked 校验挂掉，2026-10-08 流水线 288/289 实录）。
ENV PIP_INDEX_URL=https://mirrors.aliyun.com/pypi/simple/

# 先装依赖再拷代码，利用层缓存；uv 钉版（与 uv.lock 生成方同版，防 lock 格式漂移）
COPY pyproject.toml uv.lock ./
RUN pip install --no-cache-dir "uv==0.12.4" && uv sync --locked --no-dev

COPY app ./app

ENV PATH="/srv/app/.venv/bin:$PATH" \
    PYTHONUNBUFFERED=1

EXPOSE 8600
# API 进程（工厂模式）；worker 进程以独立容器/命令运行：python -m app.worker_main
CMD ["uvicorn", "app.main:create_app", "--factory", "--host", "0.0.0.0", "--port", "8600"]
