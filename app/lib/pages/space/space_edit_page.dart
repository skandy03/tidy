import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'dart:io';
import '../../api/api_client.dart';
import '../../api/images_api.dart';
import '../../models/models.dart';
import '../../providers/space_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/house_provider.dart';
import '../../widgets/remote_image.dart';
import '../../widgets/budgeted_file_image.dart';
import '../../widgets/category_icon.dart';
import '../../widgets/danger_confirm_dialog.dart';
import '../qr/qr_label_page.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';

class SpaceEditPage extends StatefulWidget {
  final bool isAdd;
  final Space? space;
  final String? houseId;
  final String? parentId;

  const SpaceEditPage({
    super.key,
    required this.isAdd,
    this.space,
    this.houseId,
    this.parentId,
  });

  @override
  State<SpaceEditPage> createState() => _SpaceEditPageState();
}

class _SpaceEditPageState extends State<SpaceEditPage> {
  final _nameController = TextEditingController();
  String? _selectedIcon;
  String? _selectedParentId;
  String? _imagePath;
  // 刚拍照/选图后尚未上传完成时的本地预览文件
  File? _localPickedFile;
  String? _selectedDefaultCategoryId;

  // v1.8.2 B2：空名行内报错（errorText），输入后自动清除
  String? _nameError;

  // v1.7.26 P2-7：保存成功标记（放行 PopScope，避免保存后弹确认）
  bool _saved = false;

  // v1.7.26 P2-7：离开保护用初始值快照比较，避免逐个 onChange 插旗遗漏
  late String _initName;
  String? _initIcon;
  String? _initParentId;
  String? _initImagePath;
  String? _initDefaultCategoryId;

  bool get _dirty =>
      _nameController.text != _initName ||
      _selectedIcon != _initIcon ||
      _selectedParentId != _initParentId ||
      _imagePath != _initImagePath ||
      _selectedDefaultCategoryId != _initDefaultCategoryId;

  final List<Map<String, dynamic>> _iconOptions = [
    {'name': '文件夹', 'icon': Icons.folder_outlined},
    {'name': '房间', 'icon': Icons.meeting_room_outlined},
    {'name': '容器', 'icon': Icons.inventory_2_outlined},
    {'name': '箱子', 'icon': Icons.luggage_outlined},
    {'name': '书架', 'icon': Icons.book_outlined},
    {'name': '抽屉', 'icon': Icons.view_agenda_outlined},
    {'name': '柜子', 'icon': Icons.store_outlined},
    {'name': '盒子', 'icon': Icons.inbox_outlined},
    {'name': '沙发', 'icon': Icons.weekend_outlined},
    {'name': '床', 'icon': Icons.bed_outlined},
    {'name': '餐具', 'icon': Icons.restaurant_outlined},
    {'name': '马桶', 'icon': Icons.wc_outlined},
  ];

  @override
  void initState() {
    super.initState();
    if (widget.isAdd) {
      _selectedParentId = widget.parentId;
      // Inherit default category from parent space
      if (_selectedParentId != null) {
        final spaceProvider = context.read<SpaceProvider>();
        final parentSpace = spaceProvider.getSpaceById(_selectedParentId);
        if (parentSpace != null && parentSpace.defaultCategoryId != null) {
          _selectedDefaultCategoryId = parentSpace.defaultCategoryId;
        }
      }
    } else {
      _nameController.text = widget.space?.name ?? '';
      _selectedIcon = widget.space?.icon;
      _selectedParentId = widget.space?.parentId;
      _imagePath = widget.space?.imagePath;
      _selectedDefaultCategoryId = widget.space?.defaultCategoryId;
    }
    // v1.7.26 P2-7：记录初始快照，用于离开保护比较
    _initName = _nameController.text;
    _initIcon = _selectedIcon;
    _initParentId = _selectedParentId;
    _initImagePath = _imagePath;
    _initDefaultCategoryId = _selectedDefaultCategoryId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  /// v1.8.4 F 组：封面图入口不再按空间类型设门槛——一层 room 与容器一样
  /// 支持封面照片（展示层 SpaceAvatar 与服务端 PUT /spaces 本就支持）。
  /// 仅排除特殊空间（待整理/回收站/垃圾桶），正常空间一律可设封面。
  bool get _isContainer {
    if (widget.isAdd) {
      return true; // 新建态（有 houseId 即可），一层/二层统一可传封面
    }
    final type = widget.space?.type ?? '';
    return type != 'pending' && type != 'recycle' && type != 'trash';
  }

  @override
  Widget build(BuildContext context) {
    // v1.7.26 P2-7：有未保存修改时，返回前弹确认（保存成功后 _saved=true 放行）
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_saved || !_dirty) {
          if (context.mounted) Navigator.of(context).pop(result);
          return;
        }
        // v1.9.0 L1：统一危险确认组件——「放弃」红色危险按钮 + 不可恢复语义；
        // 默认焦点仍在「取消」（=继续编辑），离开语义不变（true 才放行 pop）。
        final leave = await showActionConfirmDialog(
          context: context,
          title: '放弃修改？',
          message: '当前修改尚未保存，确定要离开吗？',
          confirmLabel: '放弃修改',
          danger: true,
          dangerNote: '未保存的修改将丢失，无法恢复',
        );
        if (leave == true && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(widget.isAdd ? '添加空间' : '编辑空间'),
        actions: [
          if (!widget.isAdd && widget.space != null)
            IconButton(
              icon: const Icon(Icons.qr_code_2_outlined),
              tooltip: '二维码标签',
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => QrLabelPage.space(context, widget.space!),
                  ),
                );
              },
            ),
          TextButton(
            onPressed: _save,
            // v1.8.2 C：命中区撑到 48dp（视觉不变，上下各 4 透明命中扩展）
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            child: Text(widget.isAdd ? '添加' : '保存'),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('基本信息', style: AppText.titleMedium(context)),
                    const SizedBox(height: AppSpacing.lg),
                    TextField(
                      controller: _nameController,
                      onChanged: (_) {
                        // 输入即清除行内报错
                        if (_nameError != null && mounted) {
                          setState(() => _nameError = null);
                        }
                      },
                      decoration: InputDecoration(
                        labelText: '空间名称',
                        hintText: '例如：客厅、厨房、冰箱',
                        border: const OutlineInputBorder(),
                        errorText: _nameError,
                      ),
                      autofocus: widget.isAdd,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('外观', style: AppText.titleMedium(context)),
                    const SizedBox(height: AppSpacing.lg),
                    if (_isContainer) ...[
                      Text('封面图片', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      const SizedBox(height: AppSpacing.sm),
                      _buildImagePicker(),
                      const SizedBox(height: AppSpacing.lg),
                    ],
                    Text('选择图标', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: AppSpacing.sm),
                    Container(
                      width: double.infinity,
                      child: _buildIconSelector(),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('位置与分类', style: AppText.titleMedium(context)),
                    const SizedBox(height: AppSpacing.lg),
                    Text('选择位置（父空间）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: AppSpacing.sm),
                    _buildParentSpaceSelector(),
                    const SizedBox(height: AppSpacing.lg),
                    Text('默认分类（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: AppSpacing.xs),
                    Text('选择空间后物品分类自动填充', style: AppText.labelSmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: AppSpacing.sm),
                    _buildDefaultCategorySelector(),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xxl),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildImagePicker() {
    return Row(
      children: [
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: _localPickedFile != null
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: BudgetedFileImage(_localPickedFile!,
                      width: 60, height: 60, fit: BoxFit.cover),
                )
              : _imagePath != null && _imagePath!.isNotEmpty
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      child: RemoteImage(
                        imageFile: _imagePath,
                        tier: ImageTier.thumb,
                        width: 60,
                        height: 60,
                      ),
                    )
                  : IconButton(
                    tooltip: '更换头像',
                  icon: Icon(Icons.add_a_photo_outlined, color: Theme.of(context).colorScheme.outline),
                  onPressed: _pickImage,
                ),
        ),
        const SizedBox(width: AppSpacing.md),
        if ((_imagePath != null && _imagePath!.isNotEmpty) || _localPickedFile != null)
          TextButton(
            onPressed: () => setState(() {
              _imagePath = null;
              _localPickedFile = null;
            }),
            child: const Text('删除图片'),
          ),
      ],
    );
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final source = await showDialog<ImageSource>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择图片来源'),
        actions: [
          // v1.8.2 B3：显式取消入口（pop null 即取消）
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, ImageSource.camera),
            child: const Text('相机'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, ImageSource.gallery),
            child: const Text('相册'),
          ),
        ],
      ),
    );

    if (source != null) {
      final pickedFile = await picker.pickImage(source: source);
      if (pickedFile != null) {
        final appDir = await getApplicationDocumentsDirectory();
        final fileName = '${DateTime.now().millisecondsSinceEpoch}.jpg';
        final targetPath = '${appDir.path}/$fileName';
        // 压缩后先本地预览，再上传服务器
        File localFile = File(targetPath);
        try {
          final result = await FlutterImageCompress.compressAndGetFile(
            pickedFile.path, targetPath, quality: 70, minWidth: 800, minHeight: 800, format: CompressFormat.jpeg,
          );
          if (result != null) {
            localFile = File(result.path);
          }
        } catch (_) {
          localFile = File(pickedFile.path);
        }
        // 拍照来源且压缩成功：删除相机缓存临时文件（相册图片不动；压缩失败时缓存文件仍被使用，不删）
        if (source == ImageSource.camera && localFile.path != pickedFile.path) {
          try {
            final f = File(pickedFile.path);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
        if (mounted) {
          setState(() {
            _localPickedFile = localFile;
          });
        }
        try {
          final imagesApi = ImagesApi(ApiClient.instance);
          final serverFile = await imagesApi.uploadImage(localFile);
          if (mounted) {
            setState(() {
              _imagePath = serverFile;
            });
          }
          // 拍照来源：上传成功后删除本地压缩副本，预览回退服务器图
          if (source == ImageSource.camera) {
            try {
              if (mounted) setState(() => _localPickedFile = null);
              if (await localFile.exists()) await localFile.delete();
            } catch (_) {}
          }
        } catch (e) {
          debugPrint('图片上传失败: $e');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('图片上传失败，请检查服务器连接')),
            );
          }
        }
      }
    }
  }

  Widget _buildIconSelector() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _iconOptions.map((option) {
        final iconName = option['name'] as String;
        final isSelected = _selectedIcon == iconName;
        // v1.7.25 P2-2：图标选择器补 button/selected/label 语义（名称原本只定义不渲染）
        return Semantics(
          button: true,
          selected: isSelected,
          label: iconName,
          child: GestureDetector(
          onTap: () => setState(() => _selectedIcon = iconName),
          child: Tooltip(
            message: iconName,
            child: Container(
              // v1.7.26 P3-V8′：命中区补到 48dp（视觉图标仍 28）
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: isSelected ? Theme.of(context).colorScheme.primaryContainer : Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                border: isSelected ? Border.all(color: Theme.of(context).colorScheme.primary, width: 2) : null,
              ),
              child: Icon(
                option['icon'],
                color: isSelected ? Theme.of(context).colorScheme.onPrimaryContainer : Theme.of(context).colorScheme.outline,
                size: 28,
              ),
            ),
          ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildParentSpaceSelector() {
    final houseProvider = context.read<HouseProvider>();
    final spaceProvider = context.read<SpaceProvider>();
    final currentHouse = houseProvider.currentHouse;
    if (currentHouse == null) return const SizedBox();

    final allSpaces = spaceProvider.getAllSpacesExceptSpecial(currentHouse.id);
    final parentSpace = spaceProvider.getSpaceById(_selectedParentId);

    return Container(
      decoration: BoxDecoration(
        // v1.8.2 G7：描边+淡填充（对齐 chip 未选态），不再是裸描边
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      // v1.8.2 B7：读屏可识别（按钮 + 当前值）
      child: Semantics(
        button: true,
        label: '选择父空间',
        value: parentSpace != null
            ? spaceProvider.getSpacePath(parentSpace, includeSelf: true)
            : '顶层空间（${currentHouse.name}）',
        child: InkWell(
        onTap: () {
          showDialog(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('选择父空间'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      title: Text('顶层空间（${currentHouse.name}）'),
                      leading: const Icon(Icons.home_outlined),
                      selected: _selectedParentId == null,
                      onTap: () {
                        setState(() => _selectedParentId = null);
                        Navigator.pop(context);
                      },
                    ),
                    ..._buildSpaceTreeOptions(allSpaces, null),
                  ],
                ),
              ),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Icon(Icons.location_on_outlined, color: Theme.of(context).colorScheme.outline),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  parentSpace != null
                      ? spaceProvider.getSpacePath(parentSpace, includeSelf: true)
                      : '顶层空间（${currentHouse.name}）',
                ),
              ),
              Icon(Icons.arrow_drop_down_outlined, color: Theme.of(context).colorScheme.outline),
            ],
          ),
        ),
        ),
      ),
    );
  }

  List<Widget> _buildSpaceTreeOptions(List<Space> allSpaces, String? parentId, [int level = 0]) {
    final children = allSpaces.where((s) => s.parentId == parentId).toList();
    return children.map((space) {
      final excludeId = widget.space?.id;
      // v1.7.26 P2-6：排除自身及自身后代作父空间（防成环）
      final forbidden = excludeId == null
          ? <String>{}
          : context.read<SpaceProvider>().collectSubtreeIds(excludeId).toSet();
      final disabled = forbidden.contains(space.id);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.only(left: 16.0 * level + 16, right: AppSpacing.lg),
            title: Text(space.name),
            leading: const Icon(Icons.folder_outlined),
            selected: _selectedParentId == space.id,
            enabled: !disabled,
            onTap: () {
              setState(() => _selectedParentId = space.id);
              Navigator.pop(context);
            },
          ),
          ..._buildSpaceTreeOptions(allSpaces, space.id, level + 1),
        ],
      );
    }).toList();
  }

  Widget _buildDefaultCategorySelector() {
    return Consumer<CategoryProvider>(
      builder: (context, categoryProvider, _) {
        final categories = categoryProvider.categories;
        final selectedCategory = _selectedDefaultCategoryId != null
            ? categories.where((c) => c.id == _selectedDefaultCategoryId).firstOrNull
            : null;

        return Container(
          decoration: BoxDecoration(
            // v1.8.2 G7：描边+淡填充（对齐 chip 未选态）
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          // v1.8.2 B7：读屏可识别（按钮 + 当前值）
          child: Semantics(
            button: true,
            label: '选择默认分类',
            value: selectedCategory?.name ?? '不选择',
            child: InkWell(
            onTap: () {
              showDialog(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('选择默认分类'),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          title: const Text('不选择'),
                          leading: const Icon(Icons.block_outlined),
                          selected: _selectedDefaultCategoryId == null,
                          onTap: () {
                            setState(() => _selectedDefaultCategoryId = null);
                            Navigator.pop(context);
                          },
                        ),
                        ...categories.map((category) => ListTile(
                          title: Text(category.name),
                          leading: CategoryIcon(category: category.name, fallback: _getCategoryIcon(category.name)),
                          selected: _selectedDefaultCategoryId == category.id,
                          onTap: () {
                            setState(() => _selectedDefaultCategoryId = category.id);
                            Navigator.pop(context);
                          },
                        )),
                      ],
                    ),
                  ),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  Icon(Icons.category_outlined, color: Theme.of(context).colorScheme.outline),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(selectedCategory?.name ?? '不选择'),
                  ),
                  Icon(Icons.arrow_drop_down_outlined, color: Theme.of(context).colorScheme.outline),
                ],
              ),
            ),
          ),
        ),
      );
      },
    );
  }

  IconData _getCategoryIcon(String categoryName) {
    const icons = {
      '食品': Icons.local_dining_outlined,
      '药品': Icons.medication_outlined,
      '日用品': Icons.cleaning_services_outlined,
      '数码': Icons.devices_outlined,
      '美妆': Icons.spa_outlined,
      '书籍': Icons.menu_book_outlined,
      '衣物鞋包': Icons.checkroom_outlined,
      '玩具文具': Icons.toys_outlined,
      '家居工具': Icons.handyman_outlined,
      '户外出行': Icons.hiking_outlined,
      '证件票据': Icons.receipt_long_outlined,
      '其他': Icons.inventory_2_outlined,
    };
    return icons[categoryName] ?? Icons.category_outlined;
  }

  Future<void> _save() async {
    if (_nameController.text.trim().isEmpty) {
      // v1.8.2 B2：行内报错为主，SnackBar 兜底
      setState(() => _nameError = '请输入空间名称');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入空间名称')),
      );
      return;
    }

    final spaceProvider = context.read<SpaceProvider>();
    final name = _nameController.text.trim();
    try {
      if (widget.isAdd) {
        await spaceProvider.addSpace(
          houseId: widget.houseId!,
          name: name,
          parentId: _selectedParentId,
          icon: _selectedIcon,
          imagePath: _imagePath,
          defaultCategoryId: _selectedDefaultCategoryId,
        );
      } else {
        await spaceProvider.updateSpace(
          widget.space!,
          newName: name,
          newIcon: _selectedIcon,
          newImagePath: _imagePath,
          defaultCategoryId: _selectedDefaultCategoryId,
        );
        if (_selectedParentId != widget.space!.parentId) {
          await spaceProvider.moveSpace(widget.space!.id, _selectedParentId);
        }
      }
    } catch (e) {
      debugPrint('保存空间失败: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('保存失败，请检查网络后重试')),
      );
      return; // 失败保留表单
    }

    if (!mounted) return;
    _saved = true; // 放行 PopScope
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已保存「$name」')),
    );
    Navigator.pop(context);
  }
}
