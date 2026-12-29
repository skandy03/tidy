# -*- coding: utf-8 -*-
"""空间子树收集（v1.13.13 第 8 项抽出，供 spaces.py 与 inventory.py 共用）。

口径：只在本家庭内沿 parent_id 收子树（含 root 自身），不跨家庭。
"""
from sqlalchemy.orm import Session

from .. import models


def descendant_ids(db: Session, root_id: str, house_id: str) -> set[str]:
    """收集 root 的全部后代空间 id（含 root）。

    v1.13.11 第 4 项（M-3）：只在本家庭内收子树。旧实现全表扫描不带 house 过滤，
    历史脏数据（parent 跨家庭）会把**别人家庭**的空间连带删掉/搬走。
    """
    all_spaces = (
        db.query(models.Space).filter(models.Space.house_id == house_id).all()
    )
    # v1.14.0 S7：先校验 root_id 归属本家庭；外部 root 不得作为子树起点
    if not any(s.id == root_id for s in all_spaces):
        return set()
    children_map: dict[str | None, list[str]] = {}
    for s in all_spaces:
        children_map.setdefault(s.parent_id, []).append(s.id)
    result, stack = {root_id}, [root_id]
    while stack:
        cur = stack.pop()
        for child_id in children_map.get(cur, []):
            if child_id not in result:
                result.add(child_id)
                stack.append(child_id)
    return result
