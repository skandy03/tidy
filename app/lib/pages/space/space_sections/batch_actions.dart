// v1.9.12 P1-b：选择态与批量移动/删除动作。
// part of space_tab.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../space_tab.dart';

mixin SpaceBatchActions on State<SpaceTab> {
  // ignore: unused_element
  Space? _sharedOriginalLocation(List<Item> selectedItems, SpaceProvider spaceProvider);
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  bool get _isSelectionMode;
  set _isSelectionMode(bool v);
  Set<String> get _selectedItemIds;
  // ==== 跨分节 / 宿主方法（ignore unused）====
  // ignore: unused_element
  Future<void> _refreshData({bool reloadItems = true});
  void _toggleSelectionMode() {
    if (!_isSelectionMode) HapticFeedback.selectionClick();
    setState(() {
      _isSelectionMode = !_isSelectionMode;
      if (!_isSelectionMode) {
        _selectedItemIds.clear();
      }
    });
  }

  void _toggleItemSelection(String itemId) {
    setState(() {
      if (_selectedItemIds.contains(itemId)) {
        _selectedItemIds.remove(itemId);
      } else {
        _selectedItemIds.add(itemId);
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedItemIds.clear();
    });
  }

  void _selectAll(List<Item> items) {
    setState(() {
      final allSelected = items.isNotEmpty &&
          items.every((item) => _selectedItemIds.contains(item.id));
      if (allSelected) {
        _selectedItemIds.clear();
      } else {
        _selectedItemIds.addAll(items.map((item) => item.id));
      }
    });
  }

  Future<void> _batchMoveItems(BuildContext context, ItemProvider itemProvider, SpaceProvider spaceProvider) async {
    final allItems = itemProvider.allItems;
    final selectedItems = allItems.where((item) => _selectedItemIds.contains(item.id)).toList();
    if (selectedItems.isEmpty) return;

    // 回收站批量恢复：全部物品在回收站且原位置一致时，先询问是否一键恢复
    final sharedOriginal = _sharedOriginalLocation(selectedItems, spaceProvider);
    if (sharedOriginal != null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('恢复到原位置'),
          content: Text('将 ${selectedItems.length} 个物品恢复到「${sharedOriginal.name}」吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'cancel'),
              child: const Text('取消'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext, 'pick'),
              child: const Text('选择其他位置'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, 'restore'),
              icon: const Icon(Icons.restore_outlined),
              label: const Text('恢复到原位置'),
            ),
          ],
        ),
      );
      if (choice == 'restore') {
        // v1.9.11 P1-a4：批量移动一次调用，内部末尾只刷新一次物品
        // v1.13.15 G11：读取 (ok, failed)，全失败不再谎报「已恢复」
        final (ok, failed) =
            await itemProvider.moveItems(selectedItems, sharedOriginal.id);
        _clearSelection();
        _toggleSelectionMode();
        // 物品已刷新，这里只刷空间层级
        await _refreshData(reloadItems: false);
        if (context.mounted) {
          final message = ok == 0
              ? '恢复失败（$failed 件），请检查网络后重试'
              : failed > 0
                  ? '已恢复 $ok 个物品到「${sharedOriginal.name}」（另有 $failed 件失败）'
                  : '已恢复 $ok 个物品到「${sharedOriginal.name}」';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(message)),
          );
        }
        return;
      }
      if (choice == 'cancel' || choice == null) return;
      if (!context.mounted) return;
      // choice == 'pick' → 继续走原选择器
    }

    final result = await SpaceTargetSelector.show(
      context: context,
      spaceProvider: spaceProvider,
      houseId: selectedItems.first.houseId,
      title: '选择目标空间',
      itemCount: selectedItems.length,
    );

    if (result != null) {
      // v1.9.11 P1-a4：批量移动一次调用，内部末尾只刷新一次物品
      // v1.13.15 G11：读取 (ok, failed)，全失败不再谎报「已移动」
      final (ok, failed) = await itemProvider.moveItems(selectedItems, result);
      _clearSelection();
      _toggleSelectionMode();
      // 物品已刷新，这里只刷空间层级
      await _refreshData(reloadItems: false);
      if (context.mounted) {
        final message = ok == 0
            ? '移动失败（$failed 件），请检查网络后重试'
            : failed > 0
                ? '已移动 $ok 个物品（另有 $failed 件失败）'
                : '已移动 $ok 个物品';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    }
  }

  String _formatDeleteTargets(List<Item> items, SpaceProvider spaceProvider) {
    final lines = <String>[];
    for (final item in items.take(5)) {
      final space = spaceProvider.spaces.firstWhereOrNull((s) => s.id == item.spaceId);
      lines.add('· ${item.name} · ${space?.name ?? '未知位置'}');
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

    bool inSpecialSpace(Item item) {
      final space = spaceProvider.spaces.firstWhereOrNull((s) => s.id == item.spaceId);
      return space != null && (space.type == 'recycle' || space.type == 'trash');
    }

    final specialItems = selectedItems.where(inSpecialSpace).toList();
    final normalItems = selectedItems.where((item) => !inSpecialSpace(item)).toList();
    final mixed = specialItems.isNotEmpty && normalItems.isNotEmpty;

    if (mixed) {
      final dangerOk = await showActionConfirmDialog(
        context: pageContext,
        title: '彻底删除',
        message: '以下 ${specialItems.length} 件已在回收站/垃圾桶，将彻底删除：\n'
            '${_formatDeleteTargets(specialItems, spaceProvider)}\n\n此操作无法撤销。',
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
        dangerOk == true ? specialItems : const <Item>[],
        normalOk == true ? normalItems : const <Item>[],
      );
      return;
    }

    if (specialItems.isNotEmpty) {
      final ok = await showActionConfirmDialog(
        context: pageContext,
        title: '彻底删除',
        message: '以下 ${specialItems.length} 件将彻底删除：\n'
            '${_formatDeleteTargets(specialItems, spaceProvider)}\n\n此操作无法撤销。',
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
    List<Item> specialItems,
    List<Item> normalItems,
  ) async {
    final total = specialItems.length + normalItems.length;
    if (total == 0) return;

    final messenger = ScaffoldMessenger.of(context);

    var movedOk = 0;
    var movedFail = 0;
    var deletedOk = 0;
    var deletedFail = 0;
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
        onProgress: (done, _) => progress.update(done),
        shouldContinue: progress.shouldContinue,
      );
      movedOk = ok;
      movedFail = failed;
      cancelled = progress.isCancelled;
      progress.dismiss();
    }

    // 第一阶段被取消则跳过第二阶段（彻底删除），避免违背用户意图
    if (specialItems.isNotEmpty && !cancelled) {
      final progress = showBatchProgress(context, label: '删除中', total: total);
      final (ok, failed) = await itemProvider.deleteItems(
        specialItems,
        permanent: true,
        onProgress: (done, _) => progress.update(normalItems.length + done),
        shouldContinue: progress.shouldContinue,
      );
      deletedOk = ok;
      deletedFail = failed;
      cancelled = cancelled || progress.isCancelled;
      progress.dismiss();
    }

    _clearSelection();
    _toggleSelectionMode();
    // 刷新数据以即时更新空间物品数量
    await _refreshData();

    final msg = StringBuffer('已移入回收站 $movedOk 个，彻底删除 $deletedOk 个');
    final failCount = movedFail + deletedFail;
    if (failCount > 0) msg.write('，$failCount 个失败');
    if (cancelled) msg.write('（已取消剩余部分）');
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
      // 刷新数据以即时更新空间物品数量
      await _refreshData();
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
      // 刷新数据以即时更新空间物品数量
      await _refreshData();
      messenger.showSnackBar(
        SnackBar(content: Text(batchResultMessage(
          actionLabel: '已移至回收站', ok: ok, failed: failed,
          cancelled: progress.isCancelled,
        ))),
      );
    }
  }
}
