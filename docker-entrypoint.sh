#!/bin/sh
# tidy 容器入口：SECRET_KEY 首启自动生成并持久化到 /data/.secret_key
# （存盘而不是每次随机，否则一重启所有人被踢下线）
set -e

DATA_DIR="${TIDY_DATA_DIR:-/app/data}"
KEY_FILE="$DATA_DIR/.secret_key"

mkdir -p "$DATA_DIR"

if [ -z "$SECRET_KEY" ]; then
  if [ -f "$KEY_FILE" ]; then
    echo "[entrypoint] 使用已有密钥 $KEY_FILE"
  else
    python -c "import secrets,sys; sys.stdout.write(secrets.token_hex(32))" > "$KEY_FILE"
    chmod 600 "$KEY_FILE" 2>/dev/null || true
    echo "[entrypoint] 已生成新密钥 $KEY_FILE"
  fi
  export SECRET_KEY="$(cat "$KEY_FILE")"
fi

exec uvicorn app.main:app --host 0.0.0.0 --port 8000 --workers 1
