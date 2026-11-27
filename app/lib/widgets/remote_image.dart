import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../api/api_client.dart';
import '../api/images_api.dart';

/// 网络图片公共组件：imagePath 为服务端文件名（如 uuid.jpg）。
/// tier: thumb（列表）/ medium（详情）/ original（大图预览）。
class RemoteImage extends StatelessWidget {
  final String? imageFile;
  final ImageTier tier;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? placeholder;
  final BorderRadius? borderRadius;

  static final ImagesApi _imagesApi = ImagesApi(ApiClient.instance);

  const RemoteImage({
    super.key,
    required this.imageFile,
    this.tier = ImageTier.thumb,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.placeholder,
    this.borderRadius,
  });

  String get _url {
    final file = imageFile ?? '';
    switch (tier) {
      case ImageTier.thumb:
        return _imagesApi.thumbUrl(file);
      case ImageTier.medium:
        return _imagesApi.mediumUrl(file);
      case ImageTier.original:
        return _imagesApi.originalUrl(file);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (imageFile == null || imageFile!.isEmpty) {
      return placeholder ??
          Container(
            width: width,
            height: height,
            color: Colors.grey[200],
            child: const Icon(Icons.inventory_2, color: Colors.grey),
          );
    }

    Widget image = CachedNetworkImage(
      imageUrl: _url,
      httpHeaders: _imagesApi.authHeaders,
      width: width,
      height: height,
      fit: fit,
      cacheManager: AppImageCacheManager.instance,
      placeholder: (context, url) =>
          placeholder ??
          Container(
            width: width,
            height: height,
            color: Colors.grey[200],
            child: const Center(
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
      errorWidget: (context, url, error) => Container(
        width: width,
        height: height,
        color: Colors.grey[200],
        child: const Icon(Icons.image_not_supported_outlined, color: Colors.grey),
      ),
    );

    if (borderRadius != null) {
      image = ClipRRect(borderRadius: borderRadius!, child: image);
    }
    return image;
  }
}

enum ImageTier { thumb, medium, original }

/// 全局图片缓存管理：LRU 上限 2000 个对象，90 天过期。
/// 新版 flutter_cache_manager：Config 为抽象类，通过 super 构造参数配置。
class AppImageCacheManager extends CacheManager {
  static const _key = 'nestbackImageCache';
  static AppImageCacheManager? _instance;

  factory AppImageCacheManager() =>
      _instance ??= AppImageCacheManager._();

  static AppImageCacheManager get instance =>
      _instance ??= AppImageCacheManager._();

  AppImageCacheManager._()
      : super(
          Config(
            _key,
            stalePeriod: const Duration(days: 90),
            maxNrOfCacheObjects: 2000,
          ),
        );
}
