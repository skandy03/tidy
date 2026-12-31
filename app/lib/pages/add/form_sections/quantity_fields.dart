// v1.9.12 P1-b：数量/单位/低库存提醒/保质期推算分节。
// part of item_form_page.dart（同一 library）；方法体逐行原样搬移，逻辑零变化。
part of '../item_form_page.dart';

mixin ItemFormQuantityFields on State<ItemFormPage> {
  // v1.14.2 R24⑤：用户在数量区显式切过追踪模式后，模板不再覆盖
  bool _trackingModeTouched = false;
  // ==== 宿主 State 私有字段（同库字段满足抽象声明）====
  Map<String, String> get _customAttributes;
  Map<String, String> get _fieldErrors;
  bool get _isCalculating;
  set _isCalculating(bool v);
  TextEditingController get _lowStockThresholdController;
  TextEditingController get _priceController;
  TextEditingController get _quantityController;
  GlobalKey get _quantityFieldKey;
  TextEditingController get _totalPriceController;
  TextEditingController get _unitController;
  // ==== 跨分节 / 宿主方法（analyzer 不追踪 part 间调用，ignore unused）====
  // ignore: unused_element
  void _clearFieldError(String key);
  // ignore: unused_element
  String formatDate(DateTime date); // ItemEditShared 提供
  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildQuantitySection() {
    return Row(
      key: _quantityFieldKey,
      children: [
        Expanded(
          flex: 3,
          child: TextFormField(
            controller: _quantityController,
            decoration: InputDecoration(
              // v1.15.4 A3：逐件模式数量恒为 1，输入框只读并明示
              hintText: _trackingMode == 'serial' ? '数量（逐件固定 1）' : '数量',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              prefixIcon: const Icon(Icons.numbers_outlined),
              errorText: _fieldErrors['quantity'],
              errorStyle: AppText.bodyMedium(context),
            ),
            keyboardType: TextInputType.number,
            readOnly: _trackingMode == 'serial',
            validator: (value) {
              if (value == null || value.isEmpty) {
                return '请输入数量';
              }
              if (int.tryParse(value) == null || int.parse(value) <= 0) {
                return '请输入有效的数量';
              }
              return null;
            },
            onChanged: (value) {
              _clearFieldError('quantity');
              if (_isCalculating) return;
              _isCalculating = true;
              setState(() {
                final quantity = int.tryParse(value) ?? 0;
                final price = double.tryParse(_priceController.text);
                if (price != null && quantity > 0) {
                  _totalPriceController.text = (price * quantity).toStringAsFixed(2);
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

  // v1.11.0 C2：计数方式（'qty' 按数量 / 'serial' 逐件，§2.2 A6）。
  String get _trackingMode;
  set _trackingMode(String v);

  // ignore: unused_element — 被其它分节 mixin 调用
  Widget _buildTrackingModeSection() {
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
            _trackingModeTouched = true;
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

  Widget _buildUnitSelector() {
    final List<String> commonUnits = ['件', '个', '瓶', '盒', '箱', '包', '袋', '罐', '支', '本', '台', '套'];
    final isInCommonUnits = commonUnits.contains(_unitController.text);
    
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
        ...commonUnits.map((unit) => DropdownMenuItem<String>(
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
    final durationValue = valueParts.isNotEmpty ? valueParts[0] : '';
    final selectedUnit = valueParts.length > 1 ? valueParts[1] : options.first;

    void updateTargetDate() {
      if (targetDateField.isEmpty || sourceDateField.isEmpty) return;
      
      final sourceDateAttr = _findAttributeByName(sourceDateField);
      final targetDateAttr = _findAttributeByName(targetDateField);
      
      if (sourceDateAttr == null || targetDateAttr == null) return;
      
      final sourceDateStr = _customAttributes[sourceDateAttr.id];
      if (sourceDateStr == null || sourceDateStr.isEmpty) return;
      
      final durationStr = _customAttributes[attribute.id];
      if (durationStr == null || durationStr.isEmpty) return;
      
      final durationParts = durationStr.split('|');
      if (durationParts.length < 2) return;
      
      final duration = int.tryParse(durationParts[0]);
      if (duration == null || duration <= 0) return;
      
      final durationUnit = durationParts[1];
      
      try {
        final sourceDate = DateTime.parse(sourceDateStr);
        DateTime targetDate;
        
        switch (durationUnit) {
          case '月':
            targetDate = DateTime(sourceDate.year, sourceDate.month + duration, sourceDate.day);
            break;
          case '年':
            targetDate = DateTime(sourceDate.year + duration, sourceDate.month, sourceDate.day);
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
              final parts = _customAttributes[attribute.id]?.split('|') ?? [];
              final currentUnit = parts.length > 1 ? parts[1] : selectedUnit;
              _customAttributes[attribute.id] = '$value|$currentUnit';
              updateTargetDate();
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
                final parts = _customAttributes[attribute.id]?.split('|') ?? [];
                final currentDuration = parts.isNotEmpty ? parts[0] : durationValue;
                _customAttributes[attribute.id] = '$currentDuration|$value';
                updateTargetDate();
              }
            },
          ),
        ),
      ],
    );
  }

  models.Attribute? _findAttributeByName(String name) {
    final attributeProvider = Provider.of<AttributeProvider>(context, listen: false);
    final houseProvider = Provider.of<HouseProvider>(context, listen: false);

    if (houseProvider.currentHouse == null) return null;

    return attributeProvider.attributes.firstWhere(
      (a) => a.name == name,
      orElse: () => models.Attribute(
        id: '',
        houseId: houseProvider.currentHouse!.id,
        name: '',
        type: '',
        hint: null,
        options: null,
        required: false,
        sortOrder: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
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
    if (durationParts.length < 2) return;
    
    final duration = int.tryParse(durationParts[0]);
    if (duration == null || duration <= 0) return;
    
    final durationUnit = durationParts[1];
    
    try {
      final sourceDate = DateTime.parse(sourceDateStr);
      DateTime targetDate;
      
      switch (durationUnit) {
        case '月':
          targetDate = DateTime(sourceDate.year, sourceDate.month + duration, sourceDate.day);
          break;
        case '年':
          targetDate = DateTime(sourceDate.year + duration, sourceDate.month, sourceDate.day);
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
