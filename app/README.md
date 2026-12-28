# 简物 Tidy · 客户端（app/）

<p align="center">
  <strong>万物至简，生活 Tidy</strong><br>
  <em>Less stuff, tidy life</em>
</p>

---

## 简介

本目录是**简物 Tidy 的 Flutter 客户端**。采用「瘦客户端 + 自托管服务端」架构：App 本身不存数据，通过 REST API 连接自托管服务端（见仓库根目录 `server/`），数据（SQLite 库 + 图片）全部落在自己的 NAS/服务器上。

> 本项目基于 [wxnan/NestBack](https://github.com/wxnan/NestBack)（AGPL-3.0）改造并品牌化而来，复用其 Flutter UI 与交互设计。上游声明详见根目录 `THIRD_PARTY_NOTICES.md`。

## 功能概要

### 📦 物品管理
- **多家庭支持**：创建和管理多个家庭空间
- **层级空间**：多层级空间结构（房间 → 柜子 → 盒子）+ 待整理/回收站/垃圾桶特殊空间
- **智能录入**：AI 识图、AI 聊天、扫码录入、手动录入四种方式
- **滑动手势**：左滑复制/拆分，右滑消耗/补货
- **过期提醒**：自动追踪保质期，本地通知提前预警
- **标签分类**：灵活的分类和标签系统
- **二维码/条码**：ML Kit 本地扫码 + 物品二维码标签生成

### 👨‍👩‍👧 家庭协作（v6 起）
- **成员与角色**：屋主 / 编辑 / 只读三级；邀请码注册与加入（6 位 Crockford Base32，v1.13.12 起；兼容存量 4 位码，可撤销、可设有效期与次数）
- **家庭动态**：物品 / 空间 / 借还操作留痕，按行为与日期筛选；屋主或操作者本人可一键撤销（CAS 保护）
- **分工盘点**：按空间建盘点任务、批量分派成员、差异报告（多出 / 缺失 / 正常）
- **借出归还**：借给家庭成员、到期提醒、延期、归还（含丢失）与借还事件时间线
- **物品附件**：保修卡、发票等附件，随物品删除 / 跨家庭移动联动清理
- **搬家箱**：空间标记搬家箱 + 人读箱号（`BX-XXXX`），整树跨家庭转移
- **自定义属性**：实例级属性字典（文本 / 数字 / 日期 / 单选 / 多选 / 时长 / 链接），按分类绑定

### 📊 数据统计
- 物品总数、总价统计
- 过期/库存不足预警、待估值物品追踪
- 多维度饼图分析（按分类/房间/标签/成员）

### 🔧 进阶能力
- **AI 接入**：OpenAI 兼容 / 国产大模型 / 本地 Ollama，本机 Key 存手机本地、家庭 Key 存服务端（不进导出包）
- **导入导出**：CSV / 归档包导入导出（`csv` + `archive`）
- **多服务端**：支持配置多个服务端地址切换

## 技术栈

| 模块 | 选型 |
|:-----|:-----|
| 框架 | Flutter |
| 状态管理 | Provider |
| 网络层 | 自研 API 客户端（`http`）+ 统一错误处理 |
| 图表 | FL Chart |
| 手势交互 | flutter_slidable |
| 扫码/二维码 | Mobile Scanner (ML Kit) / qr_flutter |
| 本地通知 | flutter_local_notifications + timezone |
| 图片 | image_picker / flutter_image_compress / cached_network_image |
| 导入导出 | csv + archive |

## 项目结构

```
lib/
├── api/               # REST API 客户端（分资源封装 + 统一错误处理）
├── config/            # 服务端配置、环境常量
├── domain/            # 领域逻辑
├── models/            # 数据模型（与服务端 DTO 对应）
├── pages/             # 页面
│   ├── home/          # 首页
│   ├── space/         # 空间管理
│   ├── add/           # 录入（手动/AI 识图/AI 聊天/扫码）
│   ├── stats/         # 统计
│   ├── profile/       # 我的
│   ├── item/          # 物品详情
│   └── notification/  # 通知
├── providers/         # 状态管理
├── services/          # 业务服务（条码、通知、导入导出、备份等）
├── theme/             # Material 3 主题与设计令牌
├── utils/             # 工具类
└── widgets/           # 共享组件
```

## 构建与运行

```bash
# 开发调试
flutter run

# 出 release APK（仅 arm64，自用安装包；CI 会自动构建并挂到 GitHub Releases）
flutter build apk --release --target-platform android-arm64
```

要求 Flutter 3.50.2（与 CI pin 版本一致）。依赖以 `pubspec.lock` 为准入库，构建用 `flutter pub get --enforce-lockfile`。

## 应用截图

（界面沿用上游 NestBack 的 Flutter UI 血统；下列 5 张为改造初期留存，**仅供形态参考**，当前界面已迭代多轮，实际以真机为准。截图只覆盖首页 / 空间 / 录入 / 统计 / 我的五个一级入口，不随版本更新重拍。）

### 首页 / 空间
![首页](docs/images/首页.jpg) ![空间](docs/images/空间.jpg)

### 录入 / 统计 / 我的
![录入](docs/images/录入.jpg) ![统计](docs/images/统计.jpg) ![我的](docs/images/我的.jpg)

## 许可证

AGPL-3.0（随上游 NestBack）。详见根目录 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`。
