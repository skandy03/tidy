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
| image_cropper | 图片裁剪（封面/头像） | BSD-3-Clause（Flutter 官方 plugins） |
| qr_flutter | 空间/物品二维码渲染 | BSD-3-Clause |
| xml | 条码/配置类 XML 解析 | MIT |
| file_selector | 跨平台文件选择 | BSD-3-Clause（Flutter 官方 plugins） |
| printing | 清单/标签 PDF 打印 | Apache-2.0 |
| pdf | PDF 生成 | Apache-2.0 |
| app_links | 深链（tidy:// 邀请码/配对链接） | BSD-3-Clause |
| flutter_blue_plus | 58mm 热敏标签 BLE 打印 | BSD-3-Clause |
| image | 客户端图像解码与缩放 | MIT |
| permission_handler | 运行时权限 | MIT |
| url_launcher / share_plus / package_info_plus / android_intent_plus / path_provider / path / collection | 系统集成与工具 | MIT / BSD-3-Clause |
| cupertino_icons | iOS 风格图标 | MIT |

以上均为 pub.dev 公开包，各自许可证以其仓库/包页面为准（表中为常见标注，如与包内 LICENSE 冲突以包内为准）。

### 3.1 随包字体：Noto Sans SC（SIL OFL-1.1）

`app/assets/fonts/NotoSansSC-Regular.ttf` 为 Google / Adobe 的 Noto Sans SC（思源黑体同源），
按 **SIL Open Font License 1.1** 分发；OFL 要求随字体一同分发许可证全文，故附录于此。
版权：Copyright 2014-2021 Adobe (http://www.adobe.com/)，Reserved Font Name 为 `Source`。

### 3.2 Android 平台与系统组件

| 组件 | 用途 | 许可证 |
| --- | --- | --- |
| AndroidX（Jetpack、Core、Lifecycle 等） | Android 平台支持库（随 Gradle 传递） | Apache-2.0 |
| Google ML Kit Barcode Scanning | 条码/二维码识别（mobile_scanner 传递依赖） | Google APIs Terms of Service |
| Google Play Services | ML Kit 运行时依赖 | Google APIs Terms of Service |

ML Kit 的条款与隐私说明见 https://developers.google.com/ml-kit/terms 。

## 4. 附录：SIL Open Font License 1.1 全文

```
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded,
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply to any
document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may include
source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical writer or
other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining a copy
of the Font Software, to use, study, copy, merge, embed, modify, redistribute,
and sell modified and unmodified copies of the Font Software, subject to the
following conditions:

1) Neither the Font Software nor any of its individual components, in
Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be included
either as stand-alone text files, human-readable headers or in the
appropriate machine-readable metadata fields within text or binary files as
long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any Modified
Version, except to acknowledge the contribution(s) of the Copyright
Holder(s) and the Author(s) or with their explicit written permission.

5) The Font Software, modified or unmodified, in part or in whole, must be
distributed entirely under this license, and must not be distributed under
any other license. The requirement for fonts to remain under this license
does not apply to any document created using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are not
met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF COPYRIGHT, PATENT,
TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE COPYRIGHT HOLDER BE LIABLE
FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, INCLUDING ANY GENERAL, SPECIAL,
INDIRECT, INCIDENTAL, OR CONSEQUENTIAL DAMAGES, WHETHER IN AN ACTION OF
CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF THE USE OR INABILITY TO USE
THE FONT SOFTWARE OR FROM OTHER DEALINGS IN THE FONT SOFTWARE.
```

## 5. 本项目自身的许可证

tidy 以 **AGPL-3.0** 发行（`LICENSE` 文件）。选择 AGPL-3.0 的原因：客户端基于 AGPL-3.0 的 NestBack 修改，衍生存续上的一致性要求；服务端亦统一采用 AGPL-3.0。
