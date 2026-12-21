#!/bin/sh
# tidy 部署运维脚本（D4）：status / logs / restart / upgrade 四个子命令。
# 用法： sh deploy.sh <status|logs|restart|upgrade> [数据目录]
#   数据目录默认 /volume1/docker/tidy（与 docker-compose.yml 挂载一致时才需要传）

set -eu

CONTAINER="${CONTAINER:-tidy}"
IMAGE="ghcr.io/skandy03/tidy:latest"

usage() {
  echo "用法: sh $0 <status|logs|restart|upgrade>"
  echo "  status   容器状态 + 健康 + 数据目录占用"
  echo "  logs     跟踪容器日志（Ctrl+C 退出）"
  echo "  restart  重启容器"
  echo "  upgrade  拉新镜像并重建容器（数据在卷里，不丢）"
  exit 1
}

[ $# -ge 1 ] || usage

case "$1" in
  status)
    docker ps -a --filter "name=$CONTAINER" --format "table {{.Names}}\t{{.Status}}\t{{.Image}}"
    echo
    echo "healthcheck:"
    docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}  {{.State.Health.Output}}{{else}}(无 healthcheck 配置){{end}}' "$CONTAINER" 2>/dev/null || echo "容器未运行"
    echo
    echo "data dir:"
    du -sh "${2:-/volume1/docker/tidy}" 2>/dev/null || echo "(数据目录不可见，检查挂载路径)"
    ;;
  logs)
    docker logs -f --tail 100 "$CONTAINER"
    ;;
  restart)
    docker restart "$CONTAINER"
    echo "restarted: $CONTAINER"
    ;;
  upgrade)
    # S0-B3：升级安全网——升级前先备份 + 记录旧镜像 ID；拉新后轮询 healthy，
    # 失败自动把 latest 标回旧镜像并重建容器，避免"升级失败 = 服务半途停止 + 无旧包可退"。
    # v1.11.7：`docker compose up` 失败不再被 set -e 直接掐死（此前 up 失败会跳过
    # 回滚块直接退出），包进 if ! 使其走 rollback；回滚仅提示数据恢复命令，不自动改库。
    DATA_DIR="${2:-/volume1/docker/tidy}"
    SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
    OLD_ID=$(docker inspect --format '{{.Image}}' "$CONTAINER" 2>/dev/null || echo "")
    BACKUP_DIR="$(dirname "$DATA_DIR")/tidy-backups"

    # 回滚：latest 标回旧镜像并重建容器；数据恢复仅提示，不自动执行（避免误恢复）。
    rollback() {
      echo "回滚：把 latest 标回旧镜像并重建容器 ..." >&2
      if [ -n "$OLD_ID" ]; then
        docker tag "$OLD_ID" "$IMAGE"
        docker compose up -d --force-recreate
        echo "已回滚到旧镜像 $OLD_ID，用 'sh $0 status' 确认。" >&2
      else
        echo "无旧镜像 ID 可回滚，请手动处理。" >&2
      fi
      LATEST_BACKUP=$(ls -1t "$BACKUP_DIR"/tidy-backup-*.tar.gz 2>/dev/null | head -1 || echo "")
      if [ -n "$LATEST_BACKUP" ]; then
        echo "如需恢复数据（含数据库）到升级前状态，请手动执行（本脚本不自动改库）：" >&2
        echo "  docker stop $CONTAINER && tar xzf '$LATEST_BACKUP' -C '$(dirname "$DATA_DIR")' && docker start $CONTAINER" >&2
      else
        echo "未找到 tidy-backups 备份，请确认备份目录 $BACKUP_DIR 后手动恢复。" >&2
      fi
      exit 1
    }

    echo "[1/4] 升级前备份 $DATA_DIR ..."
    sh "$SCRIPT_DIR/backup.sh" "$DATA_DIR" 14 "$CONTAINER" || {
      echo "备份失败，已中止升级（镜像未动、容器未停）。" >&2
      exit 1
    }

    echo "[2/4] 拉取新镜像 $IMAGE ..."
    if ! docker pull "$IMAGE"; then
      echo "拉镜像失败，镜像未改动，容器保持原状。" >&2
      exit 1
    fi

    echo "[3/4] 重建容器 ..."
    # compose 用户用 compose 重建（保持挂载/环境一致）；docker run 用户自行重建原命令
    if [ -f docker-compose.yml ]; then
      # v1.11.7：up 失败必须走 rollback，不能被 set -e 掐死
      if ! docker compose up -d --force-recreate; then
        echo "docker compose up 失败，触发回滚 ..." >&2
        rollback
      fi
    else
      echo "当前目录无 docker-compose.yml，请用你原来的 docker run 命令重建容器。" >&2
      exit 1
    fi

    echo "[4/4] 等 healthy（最多 120s）..."
    HEALTHY=0
    for i in $(seq 1 40); do
      st=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$CONTAINER" 2>/dev/null || echo none)
      echo "  [$i] $st"
      if [ "$st" = "healthy" ]; then HEALTHY=1; break; fi
      if [ "$st" = "unhealthy" ]; then break; fi
      sleep 3
    done

    if [ "$HEALTHY" != "1" ]; then
      echo "新版本未达 healthy，自动回滚 ..." >&2
      docker logs --tail 40 "$CONTAINER" >&2 2>/dev/null || true
      rollback
    fi
    echo "upgraded. 用 'sh $0 status' 验收。"
    ;;
  *)
    usage
    ;;
esac
