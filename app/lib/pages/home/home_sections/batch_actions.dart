// v1.9.12 P1-b：批量操作
// part of pages/home/home_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../home_tab.dart';

mixin HomeBatchActions on State<HomeTab> {
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  bool get _isSelectionMode;
  set _isSelectionMode(bool v);
  Set<String> get _selectedItemIds;
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element
  void _setSpecialSpaceIds(SpaceProvider spaceProvider, ItemProvider itemProvider, String houseId);
  // ignore: unused_element
  String _getSpacePath(Space space, SpaceProvider spaceProvider);
  void _toggleSelectionMode() {
    // v6 5.4：查看角色只读——长按不进入批量选择模式（编辑/删除/移库全隐藏）
    if (!_isSelectionMode && !context.read<HouseProvider>().canEdit) return;
    if (!_isSelectionMode) HapticFeedback.selectionClick();
    setState(() {
      _isSelectionMode = !_isSelectionMode;
      if (!_isSelectionMode) {
        _selectedItemIds.clear();
      }
    });
  }

  // ignore: unused_element — 被其它分节 mixin/shell 调用
  void _toggleItemSelection(String itemId) {
    setState(() {
      if (_selectedItemIds.contains(itemId)) {
        _selectedItemIds.remove(itemId);
      } else {
        _selectedItemIds.add(itemId);
      }
    });
  }

  void _selectAll(List<dynamic> items) {
    setState(() {
      final allSelected = items.isNotEmpty &&
          items.every((item) => _selectedItemIds.contains(item.id as String));
      if (allSelected) {
        _selectedItemIds.clear();
      } else {
        _selectedItemIds.addAll(items.map((item) => item.id as String));
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedItemIds.clear();
    });
  }

  // ignore: unused_element — 被其它分节 mixin/shell 调用
  void _showConfirmDialog(BuildContext context, String title, String message, Future<void> Function() onConfirm, {bool danger = false}) {
    // 统一走 danger_confirm_dialog：动词主按钮 + 取消默认焦点（§2.3）。
    // 标题本身即动词（移至回收站/扔掉物品），直接复用为主按钮文案。
    // v1.8.4 J 组：danger 模式附注「可在回收站/垃圾桶找回」，不用「无法撤销」。
    showActionConfirmDialog(
      context: context,
      title: title,
      message: message,
      confirmLabel: title,
      danger: danger,
      dangerNote: danger ? '可在回收站/垃圾桶找回' : null,
    ).then((confirmed) {
      if (confirmed == true) onConfirm();
    });
  }

  // ignore: unused_element — 被其它分节 mixin/shell 调用
  void _navigateToRestockPage(BuildContext context, dynamic item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => RestockPage(item: item),
      ),
    );
  }

  // ignore: unused_element — 被其它分节 mixin/shell 调用
  Future<void> _moveToRecycleBin(BuildContext context, dynamic item, ItemProvider itemProvider,
      SpaceProvider spaceProvider) async {
    
    if (spaceProvider.spaces.isEmpty) {
      await spaceProvider.loadSpaces(item.houseId);
    }
    
    
    if (!context.mounted) return;
    final recycleSpace = spaceProvider.getRecycleBinSpace(item.houseId);
    
    if (recycleSpace == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未找到回收站')),
      );
      return;
    }

    
    // 服务端 DELETE 默认软删（移入回收站）
    await itemProvider.deleteItem(item);
    
    await itemProvider.loadItems(item.houseId);
    
    _setSpecialSpaceIds(spaceProvider, itemProvider, item.houseId);
    
  }

  // ignore: unused_element — 被其它分节 mixin/shell 调用
  Future<void> _moveToTrashOrDelete(BuildContext context, dynamic item, ItemProvider itemProvider, 
      SpaceProvider spaceProvider, bool isExpired) async {
    final trashSpace = spaceProvider.spaces.firstWhere(
      (s) => s.houseId == item.houseId && s.type == 'trash',
      orElse: () => Space(id: '', houseId: item.houseId, name: '垃圾桶', type: 'trash', createdAt: DateTime.now(), updatedAt: DateTime.now()),
    );
    
    if (trashSpace.id.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未找到垃圾桶空间')),
      );
      return;
    }

    await itemProvider.moveItem(item, trashSpace.id);
    
    if (mounted && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('物品已移至垃圾桶')),
      );
    }
  }

  Future<void> _batchMoveItems(BuildContext context, ItemProvider itemProvider, SpaceProvider spaceProvider) async {
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();
    
    if (selectedItems.isEmpty) return;

    final result = await SpaceTargetSelector.show(
      context: context,
      spaceProvider: spaceProvider,
      houseId: selectedItems.first.houseId,
      title: '选择目标空间',
      itemCount: selectedItems.length,
    );

    if (result != null) {
      // v1.9.11 P1-a4：批量移动一次调用，内部末尾只刷新一次（原来 N 件 = N 次全量）
      await itemProvider.moveItems(selectedItems, result);
      _clearSelection();
      _toggleSelectionMode();
      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已移动 ${selectedItems.length} 个物品')),
        );
      }
    }
  }

  String _formatDeleteTargets(List<Item> items, SpaceProvider spaceProvider) {
    final lines = <String>[];
    for (final item in items.take(5)) {
      final space = spaceProvider.spaces.firstWhere(
        (s) => s.id == item.spaceId,
        orElse: () => Space(
          id: '', houseId: item.houseId, name: '未知位置', type: 'room',
          createdAt: DateTime.now(), updatedAt: DateTime.now(),
        ),
      );
      lines.add('· ${item.name} · ${_getSpacePath(space, spaceProvider)}');
    }
    if (items.length > 5) lines.add('· 等共 ${items.length} 件');
    return lines.join('\n');
  }

  Future<void> _showBatchDeleteDialog(
    BuildContext context,
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
  ) async {
    final pageContext = context;
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();

    if (selectedItems.isEmpty) return;

    final recycleSpace = spaceProvider.getRecycleBinSpace(selectedItems.first.houseId);
    // 回收站不存在时中止删除并提示，绝不降级为永久删除。
    if (recycleSpace == null) {
      ScaffoldMessenger.of(pageContext).showSnackBar(
        const SnackBar(content: Text('未找到回收站，已取消本次删除')),
      );
      return;
    }

    final inBinIds = selectedItems
        .where((item) => item.spaceId == recycleSpace.id)
        .map((item) => item.id)
        .toSet();
    final inBinItems = selectedItems.where((item) => inBinIds.contains(item.id)).toList();
    final normalItems = selectedItems.where((item) => !inBinIds.contains(item.id)).toList();
    final mixed = inBinItems.isNotEmpty && normalItems.isNotEmpty;

    if (mixed) {
      final dangerOk = await showActionConfirmDialog(
        context: pageContext,
        title: '彻底删除',
        message: '以下 ${inBinItems.length} 件已在回收站，将彻底删除：\n'
            '${_formatDeleteTargets(inBinItems, spaceProvider)}\n\n此操作无法撤销。',
        confirmLabel: '彻底删除',
        danger: true,
      );
      if (!mounted || !pageContext.mounted) return;

      final normalOk = await showActionConfirmDialog(
        context: pageContext,
        title: '移至回收站',
        message: '以下 ${normalItems.length} 件将移入回收站：\n'
            '${_formatDeleteTargets(normalItems, spaceProvider)}',
        confirmLabel: '移至回收站',
      );
      if (!mounted) return;

      await _batchDeleteMixed(
        itemProvider,
        spaceProvider,
        dangerOk == true ? inBinItems : const <Item>[],
        normalOk == true ? normalItems : const <Item>[],
      );
      return;
    }

    if (inBinItems.isNotEmpty) {
      final ok = await showActionConfirmDialog(
        context: pageContext,
        title: '彻底删除',
        message: '以下 ${inBinItems.length} 件将彻底删除：\n'
            '${_formatDeleteTargets(inBinItems, spaceProvider)}\n\n此操作无法撤销。',
        confirmLabel: '彻底删除',
        danger: true,
      );
      if (!mounted || ok != true) return;
      await _batchDeleteItems(itemProvider, spaceProvider, true);
      return;
    }

    final ok = await showActionConfirmDialog(
      context: pageContext,
      title: '移至回收站',
      message: '以下 ${normalItems.length} 件将移入回收站：\n'
          '${_formatDeleteTargets(normalItems, spaceProvider)}',
      confirmLabel: '移至回收站',
    );
    if (!mounted || ok != true) return;
    await _batchDeleteItems(itemProvider, spaceProvider, false);
  }

  Future<void> _batchDeleteMixed(
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
    List<Item> inBinItems,
    List<Item> normalItems,
  ) async {
    final total = inBinItems.length + normalItems.length;
    if (total == 0) return;

    final messenger = ScaffoldMessenger.of(context);

    var movedOk = 0;
    var movedFail = 0;
    var deletedOk = 0;
    var deletedFail = 0;
    var done = 0;
    var cancelled = false;

    if (normalItems.isNotEmpty) {
      final recycleSpace = spaceProvider.getRecycleBinSpace(normalItems.first.houseId);
      if (recycleSpace == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('未找到回收站，已取消本次删除')),
        );
        return;
      }
      final progress = showBatchProgress(context, label: '删除中', total: total);
      final (ok, failed) = await itemProvider.moveItems(
        normalItems,
        recycleSpace.id,
        onProgress: (d, _) {
          done = d;
          progress.update(done);
        },
        shouldContinue: progress.shouldContinue,
      );
      movedOk = ok;
      movedFail = failed;
      cancelled = progress.isCancelled;
      progress.dismiss();
    }

    // 第一阶段被取消则跳过第二阶段（彻底删除），避免违背用户意图
    if (inBinItems.isNotEmpty && !cancelled) {
      final progress = showBatchProgress(context, label: '删除中', total: total);
      final (ok, failed) = await itemProvider.deleteItems(
        inBinItems,
        permanent: true,
        onProgress: (d, _) {
          progress.update(normalItems.length + d);
        },
        shouldContinue: progress.shouldContinue,
      );
      deletedOk = ok;
      deletedFail = failed;
      cancelled = cancelled || progress.isCancelled;
      progress.dismiss();
    }

    _clearSelection();
    _toggleSelectionMode();

    final msg = StringBuffer('已移入回收站 $movedOk 个，彻底删除 $deletedOk 个');
    final failCount = movedFail + deletedFail;
    if (failCount > 0) msg.write('，$failCount 个失败');
    if (cancelled) msg.write('（已取消剩余部分）');
    messenger.showSnackBar(SnackBar(content: Text(msg.toString())));
  }

  Future<void> _batchMoveToHouse(
    BuildContext context,
    ItemProvider itemProvider,
    SpaceProvider spaceProvider,
    HouseProvider houseProvider,
  ) async {
    final pageContext = context;
    final selectedItems = itemProvider.allItems
        .where((item) => _selectedItemIds.contains(item.id))
        .toList();
    if (selectedItems.isEmpty) return;

    // 边界：回收站物品不支持跨家庭转移，过滤并提示
    final houseId = selectedItems.first.houseId;
    final recycleSpace = spaceProvider.getRecycleBinSpace(houseId);
    final movable = recycleSpace == null
        ? selectedItems
        : selectedItems.where((i) => i.spaceId != recycleSpace.id).toList();
    final skipped = selectedItems.length - movable.length;
    if (movable.isEmpty) {
      ScaffoldMessenger.of(pageContext).showSnackBar(
        const SnackBar(content: Text('选中的物品都在回收站，不支持跨家庭转移')),
      );
      return;
    }
    final otherHouses = houseProvider.houses
        .where((h) => h.id != houseId)
        .toList();
    if (otherHouses.isEmpty) {
      ScaffoldMessenger.of(pageContext).showSnackBar(
        const SnackBar(content: Text('当前只有一个家庭，无需转移')),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(pageContext);

    // 第一步：选目标家庭
    final targetHouse = await showDialog<House>(
      context: pageContext,
      builder: (dialogContext) => SimpleDialog(
        title: Text('将 ${movable.length} 件物品移到哪个家庭？'),
        children: [
          for (final h in otherHouses)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, h),
              child: Row(
                children: [
                  const Icon(Icons.home_outlined, size: AppIconSize.md),
                  const SizedBox(width: AppSpacing.sm),
                  Text(h.name),
                ],
              ),
            ),
        ],
      ),
    );
    if (!mounted || targetHouse == null) return;

    // 第二步：选目标空间（先加载目标家庭空间列表，取消时恢复当前家庭列表）
    await spaceProvider.loadSpaces(targetHouse.id);
    if (!mounted || !pageContext.mounted) return;
    final targetSpaces = spaceProvider
        .getAllSpacesExceptSpecial(targetHouse.id);
    String? targetSpaceId;
    try {
      targetSpaceId = await showDialog<String>(
        context: pageContext,
        builder: (dialogContext) => SimpleDialog(
          title: Text('选择「${targetHouse.name}」中的位置'),
          children: [
            for (final s in targetSpaces)
              SimpleDialogOption(
                onPressed: () =>
                    Navigator.pop(dialogContext, s.id),
                child: Text(
                  spaceProvider.getSpacePath(s, includeSelf: true),
                ),
              ),
          ],
        ),
      );
    } finally {
      if (targetSpaceId == null && mounted) {
        await spaceProvider.loadSpaces(houseId);
      }
    }
    if (!mounted || targetSpaceId == null || !pageContext.mounted) return;

    // 第三步：确认（N 件物品 → 家庭·路径）
    final targetSpace = spaceProvider.spaces
        .firstWhere((s) => s.id == targetSpaceId, orElse: () => targetSpaces.first);
    final confirmMessage = StringBuffer(
      '${movable.length} 件物品将转移到「${targetHouse.name}」· '
      '${spaceProvider.getSpacePath(targetSpace, includeSelf: true)}',
    );
    if (skipped > 0) {
      confirmMessage.write('\n\n另有 $skipped 件在回收站，将保持不动。');
    }
    final ok = await showActionConfirmDialog(
      context: pageContext,
      title: '移到其他家庭',
      message: confirmMessage.toString(),
      confirmLabel: '确认转移',
    );
    if (!mounted || ok != true || !pageContext.mounted) {
      // 用户取消：把空间列表恢复回当前家庭（之前为选位置临时加载过目标家庭）
      await spaceProvider.loadSpaces(houseId);
      return;
    }

    // 第四步：带进度执行（复用 moveItems：逐条 /move，含进度与可中断）
    final progress = showBatchProgress(pageContext, label: '转移中', total: movable.length);
    final (okCount, failed) = await itemProvider.moveItems(
      movable,
      targetSpaceId,
      onProgress: (done, _) => progress.update(done),
      shouldContinue: progress.shouldContinue,
    );
    progress.dismiss();
    // 两家庭的物品列表都刷新，当前位置跳到目标家庭
    await itemProvider.loadItems(targetHouse.id);
    await spaceProvider.loadSpaces(targetHouse.id);
    await houseProvider.switchHouse(targetHouse);
    _clearSelection();
    _toggleSelectionMode();
    final msg = StringBuffer('已转移到「${targetHouse.name}」$okCount 件');
    if (failed > 0) msg.write('，$failed 件失败');
    if (progress.isCancelled) msg.write('（已取消剩余部分）');
    messenger.showSnackBar(SnackBar(content: Text(msg.toString())));
  }

  Future<void> _batchDeleteItems(ItemProvider itemProvider, SpaceProvider spaceProvider, bool permanentDelete) async {
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();

    if (selectedItems.isEmpty) return;

    final messenger = ScaffoldMessenger.of(context);

    if (permanentDelete) {
      final progress = showBatchProgress(context, label: '删除中', total: selectedItems.length);
      final (ok, failed) = await itemProvider.deleteItems(
        selectedItems,
        permanent: true,
        onProgress: (done, _) => progress.update(done),
        shouldContinue: progress.shouldContinue,
      );
      progress.dismiss();
      _clearSelection();
      _toggleSelectionMode();
      messenger.showSnackBar(
        SnackBar(content: Text(batchResultMessage(
          actionLabel: '已彻底删除', ok: ok, failed: failed,
          cancelled: progress.isCancelled,
        ))),
      );
    } else {
      final recycleSpace = spaceProvider.getRecycleBinSpace(selectedItems.first.houseId);
      if (recycleSpace == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('未找到回收站')),
        );
        return;
      }

      final progress = showBatchProgress(context, label: '移至回收站', total: selectedItems.length);
      final (ok, failed) = await itemProvider.moveItems(
        selectedItems,
        recycleSpace.id,
        onProgress: (done, _) => progress.update(done),
        shouldContinue: progress.shouldContinue,
      );
      progress.dismiss();
      _clearSelection();
      _toggleSelectionMode();
      messenger.showSnackBar(
        SnackBar(content: Text(batchResultMessage(
          actionLabel: '已移至回收站', ok: ok, failed: failed,
          cancelled: progress.isCancelled,
        ))),
      );
    }
  }
}
