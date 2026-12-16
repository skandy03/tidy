"""Pydantic 请求/响应模型。

v1.10.0 时间规范化 C2：
- 时间点字段（created_at/updated_at/joined_at/expires_at/used_at）统一输出 ISO 8601 UTC Z；
- 日历日期字段（production_date/expire_date/opened_date/purchase_date）保持原样，不参与时区换算；
- 输入模型（ItemIn 等）不动，沿用原有 datetime 解析。
"""
from datetime import datetime
from typing import Annotated, Optional

from pydantic import BaseModel, ConfigDict, PlainSerializer

from .timeutil import to_iso_z

# 时间点：写入阶段不做任何转换，只在 JSON 序列化阶段补 Z（naive UTC 按 UTC 解释）
InstantDT = Annotated[datetime, PlainSerializer(to_iso_z, return_type=str, when_used="json")]
OptionalInstantDT = Annotated[
    Optional[datetime], PlainSerializer(to_iso_z, return_type=Optional[str], when_used="json")
]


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


class AvatarIn(BaseModel):
    """v7：头像引用已上传图片的原图文件名（<uuid>.webp）。"""
    original: str


class UserOut(ORMModel):
    id: str
    username: str
    email: Optional[str] = None
    nickname: Optional[str] = None
    avatar_file: Optional[str] = None  # v7 服务端头像，NULL=回退首字母
    created_at: InstantDT


# ---------- houses ----------

class HouseIn(BaseModel):
    name: str
    is_default: bool = False


class HouseOut(ORMModel):
    id: str
    name: str
    is_default: bool
    created_at: InstantDT
    updated_at: InstantDT
    # v6 家庭共享：角色/成员数/头像堆叠（首字符数组，App 免二次请求）
    my_role: Optional[str] = None
    member_count: int = 0
    member_avatars: list[str] = []
    # v7 头像堆叠：与 member_avatars 同序的 avatar_file 列表（NULL 项为空串，App 回退首字母）
    member_avatar_files: list[str] = []


# ---------- v6 家庭共享 ----------

class AuthStatusOut(BaseModel):
    initialized: bool


class JoinIn(BaseModel):
    """邀请码注册（决策 2）：建号 + 入家庭一步完成，成功即返回 token。"""

    invite_code: str
    username: str
    password: str
    nickname: Optional[str] = None


class JoinHouseIn(BaseModel):
    """已登录用户凭邀请码加入已有家庭（验收 14）。"""

    invite_code: str


class MemberOut(ORMModel):
    user_id: str
    username: str
    nickname: Optional[str] = None
    display_name: Optional[str] = None
    role: str
    avatar_file: Optional[str] = None  # v7 服务端头像
    joined_at: InstantDT


class MemberPatchIn(BaseModel):
    role: Optional[str] = None  # editor / viewer（owner 不可变更目标为 owner 或自己）
    display_name: Optional[str] = None


class TransferOwnerIn(BaseModel):
    """v1.9.1：owner 转移——目标成员 + owner 登录密码二次确认。"""
    user_id: str
    password: str


class InviteIn(BaseModel):
    role: str = "editor"  # editor / viewer
    expires_hours: int = 72
    max_uses: int = 1


class InviteOut(ORMModel):
    id: str
    code: str
    role: str
    expires_at: InstantDT
    max_uses: int
    used_count: int
    used_at: OptionalInstantDT = None  # 已加入回执（屋主可见"谁用了码"）
    used_by: Optional[str] = None
    revoked: bool
    created_at: InstantDT


class ActivityLogOut(ORMModel):
    id: int
    house_id: str
    user_id: str
    action: str
    target_type: str
    target_id: Optional[str] = None
    target_name: str
    summary: str
    meta: Optional[str] = None
    is_undo: bool
    created_at: InstantDT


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
    created_at: InstantDT
    updated_at: InstantDT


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
    created_at: InstantDT
    updated_at: InstantDT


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
    created_at: InstantDT


class ConsumptionDayOut(ORMModel):
    date: str  # YYYY-MM-DD（本地时区）
    consumed: int  # 当日消耗数量（-delta 之和）
    changes: int  # 当日消耗次数


class MoveIn(BaseModel):
    space_id: str
    house_id: Optional[str] = None


# ---------- v7 家庭 AI 配置 ----------

class AiConfigIn(BaseModel):
    """家庭 AI 配置写入：结构沿用 App AiProvider/AiModel.toJson（snake_case）。

    providers/models 为完整 list[dict]；api_key 为 "******" 占位时不覆盖原值。
    """
    providers: list[dict]
    models: list[dict]
    default_chat_model_id: str = ""
    default_vision_model_id: str = ""


class AiConfigOut(BaseModel):
    house_id: str
    is_owner: bool
    providers: list[dict]  # 脱敏：api_key 换成 "******"（有值）或 ""（无值）；base_url/headers 仅 owner 可见
    models: list[dict]
    default_chat_model_id: str = ""
    default_vision_model_id: str = ""
    updated_at: OptionalInstantDT = None


class AiTestIn(BaseModel):
    provider_id: str
    model_id: str  # 上游模型名（modelId）


class AiTestOut(BaseModel):
    ok: bool
    message: str


class AiProxyIn(BaseModel):
    model_config = ConfigDict(extra="allow")  # 其余 OpenAI 字段（top_p 等）原样透传

    house_id: str
    model: str  # 上游模型名，按 config.models[].model_id 匹配 provider
    messages: list[dict]
    temperature: Optional[float] = None
    max_tokens: Optional[int] = None


class MoveHouseIn(BaseModel):
    house_id: str


class MoveHouseOut(BaseModel):
    spaces: int
    items: int
    reset_short_codes: int = 0  # F1：因与目标家庭冲突被清空的短码数（向后兼容）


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
    created_at: InstantDT
    updated_at: InstantDT


class CategoryOut(ORMModel):
    id: str
    name: str
    icon: Optional[str] = None
    description: Optional[str] = None
    sort_order: int
    created_at: InstantDT


class SubcategoryOut(ORMModel):
    id: str
    category_id: str
    name: str
    sort_order: int
    created_at: InstantDT


class TagOut(ORMModel):
    id: str
    name: str
    sort_order: int
    created_at: InstantDT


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
    created_at: InstantDT
