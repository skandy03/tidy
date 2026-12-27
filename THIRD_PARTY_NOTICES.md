# THIRD_PARTY_NOTICES — 第三方组件声明

本文声明 tidy 项目所依赖的上游项目与第三方库及其许可证。tidy 自身采用 **GNU Affero General Public License v3.0（AGPL-3.0）**，全文见仓库根目录 [LICENSE](LICENSE)。

## 1. 上游项目：NestBack

> **重要说明**：上游 NestBack 的 LICENSE 为 **AGPL-3.0**（仓库 https://github.com/wxnan/NestBack 的 LICENSE 文件）。部分早期材料中"上游为 MIT"的说法与实际不符，本文以上游仓库实际许可证为准。

tidy 客户端基于 [wxnan/NestBack](https://github.com/wxnan/NestBack)（**AGPL-3.0**）改造：

- 复用其 Flutter UI 与业务逻辑（房子/空间/物品三级结构、分类/标签/属性、AI 识图等）；
- 主要改造：把"数据存手机本地（Drift/SQLite）"改为"数据存自托管后端（FastAPI + SQLite + Docker）"，并通过 REST API 访问；
- 因客户端基于 AGPL-3.0 的 NestBack 修改，tidy 整体亦以 AGPL-3.0 发行（客户端与服务端一致），`app/pubspec.yaml` 的包名仍保留 `nestback` 以致谢上游。

AGPL-3.0 义务提示：自用不分发不触发开源义务；如分发客户端或对外提供网络服务（部署于公网服务器），需按 AGPL-3.0 向用户提供对应源代码（AGPL 第 13 条的远程网络交互条款）。

## 2. 后端（server/）第三方库

来自 `server/requirements.txt`：

| 库 | 用途 | 许可证 |
| --- | --- | --- |
| FastAPI (>=0.115) | Web 框架 | MIT |
| uvicorn[standard] (>=0.30) | ASGI 服务器 | BSD-3-Clause |
| SQLAlchemy (>=2.0) | ORM / 数据库访问 | MIT |
| PyJWT (>=2.9) | JWT 签发与校验 | MIT |
| bcrypt (>=4.0) | 密码哈希 | Apache-2.0 / ISC |
| python-multipart (>=0.0.9) | multipart/form-data 解析（登录表单、图片上传） | Apache-2.0 |
| Pillow (>=10.0) | 图片处理（exif_transpose、三档生成） | MIT-CMU（历史 HPND 许可条款见其源码分发） |
| httpx (>=0.27) | 家庭 AI 代理与图书服务的上游 HTTP 客户端 | BSD-3-Clause |

运行时基础镜像：`python:3.12-slim`（Docker 官方镜像，Python PSF 许可）。

## 3. 客户端（app/）主要 pub 依赖

来自 `app/pubspec.yaml`（版本号以 pubspec 实时为准，此处不硬编码以免过期）：

| 包 | 用途 | 许可证 |
| --- | --- | --- |
| http | REST API 请求 | BSD-3-Clause |
| cached_network_image + flutter_cache_manager | 图片三档拉取与本地缓存（支持 Bearer 头） | MIT |
| image_picker | 拍照/选图 | MIT（Flutter 官方 plugins，BSD-3-Clause） |
| flutter_image_compress | 客户端上传前压缩 | MIT |
| provider | 状态管理 | MIT |
| flutter_slidable | 列表滑动操作 | MIT |
| fl_chart | 统计图表 | MIT |
| uuid | 客户端生成 uuid 主键 | MIT |
| intl | 本地化/日期格式化 | BSD-3-Clause |
| shared_preferences | 服务器地址/token 持久化 | BSD-3-Clause（Flutter 官方 plugins） |
| flutter_local_notifications + timezone | 本地通知（保质期提醒） | BSD-3-Clause / MIT |
| mobile_scanner | 条形码扫描 | MIT |
| csv | CSV 导入导出 | MIT |
| archive | zip 打包/解包（备份与数据导入导出） | MIT |
| file_picker | 文件选取 | MIT |
| permission_handler | 运行时权限 | MIT |
| url_launcher / share_plus / package_info_plus / android_intent_plus / path_provider / path / collection | 系统集成与工具 | MIT / BSD-3-Clause |
| cupertino_icons | iOS 风格图标 | MIT |

以上均为 pub.dev 公开包，各自许可证以其仓库/包页面为准（表中为常见标注，如与包内 LICENSE 冲突以包内为准）。

## 4. 本项目自身的许可证

tidy 以 **AGPL-3.0** 发行（`LICENSE` 文件）。选择 AGPL-3.0 的原因：客户端基于 AGPL-3.0 的 NestBack 修改，衍生存续上的一致性要求；服务端亦统一采用 AGPL-3.0。
