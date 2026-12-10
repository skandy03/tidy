"""Pydantic 请求/响应模型。datetime 统一 ISO8601 输出。"""
from datetime import datetime
from typing import Optional

from pydantic import BaseModel, ConfigDict


class ORMModel(BaseModel):
    model_config = ConfigDict(from_attributes=True)


# ---------- auth ----------

class RegisterIn(BaseModel):
    username: str
    password: str
    email: Optional[str] = None
    nickname: Optional[str] = None


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"


class UserOut(ORMModel):
    id: str
    username: str
    email: Optional[str] = None
    nickname: Optional[str] = None
    created_at: datetime


# ---------- houses ----------

class HouseIn(BaseModel):
    name: str
    is_default: bool = False


class HouseOut(ORMModel):
    id: str
    name: str
    is_default: bool
    created_at: datetime
    updated_at: datetime


# ---------- spaces ----------

class SpaceIn(BaseModel):
    house_id: str
    name: str
    icon: Optional[str] = None
    image_file: Optional[str] = None
    parent_id: Optional[str] = None
    type: str = "container"
    position: Optional[str] = None
    default_category_id: Optional[str] = None


class SpaceOut(ORMModel):
    id: str
    house_id: str
    name: str
    icon: Optional[str] = None
    image_file: Optional[str] = None
    parent_id: Optional[str] = None
    type: str
    position: Optional[str] = None
    default_category_id: Optional[str] = None
    short_code: Optional[str] = None  # v5 扫码短码（服务端 bind-code 管理，客户端只读）
    created_at: datetime
    updated_at: datetime


# ---------- items ----------

class ItemIn(BaseModel):
    # id 可选：客户端生成 uuid 时传入；不传服务端生成
    id: Optional[str] = None
    house_id: str
    space_id: str
    name: str
    quantity: int = 1
    unit: str = "个"
    price: Optional[float] = None
    production_date: Optional[datetime] = None
    shelf_life: Optional[int] = None
    expire_date: Optional[datetime] = None
    category: Optional[str] = None
    category_id: Optional[str] = None
    subcategory_id: Optional[str] = None
    tags: Optional[str] = None
    image_file: Optional[str] = None
    note: Optional[str] = None
    custom_attributes: Optional[str] = None
    barcode: Optional[str] = None
    brand: Optional[str] = None
    color: Optional[str] = None
    min_stock: Optional[int] = None
    storage_method: Optional[str] = None
    opened_date: Optional[datetime] = None
    purchase_date: Optional[datetime] = None
    warranty_months: Optional[int] = None
    creator_id: Optional[str] = None
    updated_at: Optional[datetime] = None  # last-write-wins 判新


class ItemOut(ORMModel):
    id: str
    house_id: str
    space_id: str
    # v3 回收站原位置记忆（服务端管理，客户端只读）
    original_space_id: Optional[str] = None
    original_house_id: Optional[str] = None
    name: str
    quantity: int
    unit: str
    price: Optional[float] = None
    production_date: Optional[datetime] = None
    shelf_life: Optional[int] = None
    expire_date: Optional[datetime] = None
    category: Optional[str] = None
    category_id: Optional[str] = None
    subcategory_id: Optional[str] = None
    tags: Optional[str] = None
    image_file: Optional[str] = None
    note: Optional[str] = None
    custom_attributes: Optional[str] = None
    barcode: Optional[str] = None
    brand: Optional[str] = None
    color: Optional[str] = None
    min_stock: Optional[int] = None
    storage_method: Optional[str] = None
    opened_date: Optional[datetime] = None
    purchase_date: Optional[datetime] = None
    warranty_months: Optional[int] = None
    short_code: Optional[str] = None  # v5 扫码短码（服务端 bind-code 管理，客户端只读）
    creator_id: str
    modifier_id: Optional[str] = None
    created_at: datetime
    updated_at: datetime


class QuantityIn(BaseModel):
    delta: int
    source: Optional[str] = "manual"  # manual/barcode/ai/import


class QuantityLogOut(ORMModel):
    id: str
    item_id: str
    delta: int
    before: int
    after: int
    source: str
    created_at: datetime


class ConsumptionDayOut(ORMModel):
    date: str  # YYYY-MM-DD（本地时区）
    consumed: int  # 当日消耗数量（-delta 之和）
    changes: int  # 当日消耗次数


class MoveIn(BaseModel):
    space_id: str
    house_id: Optional[str] = None


class MoveHouseIn(BaseModel):
    house_id: str


class MoveHouseOut(BaseModel):
    spaces: int
    items: int


class BindCodeIn(BaseModel):
    """v5 扫码短码绑定：code 可空——不传即服务端随机发码（打印空白标签场景）。"""

    code: Optional[str] = None


class BindCodeOut(BaseModel):
    code: str


class ResolveCodeOut(BaseModel):
    type: Optional[str] = None  # 'space' / 'item' / None（未绑定或格式不对）
    id: Optional[str] = None
    house_id: Optional[str] = None


class ItemAttributeIn(BaseModel):
    attribute_id: str
    value: Optional[str] = None


class AttributesReplaceIn(BaseModel):
    attributes: list[ItemAttributeIn]


class ItemAttributeOut(ORMModel):
    item_id: str
    attribute_id: str
    value: Optional[str] = None


# ---------- categories / subcategories / tags / attributes ----------

class CategoryIn(BaseModel):
    name: str
    icon: Optional[str] = None
    description: Optional[str] = None
    sort_order: int = 0


class SubcategoryIn(BaseModel):
    category_id: str
    name: str
    sort_order: int = 0


class TagIn(BaseModel):
    name: str
    sort_order: int = 0


class AttributeIn(BaseModel):
    name: str
    type: str = "text"
    hint: Optional[str] = None
    options: Optional[str] = None
    required: bool = False
    sort_order: int = 0


class AttributeOut(ORMModel):
    id: str
    name: str
    type: str
    hint: Optional[str] = None
    options: Optional[str] = None
    required: bool
    sort_order: int
    created_at: datetime
    updated_at: datetime


class CategoryOut(ORMModel):
    id: str
    name: str
    icon: Optional[str] = None
    description: Optional[str] = None
    sort_order: int
    created_at: datetime


class SubcategoryOut(ORMModel):
    id: str
    category_id: str
    name: str
    sort_order: int
    created_at: datetime


class TagOut(ORMModel):
    id: str
    name: str
    sort_order: int
    created_at: datetime


class BindIn(BaseModel):
    category_id: str
    attribute_ids: list[str]  # 整体替换该分类的属性绑定


# ---------- notifications ----------

class NotificationIn(BaseModel):
    title: str
    body: str
    type: str = "expire"
    item_id: Optional[str] = None


class NotificationOut(ORMModel):
    id: str
    title: str
    body: str
    type: str
    item_id: Optional[str] = None
    is_read: bool
    created_at: datetime
