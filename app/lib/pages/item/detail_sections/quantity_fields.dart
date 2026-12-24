// v1.9.12 P1-b：数量/单位/低库存提醒/保质期推算分节。。
// part of item_detail_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_detail_page.dart';

mixin DetailQuantityFields on State<ItemDetailPage> {
  // ==== 宿主 State 私有字段（同库字段满足以下抽象声明）====
  Map<String, String> get _customAttributes;
  bool get _isCalculating;
  set _isCalculating(bool v);
  TextEditingController get _lowStockThresholdController;
  TextEditingController get _priceController;
  TextEditingController get _quantityController;
  TextEditingController get _totalPriceController;
  TextEditingController get _unitController;
  String get _trackingMode;
  set _trackingMode(String v);
  // ==== 跨分节 / 宿主方法（with 装配时由实现满足）====
  models.Attribute? _findAttributeByName(String name);
  String formatDate(DateTime date); // ItemEditShared 提供
  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildQuantitySection() {
    final maxQuantity = widget.isSplit ? widget.item.quantity - 1 : null;
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: TextFormField(
            controller: _quantityController,
            decoration: InputDecoration(
              hintText: widget.isSplit ? '拆分数量（最大${maxQuantity}）' : '数量',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              prefixIcon: const Icon(Icons.numbers_outlined),
            ),
            keyboardType: TextInputType.number,
            validator: (value) {
              if (value == null || value.isEmpty) {
                return '请输入数量';
              }
              final qty = int.tryParse(value);
              if (qty == null || qty <= 0) {
                return '请输入有效的数量';
              }
              if (widget.isSplit) {
                if (qty >= widget.item.quantity) {
                  return '拆分数量必须小于原数量（${widget.item.quantity}）';
                }
                if (qty > maxQuantity!) {
                  return '拆分数量不能超过$maxQuantity';
                }
              }
              return null;
            },
            onChanged: (value) {
              // #148 P3：数量改动实时重算总价（此前只 setState 不重算，
              // 总价要等保存后才正确）；单价/总价互算沿用 mixin 同款防重入 guard。
              if (_isCalculating) return;
              _isCalculating = true;
              setState(() {
                final price = double.tryParse(_priceController.text);
                final quantity = int.tryParse(value) ?? 0;
                if (price != null && quantity > 0) {
                  _totalPriceController.text =
                      (price * quantity).toStringAsFixed(2);
                } else {
                  _totalPriceController.clear();
                }
              });
              _isCalculating = false;
            },
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          flex: 2,
          child: _buildUnitSelector(),
        ),
      ],
    );
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildTrackingModeSection() {
    // 复制/拆分沿用原物品计数方式；逐件物品不允许改成按数量（数量语义不符）。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '计数方式',
          style: AppText.bodySmall(context).copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(
              value: 'qty',
              label: Text('按数量'),
              icon: Icon(Icons.numbers_outlined),
            ),
            ButtonSegment(
              value: 'serial',
              label: Text('逐件'),
              icon: Icon(Icons.tag_outlined),
            ),
          ],
          selected: {_trackingMode},
          onSelectionChanged: (s) => setState(() {
            _trackingMode = s.first;
            if (_trackingMode == 'serial') _quantityController.text = '1';
          }),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _trackingMode == 'serial'
              ? '逐件：每件单独编号，借出与盘点按件跟踪，数量固定为 1'
              : '按数量：以数量为单位管理（默认）',
          style: AppText.bodySmall(context).copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildLowStockReminderSection() {
    return TextFormField(
      controller: _lowStockThresholdController,
      decoration: InputDecoration(
        hintText: '最低库存阈值（选填）',
        helperText: '数量小于等于该值时提醒',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        prefixIcon: const Icon(Icons.notifications_none_outlined),
      ),
      keyboardType: TextInputType.number,
      validator: (value) {
        if (value != null && value.isNotEmpty) {
          final threshold = int.tryParse(value);
          if (threshold == null || threshold < 0) {
            return '请输入有效的非负整数';
          }
        }
        return null;
      },
    );
  }

  Widget _buildUnitSelector() {
    final List<String> _commonUnits = ['件', '个', '瓶', '盒', '箱', '包', '袋', '罐', '支', '本', '台', '套'];
    final isInCommonUnits = _commonUnits.contains(_unitController.text);
    
    return DropdownButtonFormField<String>(
      value: isInCommonUnits ? _unitController.text : null,
      decoration: InputDecoration(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.md),
      ),
      hint: Text(_unitController.text.isNotEmpty ? _unitController.text : '单位'),
      items: [
        ..._commonUnits.map((unit) => DropdownMenuItem<String>(
              value: unit,
              child: SizedBox(
                width: 70,
                child: Text(unit, textAlign: TextAlign.center),
              ),
            )),
        const DropdownMenuItem<String>(
          value: '_custom',
          child: SizedBox(
            width: 70,
            child: Text('自定义...', textAlign: TextAlign.center),
          ),
        ),
      ],
      onChanged: (value) async {
        if (value == '_custom') {
          final customUnit = await _showCustomUnitDialog();
          if (customUnit != null && customUnit.isNotEmpty) {
            setState(() {
              _unitController.text = customUnit;
            });
          }
        } else if (value != null) {
          setState(() {
            _unitController.text = value;
          });
        }
      },
      menuMaxHeight: 200,
      isExpanded: true,
    );
  }

  Future<String?> _showCustomUnitDialog() async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('自定义单位'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: '请输入单位',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Widget _buildDurationField(models.Attribute attribute, String currentValue, List<String> options, String targetDateField, String sourceDateField) {
    final valueParts = currentValue.split('|');
    final durationValue = valueParts.length > 0 ? valueParts[0] : '';
    final selectedUnit = valueParts.length > 1 ? valueParts[1] : options.first;

    void _updateTargetDate() {
      if (targetDateField.isEmpty || sourceDateField.isEmpty) return;
      
      final sourceDateAttr = _findAttributeByName(sourceDateField);
      final targetDateAttr = _findAttributeByName(targetDateField);
      
      if (sourceDateAttr == null || targetDateAttr == null) return;
      
      final sourceDateStr = _customAttributes[sourceDateAttr.id];
      if (sourceDateStr == null || sourceDateStr.isEmpty) return;
      
      final durationStr = _customAttributes[attribute.id];
      if (durationStr == null || durationStr.isEmpty) return;
      
      final durationParts = durationStr.split('|');
      final durationValue = durationParts.length > 0 ? durationParts[0] : '';
      final selectedUnit = durationParts.length > 1 ? durationParts[1] : '天';
      
      final duration = int.tryParse(durationValue);
      if (duration == null || duration <= 0) return;
      
      try {
        final sourceDate = DateTime.parse(sourceDateStr);
        DateTime targetDate;
        
        switch (selectedUnit) {
          case '天':
            targetDate = sourceDate.add(Duration(days: duration));
            break;
          case '月':
            targetDate = sourceDate.add(Duration(days: duration * 30));
            break;
          case '年':
            targetDate = sourceDate.add(Duration(days: duration * 365));
            break;
          default:
            targetDate = sourceDate.add(Duration(days: duration));
        }
        
        setState(() {
          _customAttributes[targetDateAttr.id] = formatDate(targetDate);
        });
      } catch (_) {
        // 日期解析失败
      }
    }

    return Row(
      children: [
        Expanded(
          flex: 2,
          child: TextFormField(
            initialValue: durationValue,
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            keyboardType: TextInputType.number,
            onChanged: (value) {
              _customAttributes[attribute.id] = '$value|$selectedUnit';
              _updateTargetDate();
            },
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          flex: 1,
          child: DropdownButtonFormField<String>(
            value: selectedUnit,
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            items: options.map((opt) => DropdownMenuItem<String>(
              value: opt,
              child: Text(opt),
            )).toList(),
            onChanged: (value) {
              if (value != null) {
                _customAttributes[attribute.id] = '$durationValue|$value';
                _updateTargetDate();
              }
            },
          ),
        ),
      ],
    );
  }

  void _tryCalculateTargetDate(String sourceDateName) {
    String? durationName;
    String? targetDateName;
    
    if (sourceDateName == '生产日期') {
      durationName = '保质期';
      targetDateName = '过期日期';
    } else if (sourceDateName == '购买日期') {
      durationName = '保修期';
      targetDateName = '过保日期';
    }
    
    if (durationName == null || targetDateName == null) return;
    
    final sourceDateAttr = _findAttributeByName(sourceDateName);
    final durationAttr = _findAttributeByName(durationName);
    final targetDateAttr = _findAttributeByName(targetDateName);
    
    if (sourceDateAttr == null || durationAttr == null || targetDateAttr == null) return;
    
    final sourceDateStr = _customAttributes[sourceDateAttr.id];
    final durationStr = _customAttributes[durationAttr.id];
    
    if (sourceDateStr == null || sourceDateStr.isEmpty) return;
    if (durationStr == null || durationStr.isEmpty) return;
    
    final durationParts = durationStr.split('|');
    final durationValue = durationParts.length > 0 ? durationParts[0] : '';
    final durationUnit = durationParts.length > 1 ? durationParts[1] : '天';
    
    final duration = int.tryParse(durationValue);
    if (duration == null || duration <= 0) return;
    
    try {
      final sourceDate = DateTime.parse(sourceDateStr);
      DateTime targetDate;
      
      switch (durationUnit) {
        case '天':
          targetDate = sourceDate.add(Duration(days: duration));
          break;
        case '月':
          targetDate = sourceDate.add(Duration(days: duration * 30));
          break;
        case '年':
          targetDate = sourceDate.add(Duration(days: duration * 365));
          break;
        default:
          targetDate = sourceDate.add(Duration(days: duration));
      }
      
      setState(() {
        _customAttributes[targetDateAttr.id] = formatDate(targetDate);
      });
    } catch (_) {
      // 日期解析失败
    }
  }
}
