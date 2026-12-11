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
import '../../widgets/category_icon.dart';
import '../qr/qr_label_page.dart';
import '../../theme/app_text.dart';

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
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool get _isContainer {
    if (widget.isAdd) {
      return _selectedParentId != null;
    }
    return widget.space?.type == 'container' || widget.space?.type == 'sub_container';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
            child: Text(widget.isAdd ? '添加' : '保存'),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('基本信息', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: '空间名称',
                        hintText: '例如：客厅、厨房、冰箱',
                        border: OutlineInputBorder(),
                      ),
                      autofocus: widget.isAdd,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('外观', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 16),
                    if (_isContainer) ...[
                      Text('封面图片', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      _buildImagePicker(),
                      const SizedBox(height: 16),
                    ],
                    Text('选择图标', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      child: _buildIconSelector(),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('位置与分类', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 16),
                    Text('选择位置（父空间）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 8),
                    _buildParentSpaceSelector(),
                    const SizedBox(height: 16),
                    Text('默认分类（选填）', style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 4),
                    Text('选择空间后物品分类自动填充', style: AppText.labelSmall(context).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 8),
                    _buildDefaultCategorySelector(),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 32),
          ],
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
            borderRadius: BorderRadius.circular(8),
          ),
          child: _localPickedFile != null
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(_localPickedFile!, fit: BoxFit.cover),
                )
              : _imagePath != null && _imagePath!.isNotEmpty
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: RemoteImage(
                        imageFile: _imagePath,
                        tier: ImageTier.thumb,
                        width: 60,
                        height: 60,
                      ),
                    )
                  : IconButton(
                  icon: Icon(Icons.add_a_photo_outlined, color: Theme.of(context).colorScheme.outline),
                  onPressed: _pickImage,
                ),
        ),
        const SizedBox(width: 12),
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
        final isSelected = _selectedIcon == option['name'];
        // v1.7.25 P2-2：图标选择器补 button/selected/label 语义（名称原本只定义不渲染）
        return Semantics(
          button: true,
          selected: isSelected,
          label: option['name'],
          child: GestureDetector(
          onTap: () => setState(() => _selectedIcon = option['name']),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isSelected ? Theme.of(context).colorScheme.primaryContainer : Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
              border: isSelected ? Border.all(color: Theme.of(context).colorScheme.primary, width: 2) : null,
            ),
            child: Icon(
              option['icon'],
              color: isSelected ? Theme.of(context).colorScheme.onPrimaryContainer : Theme.of(context).colorScheme.outline,
              size: 28,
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
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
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
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.location_on_outlined, color: Theme.of(context).colorScheme.outline),
              const SizedBox(width: 8),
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
    );
  }

  List<Widget> _buildSpaceTreeOptions(List<Space> allSpaces, String? parentId, [int level = 0]) {
    final children = allSpaces.where((s) => s.parentId == parentId).toList();
    return children.map((space) {
      final excludeId = widget.space?.id;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.only(left: 16.0 * level + 16, right: 16),
            title: Text(space.name),
            leading: const Icon(Icons.folder_outlined),
            selected: _selectedParentId == space.id,
            enabled: excludeId == null || space.id != excludeId,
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
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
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
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(Icons.category_outlined, color: Theme.of(context).colorScheme.outline),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(selectedCategory?.name ?? '不选择'),
                  ),
                  Icon(Icons.arrow_drop_down_outlined, color: Theme.of(context).colorScheme.outline),
                ],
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
    if (_nameController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入空间名称')),
      );
      return;
    }

    final spaceProvider = context.read<SpaceProvider>();

    if (widget.isAdd) {
      await spaceProvider.addSpace(
        houseId: widget.houseId!,
        name: _nameController.text,
        parentId: _selectedParentId,
        icon: _selectedIcon,
        imagePath: _imagePath,
        defaultCategoryId: _selectedDefaultCategoryId,
      );
    } else {
      await spaceProvider.updateSpace(
        widget.space!,
        newName: _nameController.text,
        newIcon: _selectedIcon,
        newImagePath: _imagePath,
        defaultCategoryId: _selectedDefaultCategoryId,
      );
      if (_selectedParentId != widget.space!.parentId) {
        await spaceProvider.moveSpace(widget.space!.id, _selectedParentId);
      }
    }

    if (mounted) {
      Navigator.pop(context);
    }
  }
}
