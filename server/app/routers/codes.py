"""扫码短码路由（v5）：bind-code 发码/绑码 + resolve-code 扫码解析。

短码规则（计划 v1.7.22 D-1/D-7 拍板）：
- 4 位 Crockford Base32（字符集去 0/O/1/I/L/U，防人眼混淆），31⁴≈92 万组合
- 唯一性按家庭隔离：(house_id, short_code) 联合唯一索引，跨家庭允许同码
- bind-code 不传 code = 服务端随机发码并直接绑定（打印空白标签一步到位）
- resolve-code 未绑定/格式不对返回 {"type": null}（不 404，扫码页统一处理）
"""
import secrets

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from .. import models, schemas
from ..deps import (
    RESOURCE_NOT_FOUND_DETAIL,
    get_current_user,
    get_db,
    get_membership,
    user_house_ids,
)
from ..services import activity
from ..services.archive_guard import ensure_not_archived

router = APIRouter(prefix="/api", tags=["codes"])

_ROLE_ORDER = {"viewer": 0, "editor": 1, "owner": 2}

# Crockford Base32 变体：数字 2-9 + 大写字母 A-Z 去 I/L/O/U（连同 0/1 共剔 6 个易混字符）
CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTVWXYZ"
CODE_LEN = 4
_GEN_RETRIES = 5


def _gen_code() -> str:
    return "".join(secrets.choice(CODE_ALPHABET) for _ in range(CODE_LEN))


def _validate_code(code: str) -> str:
    """规范化并校验用户传入的码：小写转大写 + 字符集/长度校验。"""
    code = code.strip().upper()
    if len(code) != CODE_LEN or any(c not in CODE_ALPHABET for c in code):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="短码格式非法（4 位，字符集不含 0/O/1/I/L/U）",
        )
    return code


def _code_taken(db: Session, house_id: str, code: str, exclude_id: str | None) -> bool:
    """码在本家庭内是否被其他对象占用（spaces/items 两表各查一次，排除自己）。"""
    space = (
        db.query(models.Space)
        .filter(
            models.Space.house_id == house_id,
            models.Space.short_code == code,
            models.Space.id != exclude_id,
        )
        .first()
    )
    if space:
        return True
    item = (
        db.query(models.Item)
        .filter(
            models.Item.house_id == house_id,
            models.Item.short_code == code,
            models.Item.id != exclude_id,
        )
        .first()
    )
    return item is not None


def _bind_code(db: Session, house_id: str, kind: str, obj_id: str, wanted: str | None) -> str:
    """绑定短码：wanted 非空走用户指定（冲突 400），空则随机发码（冲突重试）。"""
    if wanted is not None:
        code = _validate_code(wanted)
        if _code_taken(db, house_id, code, obj_id):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST, detail="短码已被占用"
            )
        return code
    for _ in range(_GEN_RETRIES):
        code = _gen_code()
        if not _code_taken(db, house_id, code, obj_id):
            return code
    raise HTTPException(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="短码生成失败，请重试"
    )


@router.post("/spaces/{space_id}/bind-code", response_model=schemas.BindCodeOut)
def bind_space_code(
    space_id: str,
    body: schemas.BindCodeIn | None = None,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    space = db.get(models.Space, space_id)
    if not space:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    m = get_membership(db, user, space.house_id)  # 按码归属反查家庭过闸
    if _ROLE_ORDER.get(m.role, -1) < _ROLE_ORDER["editor"]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    wanted = body.code if body else None
    # 幂等：已有码且与请求码一致时直接返回（重打标签场景）
    if space.short_code and (wanted is None or wanted.strip().upper() == space.short_code):
        return schemas.BindCodeOut(code=space.short_code)
    space.short_code = _bind_code(db, space.house_id, "space", space.id, wanted)
    db.commit()
    activity.log_activity(
        space.house_id, user.id, "code_bind", "space", space.name,
        activity.summary_code_bind(db, user.id, space.name, space.short_code, space.house_id),
        target_id=space.id,
    )
    return schemas.BindCodeOut(code=space.short_code)


@router.post("/spaces/{space_id}/box-no", response_model=schemas.BoxNoOut)
def gen_box_no(
    space_id: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """生成搬家箱号（独立命名空间，软避让、不建唯一索引）：BX-XXXX。

    幂等：已有箱号则原样返回；未标记为搬家箱则拒绝（400）。
    """
    space = db.get(models.Space, space_id)
    if not space:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    m = get_membership(db, user, space.house_id)
    if _ROLE_ORDER.get(m.role, -1) < _ROLE_ORDER["editor"]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    if not space.is_box:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="请先标记为搬家箱")
    if space.box_no:
        return schemas.BoxNoOut(box_no=space.box_no)
    used = {
        r[0]
        for r in db.query(models.Space.box_no)
        .filter(
            models.Space.house_id == space.house_id,
            models.Space.box_no.isnot(None),
        )
        .all()
    }
    code = None
    for _ in range(20):
        cand = "BX-" + _gen_code()
        if cand not in used:
            code = cand
            break
    if code is None:  # 软避让：极端碰撞下仍生成，不建唯一索引，冲突容忍
        code = "BX-" + _gen_code()
    space.box_no = code
    db.commit()
    return schemas.BoxNoOut(box_no=code)


@router.post("/items/{item_id}/bind-code", response_model=schemas.BindCodeOut)
def bind_item_code(
    item_id: str,
    body: schemas.BindCodeIn | None = None,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    item = db.get(models.Item, item_id)
    if not item:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    m = get_membership(db, user, item.house_id)
    if _ROLE_ORDER.get(m.role, -1) < _ROLE_ORDER["editor"]:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限")
    # v1.13.13 第 9 项（A2）：回收站/垃圾桶物品只读——禁止新绑短码（pending 待整理仍可绑）
    ensure_not_archived(db, item, "绑定短码")
    wanted = body.code if body else None
    if item.short_code and (wanted is None or wanted.strip().upper() == item.short_code):
        return schemas.BindCodeOut(code=item.short_code)
    item.short_code = _bind_code(db, item.house_id, "item", item.id, wanted)
    db.commit()
    activity.log_activity(
        item.house_id, user.id, "code_bind", "item", item.name,
        activity.summary_code_bind(db, user.id, item.name, item.short_code, item.house_id),
        target_id=item.id,
    )
    return schemas.BindCodeOut(code=item.short_code)


@router.get("/resolve-code/{code}", response_model=schemas.ResolveCodeOut)
def resolve_code(
    code: str,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """按短码查对象：spaces/items 两表各查一次；未找到返回 type=null（不 404）。

    v6：必须按"我是成员的家庭"过滤——此前 .first() 无过滤，跨家庭同码会串（4.4）。
    """
    my_houses = user_house_ids(db, user.id)
    if not my_houses:
        return schemas.ResolveCodeOut()
    normalized = code.strip().upper()
    if len(normalized) == CODE_LEN and all(c in CODE_ALPHABET for c in normalized):
        space = (
            db.query(models.Space)
            .filter(
                models.Space.short_code == normalized,
                models.Space.house_id.in_(my_houses),
            )
            .first()
        )
        if space:
            return schemas.ResolveCodeOut(type="space", id=space.id, house_id=space.house_id)
        item = (
            db.query(models.Item)
            .filter(
                models.Item.short_code == normalized,
                models.Item.house_id.in_(my_houses),
            )
            .first()
        )
        if item:
            return schemas.ResolveCodeOut(type="item", id=item.id, house_id=item.house_id)
    return schemas.ResolveCodeOut()
