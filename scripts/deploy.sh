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
    docker pull "$IMAGE"
    # compose 用户用 compose 重建（保持挂载/环境一致）；docker run 用户自行重建原命令
    if [ -f docker-compose.yml ]; then
      docker compose up -d --force-recreate
    else
      echo "当前目录无 docker-compose.yml，请用你原来的 docker run 命令重建容器。"
      exit 1
    fi
    echo "upgraded. 用 'sh $0 status' 验收。"
    ;;
  *)
    usage
    ;;
esac
