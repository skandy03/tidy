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
          // v1.9.2 E4：右上角旋转 90°（有图才显示）——详情页此前无处旋转已上传封面
          if (hasImage)
            Positioned(
              right: 6,
              top: 6,
              child: _coverBadge(
                icon: Icons.rotate_right_outlined,
                tooltip: _isRotatingDetailCover ? '旋转中…' : '旋转 90°',
                onPressed: _isRotatingDetailCover ? () {} : _rotateDetailCover,
              ),
            ),
          // v1.9.3 H4：左上角裁剪（有图才显示，与旋转角标对称）——
          // 背景太大突出不了主要物品，自由比例矩形选区拖动/缩放裁剪。
          if (hasImage)
            Positioned(
              left: 6,
              top: 6,
              child: _coverBadge(
                icon: Icons.crop_outlined,
                tooltip: _isCroppingDetailCover ? '裁剪中…' : '裁剪封面',
                onPressed: _isCroppingDetailCover ? () {} : _cropDetailCover,
              ),
            ),
        ],
      ),
    );
  }

  // v1.9.2 E4：详情页封面旋转状态（mixin 自有字段，不占宿主抽象声明）
  bool _isRotatingDetailCover = false;

  /// v1.9.2 E4：详情页封面顺时针旋转 90°——复用表单页 `_rotateCover` 同款流程
  /// （服务器图下载原图 → 字节级旋转 → 重新上传 → 切 imagePath，旧图孤儿 GC 收走）。
  Future<void> _rotateDetailCover() async {
    if (_isRotatingDetailCover) return;
    setState(() => _isRotatingDetailCover = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final imagesApi = ImagesApi(ApiClient.instance);
      String sourcePath;
      if (_localPickedFile != null) {
        sourcePath = _localPickedFile!.path;
      } else if (_imagePath != null && _imagePath!.isNotEmpty) {
        // 下载服务器原图字节到临时文件
        final uri = Uri.parse(imagesApi.originalUrl(_imagePath!));
        final resp = await http.get(uri, headers: imagesApi.authHeaders);
        if (resp.statusCode != 200) {
          throw ApiException(resp.statusCode, '原图下载失败（${resp.statusCode}）');
        }
        final appDir = await getApplicationDocumentsDirectory();
        sourcePath = (await ImageRotate.writeBytes(resp.bodyBytes,
                '${appDir.path}/rotate_src_${DateTime.now().millisecondsSinceEpoch}.jpg'))
            .path;
      } else {
        return;
      }
      final appDir = await getApplicationDocumentsDirectory();
      final targetPath =
          '${appDir.path}/rotated_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await ImageRotate.rotate90(sourcePath: sourcePath, targetPath: targetPath);
      final serverFile = await imagesApi.uploadImage(File(targetPath));
      if (!mounted) return;
      setState(() {
        _imagePath = serverFile;
        _localPickedFile = null;
      });
      // 清理旋转中间文件
      for (final p in [sourcePath, targetPath]) {
        try {
          if (p.contains('rotate_src_') || p.contains('rotated_')) {
            final f = File(p);
            if (await f.exists()) await f.delete();
          }
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('旋转失败：${e.toString()}')));
      }
    } finally {
      if (mounted) setState(() => _isRotatingDetailCover = false);
    }
  }

  // v1.9.3 H4：详情页封面裁剪状态（mixin 自有字段，不占宿主抽象声明）
  bool _isCroppingDetailCover = false;

  /// v1.9.3 H4：详情页封面裁剪——复用 E4 旋转链路（本地已选文件直用 /
  /// 服务器封面下载原图 → ImageCropper 自由比例矩形裁剪 → 重新上传 →
  /// 切 imagePath，旧图孤儿 GC 收走）。裁剪不锁比例，与头像 1:1 区分。
  Future<void> _cropDetailCover() async {
    if (_isCroppingDetailCover) return;
    setState(() => _isCroppingDetailCover = true);
    final messenger = ScaffoldMessenger.of(context);
    // AndroidUiSettings 的主题色在异步下载前取好，避免 await 后用 context
    final scheme = Theme.of(context).colorScheme;
    try {
      final imagesApi = ImagesApi(ApiClient.instance);
      String sourcePath;
      bool isTempSource = false;
      if (_localPickedFile != null) {
        sourcePath = _localPickedFile!.path;
      } else if (_imagePath != null && _imagePath!.isNotEmpty) {
        // 下载服务器原图字节到临时文件
        final uri = Uri.parse(imagesApi.originalUrl(_imagePath!));
        final resp = await http.get(uri, headers: imagesApi.authHeaders);
        if (resp.statusCode != 200) {
          throw ApiException(resp.statusCode, '原图下载失败（${resp.statusCode}）');
        }
        final appDir = await getApplicationDocumentsDirectory();
        sourcePath = (await ImageRotate.writeBytes(resp.bodyBytes,
                '${appDir.path}/crop_src_${DateTime.now().millisecondsSinceEpoch}.jpg'))
            .path;
        isTempSource = true;
      } else {
        return;
      }
      final cropped = await ImageCropper().cropImage(
        sourcePath: sourcePath,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: '裁剪封面',
            toolbarColor: scheme.primary,
            toolbarWidgetColor: scheme.onPrimary,
            cropStyle: CropStyle.rectangle,
            lockAspectRatio: false,
          ),
          IOSUiSettings(
            title: '裁剪封面',
            aspectRatioLockEnabled: false,
            resetAspectRatioEnabled: true,
          ),
        ],
      );
      if (cropped == null) return; // 取消裁剪：封面不变
      final serverFile = await imagesApi.uploadImage(File(cropped.path));
      if (!mounted) return;
      setState(() {
        _imagePath = serverFile;
        _localPickedFile = null;
      });
      // 清理裁剪中间文件（仅本方法生成的 crop_src_*）
      if (isTempSource) {
        try {
          final f = File(sourcePath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('裁剪失败：${e.toString()}')));
      }
    } finally {
      if (mounted) setState(() => _isCroppingDetailCover = false);
    }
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
  /// v1.8.2 D：收敛共享危险确认（删除封面可重选图恢复，danger=false 但样式统一）。
  Future<void> _removeImage() async {
    final confirmed = await showActionConfirmDialog(
      context: context,
      title: '删除封面图片？',
      message: '删除后物品将显示为默认占位图。',
      confirmLabel: '删除',
      danger: true,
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
