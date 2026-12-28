import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:tidy/providers/settings_provider.dart';
import 'package:tidy/utils/image_decode_budget.dart';
import 'package:tidy/widgets/budgeted_file_image.dart';
import 'package:tidy/widgets/remote_image.dart';

/// 1×1 透明 PNG（解码探针用，避免测试里引真实相册图）。
const String _kTinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

/// v1.13.12 第 10 项（M-18）：图片解码内存约束。
void main() {
  late File probe;

  setUpAll(() async {
    probe = File('${Directory.systemTemp.path}/tidy_decode_budget_probe.png');
    await probe.writeAsBytes(base64Decode(_kTinyPngBase64));
  });

  tearDownAll(() async {
    if (await probe.exists()) await probe.delete();
  });

  Future<Image> pumpBudgeted(
    WidgetTester tester, {
    double? width,
    double? height,
    double dpr = 2.75,
  }) async {
    await tester.pumpWidget(MediaQuery(
      data: MediaQueryData(devicePixelRatio: dpr),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 400,
            height: 400,
            child: BudgetedFileImage(probe, width: width, height: height),
          ),
        ),
      ),
    ));
    await tester.pump();
    return tester.widget<Image>(find.byType(Image));
  }

  group('ImageDecodeBudget', () {
    test('按展示尺寸 × DPR 换算，并钳到 1600 上限', () {
      expect(ImageDecodeBudget.decodePx(80, 2.0), 160);
      expect(ImageDecodeBudget.decodePx(1000, 2.0), 1600, reason: '2000 必须钳到上限');
      expect(ImageDecodeBudget.decodePx(null, 2.0), isNull);
      expect(ImageDecodeBudget.decodePx(double.infinity, 2.0), isNull);
      expect(ImageDecodeBudget.decodePx(0, 2.0), isNull);
      expect(ImageDecodeBudget.decodePx(80, 0), isNull);
    });

    test('宽度未知（占满行宽）时退回高度，两者都未知时用上限', () {
      expect(
        ImageDecodeBudget.cacheWidth(width: null, height: 300, devicePixelRatio: 2.0),
        600,
      );
      expect(
        ImageDecodeBudget.cacheWidth(
            width: double.infinity, height: 300, devicePixelRatio: 2.0),
        600,
      );
      expect(
        ImageDecodeBudget.cacheWidth(width: null, height: null, devicePixelRatio: 2.0),
        ImageDecodeBudget.maxDecodePx,
      );
    });
  });

  group('5 处本地图片位都带解码预算（解码宽度非空且 <= 1600）', () {
    // 展示尺寸取自 5 个调用点的实际盒子
    final cases = <String, ({double? w, double? h})>{
      'AI 对话待识别图 80×80': (w: 80, h: 80),
      'AI 识图待识别图 占满行宽×300': (w: double.infinity, h: 300),
      '表单封面 100×100': (w: 100, h: 100),
      '详情封面 128×192': (w: 128, h: 192),
      '空间头像 60×60': (w: 60, h: 60),
    };

    cases.forEach((name, size) {
      testWidgets(name, (tester) async {
        final img = await pumpBudgeted(tester, width: size.w, height: size.h);
        // Image 把 cacheWidth/cacheHeight 收进 ResizeImage：宽即解码宽度上限
        expect(img.image, isA<ResizeImage>(), reason: '必须走解码预算（ResizeImage）');
        final resize = img.image as ResizeImage;
        expect(resize.width, isNotNull);
        expect(resize.width!, lessThanOrEqualTo(ImageDecodeBudget.maxDecodePx));
        expect(resize.width!, greaterThan(0));
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('上限生效：超大展示尺寸也只解到 1600', (tester) async {
      final img = await pumpBudgeted(tester, width: 4000, height: 4000, dpr: 3.0);
      final resize = img.image as ResizeImage;
      expect(resize.width, ImageDecodeBudget.maxDecodePx);
    });
  });

  group('RemoteImage 透传解码预算', () {
    testWidgets('memCacheWidth / memCacheHeight 原样传给 CachedNetworkImage', (tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: SettingsProvider(),
          child: const MaterialApp(
            home: Scaffold(
              body: RemoteImage(
                imageFile: 'probe.jpg',
                memCacheWidth: 480,
                memCacheHeight: 320,
              ),
            ),
          ),
        ),
      );
      final cached = tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));
      expect(cached.memCacheWidth, 480);
      expect(cached.memCacheHeight, 320);
      expect(tester.takeException(), isNull);
    });
  });

  group('裸 Image.file 守卫', () {
    test('全库只有 budgeted_file_image.dart 允许出现 Image.file', () {
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final src = entity.readAsStringSync();
        if (src.contains('Image.file(') &&
            !entity.path.replaceAll('\\', '/').endsWith('widgets/budgeted_file_image.dart')) {
          offenders.add(entity.path);
        }
      }
      expect(offenders, isEmpty,
          reason: '本地图片必须走 BudgetedFileImage（解码预算），禁止新增裸 Image.file');
    });

    test('5 处本地图片位已改用 BudgetedFileImage', () {
      const files = [
        'lib/pages/add/ai_chat_page.dart',
        'lib/pages/add/ai_vision_scan_page.dart',
        'lib/pages/add/form_sections/cover_book.dart',
        'lib/pages/item/detail_sections/cover.dart',
        'lib/pages/space/space_edit_page.dart',
      ];
      for (final f in files) {
        expect(File(f).readAsStringSync(), contains('BudgetedFileImage('), reason: f);
      }
    });
  });
}
