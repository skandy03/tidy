# tidy server 容器镜像
# 构建：docker build -t tidy .（NAS 上推荐直接拉 GHCR 镜像，见 docs/DEPLOY.md）
FROM python:3.12-slim@sha256:df5f432ededef71dda688441d1e57f631b2427541ac6cce5cf65da41745d3f76

ENV PYTHONUNBUFFERED=1 \
    TZ=Asia/Shanghai \
    TIDY_DATA_DIR=/app/data

WORKDIR /app/server

COPY server/requirements.lock.txt .
RUN pip install --no-cache-dir --require-hashes -r requirements.lock.txt

COPY server/ .
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh && mkdir -p /app/data

# 容器自检：/api/health 通才算起来
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
  CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/api/health', timeout=4).status==200 else 1)"

EXPOSE 8000
ENTRYPOINT ["docker-entrypoint.sh"]
