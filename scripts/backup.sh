#!/bin/sh
# tidy 数据备份（D1）：停容器 → tar 打包数据目录 → 起容器 → 只留最近 14 份。
# 用法： sh backup.sh [数据目录] [保留份数]
#   数据目录默认 /volume1/docker/tidy（群晖示例，按你的 compose 挂载改）
#   保留份数默认 14
# cron 示例（每天 03:30）：
#   30 3 * * * sh /volume1/docker/tidy-scripts/backup.sh /volume1/docker/tidy 14 >> /volume1/docker/tidy-scripts/backup.log 2>&1

set -eu

DATA_DIR="${1:-/volume1/docker/tidy}"
KEEP="${2:-14}"
CONTAINER="${3:-tidy}"
BACKUP_DIR="$(dirname "$DATA_DIR")/tidy-backups"
STAMP="$(date +%F-%H%M)"
OUT="$BACKUP_DIR/tidy-backup-$STAMP.tar.gz"

mkdir -p "$BACKUP_DIR"

echo "[$(date '+%F %T')] stopping $CONTAINER ..."
docker stop "$CONTAINER" >/dev/null

echo "[$(date '+%F %T')] packing $DATA_DIR -> $OUT ..."
tar czf "$OUT" -C "$(dirname "$DATA_DIR")" "$(basename "$DATA_DIR")"

echo "[$(date '+%F %T')] starting $CONTAINER ..."
docker start "$CONTAINER" >/dev/null

# 轮转：只留最近 KEEP 份
ls -1t "$BACKUP_DIR"/tidy-backup-*.tar.gz 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r old; do
  echo "[$(date '+%F %T')] rotating out: $old"
  rm -f "$old"
done

echo "[$(date '+%F %T')] done: $OUT ($(du -h "$OUT" | cut -f1))"
