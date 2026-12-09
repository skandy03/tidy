// G4 详情页专属区块拆分：封面图片链路。
// part of item_detail_page.dart（同一 library）；方法体逐行搬移，逻辑零变化。
part of '../item_detail_page.dart';

/// 封面图片：仅详情页使用的区块（含移除/预览）。
mixin ItemDetailCover on State<ItemDetailPage> {
  // ==== 宿主 State 私有成员（同库字段直接满足以下抽象声明）====
  String? get _imagePath;
  set _imagePath(String? v);
  File? get _localPickedFile;
  set _localPickedFile(File? v);

  Widget _buildCoverSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('封面'),
        const SizedBox(height: 8),
        Row(
          children: [
            InkWell(
              onTap: _imagePath != null ? () => _showImagePreview() : null,
              child: Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: _localPickedFile != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(_localPickedFile!, fit: BoxFit.cover),
                      )
                    : _imagePath != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: RemoteImage(
                              imageFile: _imagePath,
                              tier: ImageTier.medium,
                              width: 100,
                              height: 100,
                            ),
                          )
                        : IconButton(
                        icon: Icon(Icons.add_a_photo_outlined, size: 40, color: Theme.of(context).colorScheme.outline),
                        onPressed: () => _showImagePicker(),
                      ),
              ),
            ),
            const SizedBox(width: 16),
            if (_imagePath != null)
              Column(
                children: [
                  TextButton(
                    onPressed: () => _showImagePicker(),
                    child: const Text('更换封面'),
                  ),
                  TextButton(
                    onPressed: () => _removeImage(),
                    child: const Text('删除封面'),
                  ),
                ],
              ),
          ],
        ),
      ],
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
