import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// 按「字节容量」淘汰的缓存元数据仓库。
///
/// flutter_cache_manager 原生只按对象数（maxNrOfCacheObjects）淘汰，这里把
/// CacheObject.length（下载时写入的实际字节数）累加成总容量，超过 maxBytes
/// 时按 touched（最近访问时间）升序淘汰最久未用的对象，实现真正的 MB 上限 + LRU。
/// getOldObjects 保持父类默认实现，因此「30 天未访问」仍会独立触发淘汰（双触发）。
class ByteCapacityCacheRepository extends CacheObjectProvider {
  ByteCapacityCacheRepository({
    required String databaseName,
    required this.maxBytes,
  }) : super(databaseName: databaseName);

  /// 磁盘缓存字节上限，例如 100 * 1024 * 1024 = 100MB。
  final int maxBytes;

  @override
  Future<List<CacheObject>> getObjectsOverCapacity(int capacity) async {
    final objects = await getAllObjects();
    var total = objects.fold<int>(0, (sum, o) => sum + (o.length ?? 0));
    if (total <= maxBytes) return const <CacheObject>[];

    // LRU：touched 越早越先淘汰；touched 缺失（元数据不全）时视为最旧。
    objects.sort((a, b) => (a.touched?.millisecondsSinceEpoch ?? 0)
        .compareTo(b.touched?.millisecondsSinceEpoch ?? 0));

    final victims = <CacheObject>[];
    for (final object in objects) {
      if (total <= maxBytes || victims.length >= 100) break;
      victims.add(object);
      total -= object.length ?? 0;
    }
    return victims;
  }
}
