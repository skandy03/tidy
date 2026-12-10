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
    // G2c：封面放大 96×124 → 128×192（1:1.5 书籍装帧/海报标准比例），
    // 图源 tier 维持 medium 不升级（加载成本不变），圆角 12 与 24dp 角标位置不变。
    const coverWidth = 128.0;
    const coverHeight = 192.0;
    return SizedBox(
      width: coverWidth,
      height: coverHeight,
      child: Stack(
        children: [
          InkWell(
            onTap: hasImage ? _showImagePreview : _showImagePicker,
            borderRadius: radius,
            child: Container(
              width: coverWidth,
              height: coverHeight,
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
                            width: coverWidth,
                            height: coverHeight,
                          ),
                        )
                      : Icon(
                          Icons.add_a_photo_outlined,
                          size: 36,
                          color: Theme.of(context).colorScheme.outline,
                        ),
            ),
          ),
          // 右下角：添加/更换封面（#148 P2：内嵌图内，半透明 scrim 不遮画面）
          Positioned(
            right: 6,
            bottom: 6,
            child: _coverBadge(
              icon: hasImage ? Icons.edit_outlined : Icons.add_a_photo_outlined,
              tooltip: hasImage ? '更换封面' : '添加封面',
              onPressed: _showImagePicker,
            ),
          ),
          // 左下角：删除封面（有图才显示）
          if (hasImage)
            Positioned(
              left: 6,
              bottom: 6,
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

  /// #148 P2a：角标改为 24×24 半透明黑纱底 + 白色小图标，
  /// 「印在图上」不遮挡画面（原 30×30 不透明白底圆钮悬出图外）。
  Widget _coverBadge({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black38,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: 24,
            height: 24,
            child: Icon(icon, size: 14, color: Colors.white),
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

  /// #148 P2b（用户拍板 2026-12-10 11:11）：删除封面加二次确认。
  Future<void> _removeImage() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除封面图片？'),
        content: const Text('删除后物品将显示为默认占位图。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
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
