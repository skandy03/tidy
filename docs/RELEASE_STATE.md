# 发版台账（RELEASE_STATE）

> 记录每个 tag 的 commit、构建 run、资产与注意点。新版本发完由 `scripts/release.py` 流程补一行。

| 版本 | 日期 | commit | run | 资产 | 备注 |
|---|---|---|---|---|---|
| v1.7.1 | 2026-12-05 | — | — | tidy-v1.7.1-arm64.apk | 历史补录 |
| v1.7.2 | 2026-12-06 | — | — | tidy-v1.7.2-arm64.apk | 历史补录 |
| v1.7.3 | 2026-12-06 | — | — | tidy-v1.7.3-arm64.apk | 历史补录；启动页对勾 bug 自本版引入（v1.7.5 修复） |
| v1.7.4 | 2026-12-07 | b81db7ac01→46 版本提交 | 48035854428 | tidy-v1.7.4-arm64.apk (37MB) | C1-C5 计划批次；AI 导入 snake/camel 修复 |
| v1.7.5 | 2026-12-08 | d3d6c3d487 | 48053788868 | tidy-v1.7.5-arm64.apk (37MB) | 图标黄金比定稿 + 启动页修复 + 面壁 Key 下线 |
| v1.7.6 | 2026-12-08 | e21cd81847 | 48059648044 | tidy-v1.7.6-arm64.apk (37MB) | 点检第一梯队：路径穿越/数量原子化/时区/删家庭清流水；**服务端需重新部署** |
| v1.7.7 | 2026-12-08 | 26b3ee5bb3 | 48067173888 | tidy-v1.7.7-arm64.apk (37MB) | 同空间同名/同条码查重（三入口）+ CSV 导入服务端化单事务 + 导入 ISO 日期解析修复 |
| v1.7.8 | 2026-12-08 | 19d6479998 | 48071128044 | tidy-v1.7.8-arm64.apk (37MB) | N5/T1/N6 小修 + CHANGELOG 硬门禁 + scripts/release.py 收敛 + 文档口径 + Flutter 契约测试；**本版起由统一脚本发版** |

## 发版流程（当前）

1. 补 `CHANGELOG.md` 的 `## vX.Y.Z` 段落（**硬门禁**：CI 找不到段落直接红，无兜底文案）
2. bump `app/pubspec.yaml` `version: X.Y.Z+N`，提交推送
3. `python scripts/release.py X.Y.Z`（环境变量 `GITHUB_TOKEN`）——自动校验版本一致 → tag → Release → 构建 → 轮询 → 资产核对
4. 服务端有改动时：NAS 重新拉镜像部署

## 历史说明

- v1.7.1~v1.7.3 的 commit/run 记录散落在工作区 `_release_v17*.log`，未回填完整；如需追溯以日志文件为准
