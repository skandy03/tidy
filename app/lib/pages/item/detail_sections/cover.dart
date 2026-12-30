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

  // ignore: unused_element — 被其它分节 mixin 调用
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
            // v1.15.3 B5：仅源卡片传 heroTag 且封面有图时才飞，
            // flightShuttleBuilder 固定超椭圆 + cover，避免形变跳动。
            child: _heroCover(
              enabled: widget.heroTag != null && hasImage,
              radius: radius,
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
                      child: BudgetedFileImage(_localPickedFile!,
                          width: coverWidth, height: coverHeight, fit: BoxFit.cover),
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
                          size: AppIconSize.feature,
                          color: Theme.of(context).colorScheme.outline,
                        ),
              ),
            ),
          ),
          // v1.9.4 I4：四角标合并为右下单一「编辑」入口，点开底部菜单四项
          Positioned(
            right: 6,
            bottom: 6,
            child: _coverBadge(
              icon: Icons.edit_outlined,
              tooltip: '编辑封面',
              onPressed: _showCoverEditSheet,
            ),
          ),
        ],
      ),
    );
  }

  /// v1.15.3 B5：封面 Hero 飞行装饰（超椭圆 + cover，选择模式/无图不飞）。
  Widget _heroCover({
    required bool enabled,
    required BorderRadius radius,
    required Widget child,
  }) {
    if (!enabled) return child;
    return Hero(
      tag: widget.heroTag!,
      flightShuttleBuilder: (ctx, animation, direction, fromCtx, toCtx) =>
          ClipRSuperellipse(
            borderRadius: radius,
            child: child,
          ),
      child: child,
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
        messenger.showSnackBar(SnackBar(content: Text('旋转失败：${friendlyErrorDetail(e.toString())}')));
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
        messenger.showSnackBar(SnackBar(content: Text('裁剪失败：${friendlyErrorDetail(e.toString())}')));
      }
    } finally {
      if (mounted) setState(() => _isCroppingDetailCover = false);
    }
  }

  /// #148 P2a：角标改为 24×24 半透明黑纱底 + 白色小图标，
  /// 「印在图上」不遮挡画面（原 30×30 不透明白底圆钮悬出图外）。
  /// v1.9.4 I4：封面编辑统一入口——底部菜单四项（更换/裁剪/旋转/删除）。
  /// 无图时仅「更换」可用；旋转/裁剪进行中对应项禁用并显示进度文案。
  void _showCoverEditSheet() {
    final scheme = Theme.of(context).colorScheme;
    final hasImage = _localPickedFile != null ||
        (_imagePath != null && _imagePath!.isNotEmpty);
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  Icon(Icons.edit_outlined, size: AppIconSize.md, color: scheme.primary),
                  const SizedBox(width: 10),
                  Text('编辑封面', style: AppText.titleMedium(context)),
                ],
              ),
            ),
            ListTile(
              leading: Icon(Icons.add_a_photo_outlined, color: scheme.primary),
              title: const Text('更换图片'),
              subtitle: Text(hasImage ? '从相机或相册重新选择' : '添加一张封面图片'),
              onTap: () {
                Navigator.pop(sheetContext);
                _showImagePicker();
              },
            ),
            ListTile(
              leading: Icon(Icons.crop_outlined, color: scheme.primary),
              title: Text(_isCroppingDetailCover ? '裁剪中…' : '裁剪封面'),
              subtitle: const Text('选取需要的区域，自由比例'),
              enabled: hasImage && !_isCroppingDetailCover && !_isRotatingDetailCover,
              onTap: () {
                Navigator.pop(sheetContext);
                _cropDetailCover();
              },
            ),
            ListTile(
              leading: Icon(Icons.rotate_right_outlined, color: scheme.primary),
              title: Text(_isRotatingDetailCover ? '旋转中…' : '旋转 90°'),
              subtitle: const Text('顺时针旋转九十度'),
              enabled: hasImage && !_isRotatingDetailCover && !_isCroppingDetailCover,
              onTap: () {
                Navigator.pop(sheetContext);
                _rotateDetailCover();
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: scheme.error),
              title: Text(
                '删除封面',
                style: AppText.bodyLarge(context).copyWith(color: scheme.error),
              ),
              enabled: hasImage,
              onTap: () {
                Navigator.pop(sheetContext);
                _removeImage();
              },
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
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
      // v1.13.11 第 12 项（a11y）：视觉仍 24dp 角标，命中区扩到 48×48
      child: SizedBox(
        width: 48,
        height: 48,
        child: Align(
          alignment: Alignment.bottomRight,
          child: Material(
            color: Colors.black38,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: SizedBox(
                width: AppSpacing.xl,
                height: 24,
                child: Icon(icon, size: AppIconSize.badge, color: Colors.white),
              ),
            ),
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
