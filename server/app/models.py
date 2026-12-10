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
