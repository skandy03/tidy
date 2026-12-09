// G4 详情页专属区块拆分：封面图片链路。
// part of item_detail_page.dart（同一 library）；方法体逐行搬移，逻辑零变化。
part of '../item_detail_page.dart';

/// 封面缩略图（名片头部用）：有图可点开预览，角标圆钮承载更换/删除。
/// 替代旧版「100px 小图 + 两个裸文字链接」的草稿式布局。
mixin ItemDetailCover on State<ItemDetailPage> {
  // ==== 宿主 State 私有成员（同库字段直接满足以下抽象声明）====
  String? get _imagePath;
  set _imagePath(String? v);
  File? get _localPickedFile;
  set _localPickedFile(File? v);

  Widget _buildCoverThumb() {
    final hasImage = _localPickedFile != null ||
        (_imagePath != null && _imagePath!.isNotEmpty);
    const radius = BorderRadius.all(Radius.circular(12));
    return SizedBox(
      width: 96,
      height: 124,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          InkWell(
            onTap: hasImage ? _showImagePreview : _showImagePicker,
            borderRadius: radius,
            child: Container(
              width: 96,
              height: 124,
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                borderRadius: radius,
              ),
              child: _localPickedFile != null
                  ? ClipRRect(
                      borderRadius: radius,
                      child: Image.file(_localPickedFile!, fit: BoxFit.cover),
                    )
                  : _imagePath != null && _imagePath!.isNotEmpty
                      ? ClipRRect(
                          borderRadius: radius,
                          child: RemoteImage(
                            imageFile: _imagePath,
                            tier: ImageTier.medium,
                            width: 96,
                            height: 124,
                          ),
                        )
                      : Icon(
                          Icons.add_a_photo_outlined,
                          size: 36,
                          color: Theme.of(context).colorScheme.outline,
                        ),
            ),
          ),
          // 右下角：添加/更换封面
          Positioned(
            right: -8,
            bottom: -8,
            child: _coverBadge(
              icon: hasImage ? Icons.edit_outlined : Icons.add_a_photo_outlined,
              tooltip: hasImage ? '更换封面' : '添加封面',
              onPressed: _showImagePicker,
            ),
          ),
          // 左下角：删除封面（有图才显示）
          if (hasImage)
            Positioned(
              left: -8,
              bottom: -8,
              child: _coverBadge(
                icon: Icons.delete_outline,
                tooltip: '删除封面',
                onPressed: _removeImage,
              ),
            ),
        ],
      ),
    );
  }

  Widget _coverBadge({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        shape: CircleBorder(
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        elevation: 1,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(icon, size: 17, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }

  Future<void> _showImagePicker() async {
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
        
        await _compressAndSaveImage(pickedFile.path, targetPath);

        // 拍照来源：压缩完成后删除相机缓存临时文件（相册图片不动）
        if (source == ImageSource.camera) {
          try {
            final f = File(pickedFile.path);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }

        // 先本地预览，再上传服务器
        setState(() {
          _localPickedFile = File(targetPath);
        });
        try {
          final imagesApi = ImagesApi(ApiClient.instance);
          final serverFile = await imagesApi.uploadImage(File(targetPath));
          if (mounted) {
            setState(() {
              _imagePath = serverFile;
            });
          }
          // 拍照来源：上传成功后删除本地压缩副本，预览回退服务器图
          if (source == ImageSource.camera) {
            try {
              if (mounted) setState(() => _localPickedFile = null);
              final f = File(targetPath);
              if (await f.exists()) await f.delete();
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

  Future<void> _compressAndSaveImage(String sourcePath, String targetPath) async {
    try {
      final result = await FlutterImageCompress.compressAndGetFile(
        sourcePath,
        targetPath,
        quality: 70,
        minWidth: 1200,
        minHeight: 1200,
        format: CompressFormat.jpeg,
      );
      
      if (result == null) {
        await File(sourcePath).copy(targetPath);
      }
    } catch (e) {
      await File(sourcePath).copy(targetPath);
    }
  }

  void _removeImage() {
    setState(() {
      _imagePath = null;
      _localPickedFile = null;
    });
  }

  void _showImagePreview() {
    if (_imagePath == null || _imagePath!.isEmpty) return;
    showPhotoPreview(context, _imagePath!);
  }
}
