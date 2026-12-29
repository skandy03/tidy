#!/bin/sh
# tidy 数据备份（D1）：停容器 → tar 打包数据目录 → 起容器 → 只留最近 14 份。
# 用法： sh backup.sh [数据目录] [保留份数]
#   数据目录默认 /volume1/docker/tidy（群晖示例，按你的 compose 挂载改）
#   保留份数默认 14
# cron 示例（每天 03:30）：
#   30 3 * * * sh /volume1/docker/tidy-scripts/backup.sh /volume1/docker/tidy 14 >> /volume1/docker/tidy-scripts/backup.log 2>&1

set -eu

# v1.13.15 G2：备份包含数据库与密钥，权限收紧到仅属主可读写
umask 077

DATA_DIR="${1:-/volume1/docker/tidy}"
KEEP="${2:-14}"
# v1.13.15 G2：正整数校验（拒绝 0 / 负数 / 非数字），必须早于任何 docker stop 与备份轮转
case "$KEEP" in
  ''|*[!0-9]*)
    echo "[$(date '+%F %T')] 无效的保留份数 KEEP=$KEEP（须为正整数）" >&2
    exit 1
    ;;
esac
if [ "$KEEP" -lt 1 ]; then
  echo "[$(date '+%F %T')] 无效的保留份数 KEEP=$KEEP（须 >= 1）" >&2
  exit 1
fi
CONTAINER="${3:-tidy}"
BACKUP_DIR="$(dirname "$DATA_DIR")/tidy-backups"
STAMP="$(date +%F-%H%M)"
OUT="$BACKUP_DIR/tidy-backup-$STAMP.tar.gz"
# 先写临时文件再原子改名：避免半成品 .tar.gz 参与后续轮转排序或被误用
OUT_TMP="$BACKUP_DIR/.tidy-backup-$STAMP.tar.gz.tmp.$$"

# S0-B3：trap 兜底——stop 之后若 tar 失败/磁盘满/被中断，容器必须被起回来，
# 否则 NAS 上服务会停在 stopped 状态。只用 EXIT trap：SIGINT/TERM 未捕获时
# shell 退出同样会触发它，且正常结束时 STOPPED=0 不会重复 start。
STOPPED=0
restore_container() {
  if [ "$STOPPED" = "1" ]; then
    echo "[$(date '+%F %T')] 异常退出，正在恢复容器 $CONTAINER ..." >&2
    docker start "$CONTAINER" >/dev/null 2>&1 || true
    STOPPED=0
  fi
}
trap restore_container EXIT

mkdir -p "$BACKUP_DIR"

# v1.13.8：停机后整目录打包，天然覆盖 tidy.db-wal/-shm，无需额外 WAL checkpoint
# （本脚本不执行 checkpoint 命令；若改用单文件拷贝，请先手动 PRAGMA wal_checkpoint(TRUNCATE)）。
echo "[$(date '+%F %T')] stopping $CONTAINER ..."
docker stop "$CONTAINER" >/dev/null
STOPPED=1

echo "[$(date '+%F %T')] packing $DATA_DIR -> $OUT ..."
tar czf "$OUT_TMP" -C "$(dirname "$DATA_DIR")" "$(basename "$DATA_DIR")"
mv -f "$OUT_TMP" "$OUT"

echo "[$(date '+%F %T')] starting $CONTAINER ..."
docker start "$CONTAINER" >/dev/null
STOPPED=0

# 轮转：只留最近 KEEP 份
ls -1t "$BACKUP_DIR"/tidy-backup-*.tar.gz 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r old; do
  echo "[$(date '+%F %T')] rotating out: $old"
  rm -f "$old"
done

echo "[$(date '+%F %T')] done: $OUT ($(du -h "$OUT" | cut -f1))"
