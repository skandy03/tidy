// G4 表单页专属区块拆分：封面图片链路 + 图书查询链路。
// part of item_form_page.dart（同一 library，私有成员直接可见）；
// 方法体逐行搬移，逻辑零变化。
part of '../item_form_page.dart';

/// 封面图片与图书查询：仅表单页使用的区块。
mixin ItemFormCoverBook on State<ItemFormPage> {
  // ==== 宿主 State 私有成员（同库字段直接满足以下抽象声明）====
  String? get _imagePath;
  set _imagePath(String? v);
  File? get _localPickedFile;
  set _localPickedFile(File? v);
  bool get _isRetryingBook;
  set _isRetryingBook(bool v);
  String? get _coverUploadState;
  set _coverUploadState(String? v);
  bool get _isRotatingCover;
  set _isRotatingCover(bool v);
  bool get _isCroppingCover;
  set _isCroppingCover(bool v);
  set _showBookNotFoundHint(bool v);
  String? get _selectedCategoryId;
  set _selectedCategoryId(String? v);
  set _selectedSubcategoryId(String? v);
  TextEditingController get _nameController;
  TextEditingController get _noteController;
  Map<String, String> get _customAttributes;

  // v1.13.3：封面提为独立卡（位于「基本信息」卡之前），结构同 basic_fields `_buildBasicInfoSection`。
  // ignore: unused_element — 被 item_form_page 的 build() 调用
  Widget _buildCoverCard() {
    return Card(
      shape: AppShape.card(BorderRadius.circular(AppRadius.lg)),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('封面', style: AppText.titleMedium(context)),
            const SizedBox(height: AppSpacing.sm),
            _buildCoverSection(),
            // v1.15.0 V5：封面上传分态文案（处理中 / 上传中 / 失败可保存时重试）
            if (_coverUploadState != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _coverUploadState == 'processing'
                    ? '处理中…'
                    : _coverUploadState == 'uploading'
                        ? '上传中…'
                        : '上传失败，保存时将自动重试',
                style: AppText.bodySmall(context).copyWith(
                  color: _coverUploadState == 'failed'
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // v1.13.3：封面预览主体（不再自带「封面」标题，标题由 `_buildCoverCard` 提供）。
  // ignore: unused_element — 被 `_buildCoverCard` 调用
  Widget _buildCoverSection() {
    final hasImage = _localPickedFile != null ||
        (_imagePath != null && _imagePath!.isNotEmpty);
    return InkWell(
      onTap: hasImage ? _showCoverEditSheet : () => _showImagePicker(),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        width: 100,
        height: 100,
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: hasImage
            ? Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: _localPickedFile != null
                          ? BudgetedFileImage(_localPickedFile!,
                              width: 100, height: 100, fit: BoxFit.cover)
                          : RemoteImage(
                              imageFile: _imagePath,
                              tier: ImageTier.thumb,
                              width: 100,
                              height: 100,
                            ),
                    ),
                  ),
                  // v1.13.3：有图态改 I4 同款编辑角标（24×24 black38 + 14dp 白图标），
                  // 点击进底部菜单，与详情页 / AI 识图页封面入口统一。
                  // v1.13.11 第 12 项（a11y）：视觉仍 24dp，命中区扩到 48×48。
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: Tooltip(
                          message: '更换封面',
                          child: Material(
                            color: Colors.black38,
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _showCoverEditSheet,
                              child: const SizedBox(
                                width: AppSpacing.xl,
                                height: 24,
                                child: Icon(Icons.edit_outlined, size: AppIconSize.badge, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_a_photo_outlined,
                      size: AppIconSize.lg,
                      color: Theme.of(context).colorScheme.outline),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '添加封面',
                    style: AppText.bodySmall(context)
                        .copyWith(color: Theme.of(context).colorScheme.outline),
                  ),
                ],
              ),
      ),
    );
  }

  /// v1.13.3：封面编辑底部菜单（四项），照搬详情页 `detail_sections/cover.dart` 结构；
  /// 只能调本 mixin 的 `_cropCover` / `_rotateCover` / `_showImagePicker`，不可调详情页私有方法。
  // ignore: unused_element — 被 `_buildCoverSection` 调用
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
              title: Text(_isCroppingCover ? '裁剪中…' : '裁剪封面'),
              subtitle: const Text('选取需要的区域，自由比例'),
              enabled: hasImage && !_isCroppingCover && !_isRotatingCover,
              onTap: () {
                Navigator.pop(sheetContext);
                _cropCover();
              },
            ),
            ListTile(
              leading: Icon(Icons.rotate_right_outlined, color: scheme.primary),
              title: Text(_isRotatingCover ? '旋转中…' : '旋转 90°'),
              subtitle: const Text('顺时针旋转九十度'),
              enabled: hasImage && !_isRotatingCover && !_isCroppingCover,
              onTap: () {
                Navigator.pop(sheetContext);
                _rotateCover();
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
                setState(() {
                  _imagePath = null;
                  _localPickedFile = null;
                });
              },
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }

  /// AI 识图 / 扫码流程产出的本地图片：先本地预览，再上传服务器
  Future<void> _adoptLocalImage(String path, {bool deleteAfterUpload = false}) async {
    final file = File(path);
    if (!await file.exists()) return;
    setState(() {
      _localPickedFile = file;
      _coverUploadState = 'uploading';
    });
    try {
      final imagesApi = ImagesApi(ApiClient.instance);
      final serverFile = await imagesApi.uploadImage(file);
      if (mounted) {
        setState(() {
          _imagePath = serverFile;
          _coverUploadState = null;
        });
      }
      // 拍照来源（AI识图/扫码拍照）：上传成功后删除本地副本，预览回退服务器图
      if (deleteAfterUpload) {
        try {
          if (mounted) setState(() => _localPickedFile = null);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('图片上传失败: $e');
      if (mounted) {
        setState(() {
          _imagePath = path;
          _coverUploadState = 'failed';
        });
      }
    }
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

        // 先用本地文件预览，再上传服务器
        setState(() {
          _localPickedFile = File(targetPath);
          _coverUploadState = 'uploading';
        });
        try {
          final imagesApi = ImagesApi(ApiClient.instance);
          final serverFile = await imagesApi.uploadImage(File(targetPath));
          if (mounted) {
            setState(() {
              _imagePath = serverFile;
              _coverUploadState = null;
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
            setState(() => _coverUploadState = 'failed');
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
        // v1.8.3 F：显式应用 EXIF 方向——新拍竖照不再横置（旋转的治本项）
        autoCorrectionAngle: true,
        format: CompressFormat.jpeg,
      );
      
      if (result == null) {
        await File(sourcePath).copy(targetPath);
      }
    } catch (e) {
      await File(sourcePath).copy(targetPath);
    }
  }

  /// v1.9.4 I11：表单封面裁剪——本地已选图直接裁；服务器图先下载原图再裁，
  /// 结果重新上传并切换 imagePath（旧图由孤儿 GC 收走）。自由比例矩形选区。
  Future<void> _cropCover() async {
    if (_isCroppingCover) return;
    setState(() => _isCroppingCover = true);
    final messenger = ScaffoldMessenger.of(context);
    final scheme = Theme.of(context).colorScheme;
    try {
      final imagesApi = ImagesApi(ApiClient.instance);
      String sourcePath;
      bool isTempSource = false;
      if (_localPickedFile != null) {
        sourcePath = _localPickedFile!.path;
      } else if (_imagePath != null && _imagePath!.isNotEmpty) {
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
      if (cropped == null || !mounted) return; // 取消：封面不变
      final serverFile = await imagesApi.uploadImage(File(cropped.path));
      if (!mounted) return;
      setState(() {
        _imagePath = serverFile;
        _localPickedFile = null;
      });
      if (isTempSource) {
        try {
          final f = File(sourcePath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('裁剪失败：${friendlyActionDetail(e.toString())}')));
      }
    } finally {
      if (mounted) setState(() => _isCroppingCover = false);
    }
  }

  /// v1.8.3 F：封面顺时针旋转 90°——本地已选图直接转；服务器图先下载原图再转，
  /// 旋转结果重新上传并切换 imagePath（旧图由孤儿 GC 收走）。
  Future<void> _rotateCover() async {
    if (_isRotatingCover) return;
    setState(() => _isRotatingCover = true);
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
        sourcePath =
            await ImageRotate.writeBytes(resp.bodyBytes, '${appDir.path}/rotate_src_${DateTime.now().millisecondsSinceEpoch}.jpg')
                .then((f) => f.path);
      } else {
        return;
      }
      final appDir = await getApplicationDocumentsDirectory();
      final targetPath = '${appDir.path}/rotated_${DateTime.now().millisecondsSinceEpoch}.jpg';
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
        messenger.showSnackBar(SnackBar(content: Text('旋转失败：${friendlyActionDetail(e.toString())}')));
      }
    } finally {
      if (mounted) setState(() => _isRotatingCover = false);
    }
  }

  Future<void> _downloadAndSetImage(String imageUrl) async {
    try {
      // 图书封面来自主服务 /api/books/covers/（JWT 鉴权）；
      // 仅当 URL 属于主服务时附加 token，绝不把 token 发给第三方图床。
      // v1.12.2：主服务 URL 附 token；豆瓣封面直链补 Referer（否则 403）。
      // v1.13.11 第 13 项：改为「守卫下载 → 先落本地 → 保存时才上传」——
      // 仅 https 公网、≤5MB、JPEG/PNG/WebP 魔数；命中后只做本地预览，
      // 不再抢先上传服务端（上传由保存动作触发，见 submit_flow）。
      final headers = bookCoverDownloadHeaders(
        imageUrl,
        baseUrl: ApiClient.instance.baseUrl,
        token: ApiClient.instance.token,
      );
      final GuardedImage image;
      try {
        image = await fetchRemoteImage(imageUrl, headers: headers);
      } on RemoteImageRejected catch (e) {
        debugPrint('图片下载被拒: $imageUrl -> ${e.reason}');
        return;
      }
      final appDir = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final tempPath = '${appDir.path}/temp_$stamp.${image.ext}';
      final tempFile = File(tempPath);
      await tempFile.writeAsBytes(image.bytes);

      final targetPath = '${appDir.path}/$stamp.jpg';
      await _compressAndSaveImage(tempPath, targetPath);

      if (await tempFile.exists()) {
        await tempFile.delete();
      }

      final targetFile = File(targetPath);
      final exists = await targetFile.exists();
      final length = exists ? await targetFile.length() : 0;
      debugPrint('图片下载压缩: $imageUrl -> $targetPath (exists=$exists, size=$length)');
      if (mounted && exists && length > 0) {
        setState(() {
          _localPickedFile = targetFile;
          // 不预先上传：保存动作里再传（见 submit_flow 的 _ensureCoverUploaded）
          _imagePath = null;
        });
      }
    } catch (e) {
      debugPrint('图片下载异常: $e');
    }
  }

  void _showBookSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildBookNotFoundHint() {
    return Card(
      color: AppColors.of(context).warning.withValues(alpha: AppDataPalette.functionIconTint), // alpha: 动态警示色淡填充
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '未查到这本书的信息，已填好 ISBN。可改书名重查，或手动补书名后保存。',
              style: AppText.bodySmall(context),
            ),
            const SizedBox(height: AppSpacing.md),
            // v1.8.3 E：补「AI 识图录入」快捷按钮（真机反馈查不到时想直接拍）；
            // Row→Wrap 防三个按钮挤行。
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  onPressed: _isRetryingBook ? null : _retryBookByTitle,
                  icon: const Icon(Icons.search_outlined),
                  label: const Text('按书名重查'),
                ),
                TextButton.icon(
                  onPressed: _aiDescribeBook,
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('AI 描述录入'),
                ),
                TextButton.icon(
                  onPressed: _openAiVisionScan,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('AI 识图录入'),
                ),
              ],
            ),
            if (_isRetryingBook)
              const LinearProgressIndicator(minHeight: 2),
          ],
        ),
      ),
    );
  }

  Future<void> _aiDescribeBook() async {
    await Clipboard.setData(ClipboardData(text: _nameController.text));
    if (!mounted) return;
    // pushReplacement: AiChatPage pushes a form again on completion.
    await Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (context) => const AiChatPage()),
    );
  }

  /// v1.8.3 E：扫码查不到时直达 AI 识图录入（对齐 item_form 既有识图入口模式）。
  /// 当前表单已填好的 ISBN 不丢弃——识图页录入完成返回后由用户自行决定去留。
  Future<void> _openAiVisionScan() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const AiVisionScanPage()),
    );
  }

  Future<void> _retryBookByTitle() async {
    final initial = _nameController.text;
    final controller = TextEditingController(text: initial);
    controller.selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('按书名重查'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '书名',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('搜索'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty) return;
    if (!mounted) return;

    setState(() => _isRetryingBook = true);
    try {
      final api = BooksApi(
        const BookMainTransport(),
        sourceConfig: context.read<SettingsProvider>().bookSourceConfig,
      );
      final candidates = await api.search(title);
      if (!mounted) return;
      if (candidates.isEmpty) {
        setState(() => _isRetryingBook = false);
        _showBookSnack('没搜到，表单内容已保留');
        return;
      }

      BookLookup? book;
      if (candidates.length == 1) {
        book = await api.fetchBySubject(candidates.first.subjectId);
      } else {
        book = await _pickBookCandidate(context, candidates, api);
      }
      if (!mounted) return;
      setState(() => _isRetryingBook = false);
      if (book == null || !book.found) {
        _showBookSnack('没搜到，表单内容已保留');
        return;
      }
      await _applyBookLookup(book);
    } on BookSvcUnavailable catch (_) {
      if (mounted) setState(() => _isRetryingBook = false);
      _showBookSnack('查书服务未连接');
    } catch (e) {
      debugPrint('重查失败: $e');
      if (mounted) setState(() => _isRetryingBook = false);
      _showBookSnack('重查失败，请稍后重试');
    }
  }

  Future<BookLookup?> _pickBookCandidate(
    BuildContext context,
    List<BookCandidate> candidates,
    BooksApi api,
  ) async {
    return showModalBottomSheet<BookLookup>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text('选择版本', style: AppText.bodyMedium(context).copyWith(fontWeight: FontWeight.w600)),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: candidates.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, index) {
                  final candidate = candidates[index];
                  return ListTile(
                    leading: candidate.coverUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: candidate.coverUrl,
                            httpHeaders: const {'Referer': 'https://m.douban.com/'},
                            width: 36,
                            height: 50,
                            fit: BoxFit.cover,
                            cacheManager: AppImageCacheManager.instance,
                            placeholder: (_, _) => const Icon(Icons.book_outlined),
                            errorWidget: (_, _, _) => const Icon(Icons.book_outlined),
                          )
                        : const Icon(Icons.book_outlined),
                    title: Text(candidate.title),
                    subtitle: Text(candidate.subtitle),
                    onTap: () async {
                      final result = await api.fetchBySubject(candidate.subjectId);
                      if (ctx.mounted) Navigator.pop(ctx, result);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _applyBookLookup(BookLookup book) async {
    if (book.title.isNotEmpty) _nameController.text = book.title;

    final attributeProvider = context.read<AttributeProvider>();
    // Drop stale book fields from the first scan so a retry cannot duplicate them.
    final noteParts = _noteController.text
        .split('\n')
        .where((line) =>
            !line.startsWith('描述:') &&
            !line.startsWith('作者:') &&
            !line.startsWith('出版社:'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    final categoryId = _selectedCategoryId;
    if (categoryId != null && categoryId.isNotEmpty) {
      // Category may have changed from 其他 to 书籍; re-read its attributes.
      final attributes = await attributeProvider.getAttributesForCategory(categoryId);
      final attrByName = {for (final attr in attributes) attr.name: attr};
      final fields = <String, String>{
        '作者': book.authors.join('、'),
        '出版社': book.publisher,
        '描述': _clipText(book.intro, 200),
      };
      final matched = <String>{};
      for (final entry in fields.entries) {
        if (entry.value.isEmpty) continue;
        final attr = attrByName[entry.key];
        if (attr != null) {
          _customAttributes[attr.id] = entry.value;
          matched.add(entry.key);
        }
      }
      for (final entry in fields.entries) {
        if (entry.value.isNotEmpty && !matched.contains(entry.key)) {
          noteParts.add('${entry.key}: ${entry.value}');
        }
      }
    } else {
      if (book.authors.isNotEmpty) noteParts.add('作者: ${book.authors.join('、')}');
      if (book.publisher.isNotEmpty) noteParts.add('出版社: ${book.publisher}');
      if (book.intro.isNotEmpty) noteParts.add('描述: ${_clipText(book.intro, 200)}');
    }
    _noteController.text = noteParts.join('\n');

    if (book.coverUrl != null && book.coverUrl!.isNotEmpty) {
      await _downloadAndSetImage(book.coverUrl!);
    }
    // 重查路径同样应用二级分类提示
    await _applySubcategoryHint(book.subcategory);
    if (mounted) setState(() => _showBookNotFoundHint = false);
  }

  /// 二级分类 match-or-create：已存在同名则选中，不存在则自动创建（与 AI 识别一致）。
  Future<void> _applySubcategoryHint(String hint) async {
    if (hint.isEmpty) return;
    final categoryId = _selectedCategoryId;
    if (categoryId == null || categoryId.isEmpty) return;
    final categoryProvider = context.read<CategoryProvider>();
    final existing = categoryProvider.getSubcategoriesForCategory(categoryId);
    final matched = existing.firstWhereOrNull((s) => s.name == hint);
    if (matched != null) {
      if (mounted) setState(() => _selectedSubcategoryId = matched.id);
      return;
    }
    final currentHouse = context.read<HouseProvider>().currentHouse;
    if (currentHouse == null) return;
    await categoryProvider.addSubcategory(categoryId: categoryId, name: hint);
    final refreshed = categoryProvider.getSubcategoriesForCategory(categoryId);
    final created = refreshed.firstWhereOrNull((s) => s.name == hint);
    if (created != null && mounted) {
      setState(() => _selectedSubcategoryId = created.id);
    }
  }
}

// 原 State 静态工具，随迁为顶层函数（调用方在本文件与 ai_prefill.dart 内）
String _clipText(String text, int max) =>
    text.length <= max ? text : text.substring(0, max);
