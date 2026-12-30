import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../api/images_api.dart';
import '../providers/settings_provider.dart';
import '../services/image_cache_repository.dart';
import '../theme/app_spacing.dart';

/// 网络图片公共组件：imageFile 为服务端文件名。
/// tier: thumb（列表/省流量）/ medium（详情与全屏预览）。
/// 客户端已不再请求 original（枚举保留仅因服务端端点/旧客户端仍需）。
class RemoteImage extends StatelessWidget {
  final String? imageFile;
  final ImageTier tier;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? placeholder;

  /// v1.15.3 C2：占位底入口；默认浅色 surfaceContainerLow、深色 surfaceContainerHighest，
  /// 深色下与卡片底（surfaceContainerLow）拉开一档，消除「隐形破口」。
  final Color? placeholderSurface;
  final BorderRadius? borderRadius;

  /// v1.13.12 第 10 项（M-18）：解码预算透传（按展示尺寸限制解码边长）。
  final int? memCacheWidth;
  final int? memCacheHeight;

  /// 全屏预览等用户主动点开的场景传 false：省流量模式下仍加载 medium，保清晰度。
  /// 默认 true：省流量开启时把 medium 降级为 thumb（200px）。
  final bool respectDataSaver;

  /// v1.9.7 O 组：自定义 URL 生成器。传入时覆盖默认 /api/images 路径，
  /// 用于孤儿图走 owner-only 端点。默认 null——全库其它调用点零感知。
  /// Bearer headers 仍走 _imagesApi.authHeaders（与端点无关）。
  final String Function(String file, ImageTier tier)? urlBuilder;

  static final ImagesApi _imagesApi = ImagesApi(ApiClient.instance);

  const RemoteImage({
    super.key,
    required this.imageFile,
    this.tier = ImageTier.thumb,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.placeholder,
    this.placeholderSurface,
    this.borderRadius,
    this.memCacheWidth,
    this.memCacheHeight,
    this.respectDataSaver = true,
    this.urlBuilder,
  });

  String _urlFor(bool dataSaver) {
    final file = imageFile ?? '';
    // 省流量模式：medium（详情自动加载）降级为 thumb；全屏预览 respectDataSaver=false 不受影响。
    final effective = dataSaver && respectDataSaver && tier == ImageTier.medium
        ? ImageTier.thumb
        : tier;
    if (urlBuilder != null) return urlBuilder!(file, effective);
    switch (effective) {
      case ImageTier.thumb:
        return _imagesApi.thumbUrl(file);
      case ImageTier.medium:
        return _imagesApi.mediumUrl(file);
      case ImageTier.original:
        return _imagesApi.originalUrl(file);
    }
  }

  Color _surface(BuildContext context) {
    if (placeholderSurface != null) return placeholderSurface!;
    final cs = Theme.of(context).colorScheme;
    return Theme.of(context).brightness == Brightness.dark
        ? cs.surfaceContainerHighest
        : cs.surfaceContainerLow;
  }

  @override
  Widget build(BuildContext context) {
    if (imageFile == null || imageFile!.isEmpty) {
      return placeholder ??
          Container(
            width: width,
            height: height,
            color: _surface(context),
            child: Icon(Icons.inventory_2_outlined, color: Theme.of(context).colorScheme.outline),
          );
    }

    // G1：select 只订阅 dataSaverMode——设置页其它开关变化不再触发
    // 全部图片位重建（列表页一次 notify 曾连带 10+ 处 RemoteImage 重挂载）。
    // 开关切换后本组件仍会重建，重新按当前档位取 URL。
    final dataSaver = context.select<SettingsProvider, bool>((s) => s.dataSaverMode);

    Widget image = CachedNetworkImage(
      imageUrl: _urlFor(dataSaver),
      httpHeaders: _imagesApi.authHeaders,
      width: width,
      height: height,
      fit: fit,
      cacheManager: AppImageCacheManager.instance,
      memCacheWidth: memCacheWidth,
      memCacheHeight: memCacheHeight,
      placeholder: (context, url) =>
          placeholder ??
          Container(
            width: width,
            height: height,
            color: _surface(context),
            child: const Center(
              child: SizedBox(
                width: AppSpacing.lg,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
      errorWidget: (context, url, error) => Container(
        width: width,
        height: height,
        color: _surface(context),
        child: Icon(Icons.image_not_supported_outlined, color: Theme.of(context).colorScheme.outline),
      ),
    );

    if (borderRadius != null) {
      image = ClipRRect(borderRadius: borderRadius!, child: image);
    }
    return image;
  }
}

// 客户端已不请求原图；保留枚举仅为兼容服务端端点与旧客户端调用。
enum ImageTier { thumb, medium, original }

/// 全局图片缓存管理：字节容量上限 100MB（LRU）+ 30 天未访问过期，双触发。
/// maxNrOfCacheObjects 设为极大值以禁用库原生的「对象数」淘汰，改由
/// ByteCapacityCacheRepository 按 length（字节）淘汰；_key 保持不变以兼容旧缓存元数据。
class AppImageCacheManager extends CacheManager {
  static const _key = 'tidyImageCache';
  static AppImageCacheManager? _instance;

  factory AppImageCacheManager() =>
      _instance ??= AppImageCacheManager._();

  static AppImageCacheManager get instance =>
      _instance ??= AppImageCacheManager._();

  AppImageCacheManager._()
      : super(
          Config(
            _key,
            stalePeriod: const Duration(days: 30),
            maxNrOfCacheObjects: 1 << 30,
            repo: ByteCapacityCacheRepository(
              databaseName: _key,
              maxBytes: 100 * 1024 * 1024,
            ),
          ),
        );
}
