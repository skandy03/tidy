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
from datetime import datetime, timezone

from sqlalchemy import (
    Boolean,
    Float,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .database import Base


def _uuid() -> str:
    return str(uuid.uuid4())


def _now() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None)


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
    price: Mapped[float | None] = mapped_column(Float, nullable=True)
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
    creator_id: Mapped[str] = mapped_column(String(36))
    modifier_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)
    updated_at: Mapped[datetime] = mapped_column(default=_now, onupdate=_now)

    attributes: Mapped[list["ItemAttribute"]] = relationship(
        cascade="all, delete-orphan", passive_deletes=True
    )


class Category(Base):
    __tablename__ = "categories"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    house_id: Mapped[str | None] = mapped_column(String(36), nullable=True)  # v17: 仅记录，不隔离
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
    house_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    name: Mapped[str] = mapped_column(String(100), unique=True)  # v17: 全局唯一
    sort_order: Mapped[int] = mapped_column(Integer, default=0)
    owner_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[datetime] = mapped_column(default=_now)


class Attribute(Base):
    __tablename__ = "attributes"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    house_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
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


class HouseInvite(Base):
    """邀请码（v6）：4 位 Base32 风格，全局命名空间 unique，72h 默认过期。

    与 spaces/items 短码同字母表但不同码池（决策 1：同字符集、不同命名空间与生命周期）。
    """

    __tablename__ = "house_invites"
    __table_args__ = (Index("uq_house_invites_code", "code", unique=True),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    code: Mapped[str] = mapped_column(String(4), index=True)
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
    updated_at: Mapped[datetime] = mapped_column(default=_now, onupdate=_now)
    updated_by: Mapped[str | None] = mapped_column(String(36), nullable=True)
