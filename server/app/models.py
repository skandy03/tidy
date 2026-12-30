"""SQLAlchemy 模型 — 从 NestBack Drift schema (v17) 翻译。

映射原则：
- 主键保持 TEXT uuid（客户端生成，服务端沿用）
- 图片字段 imagePath -> image_file（存服务端文件名，原图 uuid.jpg）
- 分类/标签/属性 v17 语义：全局共享，name 唯一（不再按 house 隔离）
- Items.customAttributes 原样保留（NestBack 复用该字段存 'warranty' 标记）
- Items.tags 保留逗号拼接冗余串（对齐客户端现有逻辑）
- 所有业务表预留 owner_id（V1 单管理员不过滤，为多用户协作预留升级路径）
"""
import uuid
from datetime import datetime

from sqlalchemy import (
    Boolean,
    Float,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .database import Base
from .timeutil import utc_now_naive


def _uuid() -> str:
    return str(uuid.uuid4())


def _now() -> datetime:
    return utc_now_naive()


# ---------- 用户（服务端新增，NestBack 无用户体系） ----------

class User(Base):
    __tablename__ = "users"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    username: Mapped[str] = mapped_column(String(50), unique=True, index=True)
    email: Mapped[str | None] = mapped_column(String(255), unique=True, nullable=True)
    hashed_password: Mapped[str] = mapped_column(String(255))
    nickname: Mapped[str | None] = mapped_column(String(50), nullable=True)
    # v6 权限撤销：改角色/移除成员时 +1，旧 JWT 立即失效（决策 4-A）
    token_version: Mapped[int] = mapped_column(Integer, default=0)
    # v7 服务端头像：images 三档的原图文件名（<uuid>.webp），NULL 回退首字母
    avatar_file: Mapped[str | None] = mapped_column(String(200), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)


# ---------- NestBack 12 表中的 10 张（AiProviders/AiModels 留在客户端） ----------

class House(Base):
    __tablename__ = "houses"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    name: Mapped[str] = mapped_column(String(100))
    is_default: Mapped[bool] = mapped_column(Boolean, default=False)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)
    updated_at: Mapped[datetime] = mapped_column(default=_now, onupdate=_now)

    spaces: Mapped[list["Space"]] = relationship(
        back_populates="house", cascade="all, delete-orphan", passive_deletes=True
    )


class Space(Base):
    __tablename__ = "spaces"
    __table_args__ = (
        Index("idx_spaces_house", "house_id"),
        Index("idx_spaces_parent", "parent_id"),
        # v5 扫码短码：同家庭唯一（NULL 互不冲突，SQLite 唯一索引视 NULL 为相异）
        Index("uq_spaces_house_short_code", "house_id", "short_code", unique=True),
    )

    # 特殊空间类型：pending(待整理) / trash(垃圾桶) / recycle(回收站)，不可删除
    SPECIAL_TYPES = ("pending", "trash", "recycle")
    # v1.13.12 第 13 项：常规空间类型（schemas.SpaceType 白名单 = REGULAR_TYPES ∪ SPECIAL_TYPES）
    REGULAR_TYPES = ("room", "container", "sub_container")

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    house_id: Mapped[str] = mapped_column(ForeignKey("houses.id", ondelete="CASCADE"))
    name: Mapped[str] = mapped_column(String(100))
    icon: Mapped[str | None] = mapped_column(String(50), nullable=True)
    image_file: Mapped[str | None] = mapped_column(String(200), nullable=True)  # NestBack: imagePath
    parent_id: Mapped[str | None] = mapped_column(String(36), nullable=True)  # 顶级(房间)为 NULL
    type: Mapped[str] = mapped_column(String(20))  # room/container/sub_container/pending/trash/recycle
    position: Mapped[str | None] = mapped_column(String(200), nullable=True)
    default_category_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    # v5 扫码短码：4 位 Crockford Base32，服务端 bind-code 发码（客户端只读）
    short_code: Mapped[str | None] = mapped_column(String(8), nullable=True)
    # v10 搬家箱：is_box 标记 + box_no 人类可读箱号（不建唯一索引，冲突容忍）
    is_box: Mapped[bool] = mapped_column(Boolean, default=False)
    box_no: Mapped[str | None] = mapped_column(String(16), nullable=True)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)
    updated_at: Mapped[datetime] = mapped_column(default=_now, onupdate=_now)

    house: Mapped[House] = relationship(back_populates="spaces")


class Item(Base):
    __tablename__ = "items"
    __table_args__ = (
        Index("idx_items_house", "house_id"),
        Index("idx_items_space", "space_id"),
        Index("uq_items_house_short_code", "house_id", "short_code", unique=True),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    house_id: Mapped[str] = mapped_column(String(36))
    space_id: Mapped[str] = mapped_column(String(36))
    # v3: 进入回收站前的原位置（服务端管理，客户端只读），移出回收站后清空
    original_space_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    original_house_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    name: Mapped[str] = mapped_column(String(200))
    quantity: Mapped[int] = mapped_column(Integer, default=1)
    unit: Mapped[str] = mapped_column(String(20), default="个")
    # v12 M4：price 整数化——整数最小货币单位（分）+ 币种代码（默认 CNY）。
    # 对外 API/导出仍以「元」浮点表示（显式 /100），内部一律整数分防浮点误差（§10.1-1）。
    price: Mapped[int | None] = mapped_column(Integer, nullable=True)
    currency: Mapped[str | None] = mapped_column(String(8), nullable=True)  # ISO 4217，NULL 视为 CNY
    production_date: Mapped[datetime | None] = mapped_column(nullable=True)
    shelf_life: Mapped[int | None] = mapped_column(Integer, nullable=True)  # 天
    expire_date: Mapped[datetime | None] = mapped_column(nullable=True)
    category: Mapped[str | None] = mapped_column(String(100), nullable=True)
    category_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    subcategory_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    tags: Mapped[str | None] = mapped_column(Text, nullable=True)  # 逗号拼接（对齐客户端）
    image_file: Mapped[str | None] = mapped_column(String(200), nullable=True)  # NestBack: imagePath
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    custom_attributes: Mapped[str | None] = mapped_column(Text, nullable=True)  # NestBack 复用存 'warranty'
    barcode: Mapped[str | None] = mapped_column(String(50), nullable=True)
    brand: Mapped[str | None] = mapped_column(String(100), nullable=True)
    color: Mapped[str | None] = mapped_column(String(50), nullable=True)
    min_stock: Mapped[int | None] = mapped_column(Integer, nullable=True)
    storage_method: Mapped[str | None] = mapped_column(String(200), nullable=True)
    opened_date: Mapped[datetime | None] = mapped_column(nullable=True)
    purchase_date: Mapped[datetime | None] = mapped_column(nullable=True)
    warranty_months: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # v5 扫码短码：4 位 Crockford Base32，服务端 bind-code 发码（客户端只读）
    short_code: Mapped[str | None] = mapped_column(String(8), nullable=True)
    # v8 计数方式：qty(按数量，默认) / serial(逐件，借出时强制 quantity=1，§2.2 A6)
    tracking_mode: Mapped[str] = mapped_column(String(20), default="qty")
    creator_id: Mapped[str] = mapped_column(String(36))
    modifier_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)
    updated_at: Mapped[datetime] = mapped_column(default=_now, onupdate=_now)
    # v12 M1：软删时间（进回收站/垃圾桶写、恢复/移出清空），NULL=未删；
    # 与 updated_at 解耦——软删/恢复仅写 deleted_at、不动 updated_at，防 CAS 409（§10.1-4）。
    deleted_at: Mapped[datetime | None] = mapped_column(nullable=True)

    attributes: Mapped[list["ItemAttribute"]] = relationship(
        cascade="all, delete-orphan", passive_deletes=True
    )


class Category(Base):
    __tablename__ = "categories"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    # v17 起分类是全局字典：name 全局唯一，查询与唯一约束都不按 house_id 过滤。
    # v1.13.13 第 12 项（3-D.2）：house_id 是「仅记录不隔离」的幻影字段（仅写入时顺带落列，旧数据可空）。
    house_id: Mapped[str | None] = mapped_column(String(36), nullable=True)  # v17: 仅记录不隔离（幻影字段）
    name: Mapped[str] = mapped_column(String(100), unique=True)  # v17: 全局唯一
    icon: Mapped[str | None] = mapped_column(String(50), nullable=True)
    description: Mapped[str | None] = mapped_column(Text, nullable=True)  # 涵盖内容说明
    sort_order: Mapped[int] = mapped_column(Integer, default=0)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)


class Subcategory(Base):
    __tablename__ = "subcategories"
    __table_args__ = (UniqueConstraint("category_id", "name", name="uq_subcategory_cat_name"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    category_id: Mapped[str] = mapped_column(String(36))
    name: Mapped[str] = mapped_column(String(100))
    sort_order: Mapped[int] = mapped_column(Integer, default=0)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)


class Tag(Base):
    __tablename__ = "tags"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    # v17 起标签是全局字典；house_id 仅记录不隔离（幻影字段，同 Category）。
    house_id: Mapped[str | None] = mapped_column(String(36), nullable=True)  # v17: 仅记录不隔离（幻影字段）
    name: Mapped[str] = mapped_column(String(100), unique=True)  # v17: 全局唯一
    sort_order: Mapped[int] = mapped_column(Integer, default=0)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)


class Attribute(Base):
    __tablename__ = "attributes"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    # v17 起属性定义是全局字典；house_id 仅记录不隔离（幻影字段，同 Category）。
    house_id: Mapped[str | None] = mapped_column(String(36), nullable=True)  # v17: 仅记录不隔离（幻影字段）
    name: Mapped[str] = mapped_column(String(100), unique=True)  # v17: 全局唯一
    type: Mapped[str] = mapped_column(String(20))  # text/number/date/select 等
    hint: Mapped[str | None] = mapped_column(String(200), nullable=True)
    options: Mapped[str | None] = mapped_column(Text, nullable=True)  # JSON 数组
    required: Mapped[bool] = mapped_column(Boolean, default=False)
    sort_order: Mapped[int] = mapped_column(Integer, default=0)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)
    updated_at: Mapped[datetime] = mapped_column(default=_now, onupdate=_now)


class CategoryAttribute(Base):
    __tablename__ = "category_attributes"

    category_id: Mapped[str] = mapped_column(String(36), primary_key=True)
    attribute_id: Mapped[str] = mapped_column(String(36), primary_key=True)
    sort_order: Mapped[int] = mapped_column(Integer, default=0)


class ItemAttribute(Base):
    __tablename__ = "item_attributes"

    item_id: Mapped[str] = mapped_column(
        ForeignKey("items.id", ondelete="CASCADE"), primary_key=True
    )
    attribute_id: Mapped[str] = mapped_column(String(36), primary_key=True)
    value: Mapped[str | None] = mapped_column(Text, nullable=True)


class AppNotification(Base):
    __tablename__ = "app_notifications"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    title: Mapped[str] = mapped_column(String(200))
    body: Mapped[str] = mapped_column(Text)
    type: Mapped[str] = mapped_column(String(20), default="expire")
    item_id: Mapped[str | None] = mapped_column(String(36), nullable=True)  # 无 FK（对齐原设计）
    is_read: Mapped[bool] = mapped_column(Boolean, default=False)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)


class QuantityLog(Base):
    """数量变更流水（v4）：只追加不修改；物品物理删除时一并清理。"""

    __tablename__ = "quantity_logs"
    __table_args__ = (
        Index("idx_qty_logs_item", "item_id"),
        Index("idx_qty_logs_created", "created_at"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    item_id: Mapped[str] = mapped_column(String(36))  # 无 FK（对齐 AppNotification 做法）
    house_id: Mapped[str] = mapped_column(String(36))
    delta: Mapped[int] = mapped_column(Integer)
    before: Mapped[int] = mapped_column(Integer)
    after: Mapped[int] = mapped_column(Integer)
    source: Mapped[str] = mapped_column(String(20), default="manual")  # manual/barcode/ai/import
    created_at: Mapped[datetime] = mapped_column(default=_now)
    # v12 M2：流水归属实际操作者（写流水端点补 actor_id=current_user.id；历史行为 NULL 兼容）
    actor_id: Mapped[str | None] = mapped_column(String(36), nullable=True)


# ---------- v6 家庭共享协作：成员 / 邀请 / 动态留痕 ----------

class HouseMembership(Base):
    """家庭成员资格（v6）：家庭与用户的归属关系 + 三级角色。"""

    __tablename__ = "house_memberships"
    __table_args__ = (Index("uq_membership", "house_id", "user_id", unique=True),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    house_id: Mapped[str] = mapped_column(ForeignKey("houses.id", ondelete="CASCADE"))
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    role: Mapped[str] = mapped_column(String(20))  # owner / editor / viewer
    display_name: Mapped[str | None] = mapped_column(String(50), nullable=True)  # 家庭内显示名（如"妈妈"）
    joined_at: Mapped[datetime] = mapped_column(default=_now)
    # v12 M3：用户-家庭级默认标记（原 houses.is_default 是家庭级、多账号共属一家庭时共享歧义）；
    # 双读兼容一版：读 membership.is_default 优先、回退 houses.is_default（§10.1-3）
    is_default: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("0"))


class HouseInvite(Base):
    """邀请码（v6）：Base32 风格，全局命名空间 unique，72h 默认过期。

    与 spaces/items 短码同字母表但不同码池（决策 1：同字符集、不同命名空间与生命周期）。
    v1.13.12 第 1 项（M-6）：新码 6 位（INVITE_CODE_LEN），列宽放宽到 8 以兼容存量 4 位码。
    """

    __tablename__ = "house_invites"
    __table_args__ = (Index("uq_house_invites_code", "code", unique=True),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    code: Mapped[str] = mapped_column(String(8), index=True)
    house_id: Mapped[str] = mapped_column(ForeignKey("houses.id", ondelete="CASCADE"))
    role: Mapped[str] = mapped_column(String(20))  # editor / viewer
    expires_at: Mapped[datetime] = mapped_column()
    max_uses: Mapped[int] = mapped_column(Integer, default=1)
    used_count: Mapped[int] = mapped_column(Integer, default=0)
    used_at: Mapped[datetime | None] = mapped_column(nullable=True)  # 已加入回执
    used_by: Mapped[str | None] = mapped_column(String(36), nullable=True)  # 加入者 user_id
    created_by: Mapped[str] = mapped_column(String(36))
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(default=_now)


class HouseActivityLog(Base):
    """家庭动态留痕（v6）：best-effort 写入，主键自增保证 before 游标时间序。

    summary/target_name 写入时快照完整，成员改名/删号不 join 重算（决策 7）。
    """

    __tablename__ = "house_activity_logs"
    __table_args__ = (Index("idx_activity_house_time", "house_id", "created_at"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    house_id: Mapped[str] = mapped_column(ForeignKey("houses.id", ondelete="CASCADE"))
    user_id: Mapped[str] = mapped_column(String(36))  # 无 FK：署名随行快照，删号不影响历史
    action: Mapped[str] = mapped_column(String(30))  # item_add/item_update/item_delete/...
    target_type: Mapped[str] = mapped_column(String(20))  # item / space
    target_id: Mapped[str | None] = mapped_column(String(36), nullable=True)  # 删除后仅作跳转线索
    target_name: Mapped[str] = mapped_column(String(200))  # 删除前快照的名字
    summary: Mapped[str] = mapped_column(Text)  # 中文摘要句（展示唯一来源）
    meta: Mapped[str | None] = mapped_column(Text, nullable=True)  # JSON：移动/编辑旧值——供撤销
    is_undo: Mapped[bool] = mapped_column(Boolean, default=False)  # 撤销产生的日志不再可撤销
    created_at: Mapped[datetime] = mapped_column(default=_now)


class HouseAiConfig(Base):
    """家庭 AI 配置（v7）：单表 JSON blob，一户一行，Key 只落此表、永不下发。

    config_json 结构：{"providers":[...], "models":[...], "default_chat_model_id":...,
    "default_vision_model_id":...}；providers 内 api_key 明文存库（自用系统信任级别同 token）。
    不进 export 导出包（TABLES 不含本表），备份只在数据库层。
    """

    __tablename__ = "house_ai_config"

    house_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("houses.id", ondelete="CASCADE"), primary_key=True
    )
    config_json: Mapped[str] = mapped_column(Text, default="{}")
    # v9（v1.11.8 D2）：家庭 AI 每日配额上限（次/客户端本地自然日，缺省 UTC）。
    # NULL=环境变量 AI_DAILY_QUOTA 默认；0=不限；>0=上限。属 AI 专属设置，
    # 挂本表（Key 只落此表的家庭 AI 配置表），不进 config_json blob。
    ai_daily_quota: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # v11（v1.13.0，P2-5）：家庭可信配额日界时区（屋主可配）。NULL=跟随客户端请求偏移（B9 旧客户端兼容）。
    # 正值=UTC+（东八区 480）；范围 -840..840；屋主写、成员只读（B11）。挂本表（Key 只落此表），不进 export。
    tz_offset_minutes: Mapped[int | None] = mapped_column(Integer, nullable=True)
    updated_at: Mapped[datetime] = mapped_column(default=_now, onupdate=_now)
    updated_by: Mapped[str | None] = mapped_column(String(36), nullable=True)


class HouseBarcodeConfig(Base):
    """家庭公用扫码源配置（v10）：单表 JSON blob，一户一行，Key 只落此表。

    结构见 routers/barcode.py；Key 明文存库、读端点一律脱敏（占位串 "******"）。
    明确不进 export TABLES（同 house_ai_config），备份只在数据库层。
    """

    __tablename__ = "house_barcode_config"

    house_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("houses.id", ondelete="CASCADE"), primary_key=True
    )
    config_json: Mapped[str] = mapped_column(Text, default="{}")
    updated_at: Mapped[datetime] = mapped_column(default=_now, onupdate=_now)
    updated_by: Mapped[str | None] = mapped_column(String(36), nullable=True)


class AiDailyUsage(Base):
    """家庭 AI 每日用量（v9，v1.11.8 D2）：按 (house_id, 客户端本地自然日) 记一次调用成功。

    used v1.13.0 起由转发前条件 UPSERT 原子预占（limit>0 且 used<limit 才 +1），
    上游失败或解析失败由 _release_quota 扣回；上限读 house_ai_config.ai_daily_quota。
    配额按客户端本地自然日（v1.12.1，tz_offset_minutes 缺省 0 = UTC 日，跨日自动清零）；不进 export 导出包，备份只在数据库层。
    """

    __tablename__ = "ai_daily_usage"
    __table_args__ = (
        UniqueConstraint("house_id", "day", name="uq_ai_usage_house_day"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    house_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("houses.id", ondelete="CASCADE")
    )
    day: Mapped[str] = mapped_column(String(10))  # YYYY-MM-DD（客户端本地自然日，缺省 UTC）
    used: Mapped[int] = mapped_column(Integer, default=0)


# ---------- v8 家庭协作增强（A+B）：分工盘点 + 借出归还 ----------
#
# 时间口径（v1.10.0 规范，见 docs/TIMEZONE_ASSESSMENT.md 第 5 节）：
# - 时间点（created_at/loaned_at/returned_at/checked_at/started_at/completed_at）
#   一律 naive UTC datetime，由 timeutil.utc_now_naive() 生成，禁止 datetime.now()。
# - 日历日期（due_date）用 String(10) 存 "YYYY-MM-DD" 墙上时间，不做任何时区换算
#   （对齐 §2.2 A4：借出到期统一 due_date，无 due_at）。
#
# FK 规则（删除不销毁历史，对齐 items.space_id 的做法）：
# - house_id / session_id / assignment_id / loan_id：ON DELETE CASCADE（家庭删除清历史、
#   分派/勾选/借出明细随父级删）。
# - item_id / space_id：无 FK 约束（物品/空间删除由业务规则处理，见 S2：活跃借用自动
#   cancelled、盘点快照保留 item_id 标失效，不级联删历史）。


class InventorySession(Base):
    """一次对一个空间的轻量清点任务（v8，A 组）。

    one session = 一次对 space_id 的盘点；space_id 是 diff「同空间最近 closed」的查询落点
    （§2.2 B8 / v7 C2）。due_date 为日历日期 YYYY-MM-DD（可空：不设到期则不参与逾期）。
    """

    __tablename__ = "inventory_sessions"
    __table_args__ = (
        Index("idx_inv_sessions_house_status", "house_id", "status"),
        Index("idx_inv_sessions_house_space_status", "house_id", "space_id", "status"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    house_id: Mapped[str] = mapped_column(
        ForeignKey("houses.id", ondelete="CASCADE")
    )
    # 无 FK：空间删除不销毁盘点历史（对齐 items.space_id）
    space_id: Mapped[str] = mapped_column(String(36))
    title: Mapped[str] = mapped_column(String(200))
    status: Mapped[str] = mapped_column(String(20), default="active")  # active / closed
    due_date: Mapped[str | None] = mapped_column(String(10), nullable=True)  # YYYY-MM-DD
    created_by: Mapped[str] = mapped_column(String(36))
    created_at: Mapped[datetime] = mapped_column(default=_now)
    closed_by: Mapped[str | None] = mapped_column(String(36), nullable=True)
    closed_at: Mapped[datetime | None] = mapped_column(nullable=True)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)


class InventoryAssignment(Base):
    """一个成员在某个盘点任务里对某个空间的快照分派（v8，A 组）。

    expected_item_ids 是创建分派那一刻的快照（JSON 数组存 item_id 列表，见 §2.1）；
    之后物品增删改移只影响实时表，不改写本快照，进度与差异一律按快照算。
    """

    __tablename__ = "inventory_assignments"
    __table_args__ = (
        Index(
            "uq_inv_assignment",
            "session_id",
            "assignee_user_id",
            "space_id",
            unique=True,
        ),
        Index("idx_inv_assignment_session", "session_id"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    session_id: Mapped[str] = mapped_column(
        ForeignKey("inventory_sessions.id", ondelete="CASCADE")
    )
    house_id: Mapped[str] = mapped_column(String(36))
    assignee_user_id: Mapped[str] = mapped_column(String(36))
    # 无 FK：空间删除不销毁快照历史
    space_id: Mapped[str] = mapped_column(String(36))
    expected_item_ids: Mapped[str] = mapped_column(Text)  # JSON 数组 [item_id,...]
    total_count: Mapped[int] = mapped_column(Integer, default=0)
    found_count: Mapped[int] = mapped_column(Integer, default=0)
    missing_count: Mapped[int] = mapped_column(Integer, default=0)
    # v7 C9：借出中物品计入 skipped_count，不占 found_count
    skipped_count: Mapped[int] = mapped_column(Integer, default=0)
    status: Mapped[str] = mapped_column(String(20), default="pending")  # pending / done
    started_at: Mapped[datetime | None] = mapped_column(nullable=True)
    completed_at: Mapped[datetime | None] = mapped_column(nullable=True)


class InventoryCheck(Base):
    """单个物品的三态确认（v8，A 组）：present / missing / skipped。

    唯一 (assignment_id, item_id)：重复扫码 upsert 覆盖，保留最后一次结果（§3.2.1）。
    """

    __tablename__ = "inventory_checks"
    __table_args__ = (
        Index("uq_inv_check", "assignment_id", "item_id", unique=True),
        Index("idx_inv_check_assignment", "assignment_id"),
        Index("idx_inv_check_item", "item_id"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    assignment_id: Mapped[str] = mapped_column(
        ForeignKey("inventory_assignments.id", ondelete="CASCADE")
    )
    session_id: Mapped[str] = mapped_column(String(36))
    item_id: Mapped[str] = mapped_column(String(36))  # 无 FK：快照物品删除后仍保留
    result: Mapped[str] = mapped_column(String(20))  # present / missing / skipped
    checked_by: Mapped[str] = mapped_column(String(36))
    checked_at: Mapped[datetime] = mapped_column(default=_now)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)


class ItemLoan(Base):
    """一笔借出（v8，B 组）：主单汇总 + 逐行明细 + 事件流水三层。

    - 借用人可为家庭成员（borrower_user_id）或仅填名字（外部借用人，borrower_user_id 为空，
      名字快照到 borrower_name_snapshot，§2.2 B9）。
    - quantity 为借出总数；returned_quantity 为汇总冗余（服务端事务维护）。
    - 借出/归还不写 quantity_logs、不直接改 items.quantity（v7 C1）；可用量由服务端实时算。
    - due_date 为日历日期 YYYY-MM-DD，无 due_at（§2.2 A4）。
    """

    __tablename__ = "item_loans"
    __table_args__ = (
        Index("idx_loans_house_status_due", "house_id", "status", "due_date"),
        Index("idx_loans_borrower_status", "borrower_user_id", "status"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    house_id: Mapped[str] = mapped_column(String(36))
    item_id: Mapped[str] = mapped_column(String(36))  # 无 FK：物品删除业务取消，不删历史
    borrower_user_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    borrower_name_snapshot: Mapped[str] = mapped_column(String(100))
    quantity: Mapped[int] = mapped_column(Integer)
    returned_quantity: Mapped[int] = mapped_column(Integer, default=0)
    loaned_at: Mapped[datetime] = mapped_column(default=_now)
    due_date: Mapped[str | None] = mapped_column(String(10), nullable=True)  # YYYY-MM-DD
    returned_at: Mapped[datetime | None] = mapped_column(nullable=True)
    loaned_by: Mapped[str] = mapped_column(String(36))
    status: Mapped[str] = mapped_column(String(20), default="active")  # active/returned/cancelled
    note: Mapped[str | None] = mapped_column(Text, nullable=True)


class LoanLine(Base):
    """借出明细行（v8，B 组）：逐行归还的最小单位（§2.2 A1）。

    - serial 型物品一行一件（quantity=1）；qty 型一行一批。
    - v7 C8：qty 型部分归还出现混合结果时按结果拆行，单行 status 只承载一种结果。
    """

    __tablename__ = "loan_lines"
    __table_args__ = (Index("idx_loan_lines_loan", "loan_id"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    loan_id: Mapped[str] = mapped_column(
        ForeignKey("item_loans.id", ondelete="CASCADE")
    )
    item_id: Mapped[str] = mapped_column(String(36))
    quantity: Mapped[int] = mapped_column(Integer)
    returned_quantity: Mapped[int] = mapped_column(Integer, default=0)
    status: Mapped[str] = mapped_column(String(20), default="active")  # active/returned/damaged/lost
    returned_at: Mapped[datetime | None] = mapped_column(nullable=True)
    returned_by: Mapped[str | None] = mapped_column(String(36), nullable=True)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)


class LoanEvent(Base):
    """借出/归还/延期/取消/丢失流水（v8，B 组）：只追加不修改，用于追责与回放。

    借出/归还只记本表，不写 quantity_logs（v7 C1）；actor_user_id 记录操作人。
    """

    __tablename__ = "loan_events"
    __table_args__ = (Index("idx_loan_events_loan", "loan_id"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    loan_id: Mapped[str] = mapped_column(
        ForeignKey("item_loans.id", ondelete="CASCADE")
    )
    line_id: Mapped[str | None] = mapped_column(String(36), nullable=True)  # 事件关联行
    event_type: Mapped[str] = mapped_column(String(20))  # created/returned/extended/cancelled/lost
    actor_user_id: Mapped[str] = mapped_column(String(36))
    quantity: Mapped[int] = mapped_column(Integer, default=0)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)


class ItemDocument(Base):
    """物品文档附件（v10）：原样直存（不压缩/不重编码），每件最多 3 个。

    附件归物品独占，与物品 image_file 的三档图片链路完全分开。
    item_id 不建 FK（同 QuantityLog）：软删/删空间保留，仅永久删除时手动清行+文件。
    """

    __tablename__ = "item_documents"
    __table_args__ = (
        Index("idx_item_docs_item", "item_id"),
        Index("idx_item_docs_house", "house_id"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    item_id: Mapped[str] = mapped_column(String(36))
    house_id: Mapped[str] = mapped_column(String(36))
    filename: Mapped[str] = mapped_column(String(200))  # 落盘名 <uuid>.<ext>
    original_name: Mapped[str] = mapped_column(String(255))
    display_name: Mapped[str | None] = mapped_column(String(100), nullable=True)
    mime: Mapped[str] = mapped_column(String(100))
    size: Mapped[int] = mapped_column(Integer)
    uploaded_by: Mapped[str] = mapped_column(String(36))
    created_at: Mapped[datetime] = mapped_column(default=_now)


class IdempotencyKey(Base):
    """幂等键（v1.13.11 第 2/3 项，M-2 剩余 / T303）：同 (user_id, endpoint, key) 重放首次响应。

    存储形态按计划 §五.2 定稿方案 a：新表由 `create_all` 首启自动补建，旧库零迁移；
    key 只在「同一用户 + 同一端点」内唯一（不同用户/不同端点同 key 互不影响）。
    `response_snapshot` 存首次响应的 JSON（含 status），重放直接回放不重复执行写操作。
    过期行由 `app/idempotency.purge_expired` 在下次写入时顺手清理（TTL 7 天）。
    """

    __tablename__ = "idempotency_keys"
    __table_args__ = (
        UniqueConstraint("user_id", "endpoint", "key", name="uq_idem_user_ep_key"),
        Index("idx_idem_created", "created_at"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(String(36))
    endpoint: Mapped[str] = mapped_column(String(60))
    key: Mapped[str] = mapped_column(String(64))
    response_snapshot: Mapped[str] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(default=_now)
