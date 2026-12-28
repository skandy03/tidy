// v1.13.14 第 10 项（P2，§3-F F6）：回收站与图片管线残留。
//
// 客户端侧契约：EXIF 开关如实写明 WebP / 动图不支持、GC 页能正确标注并屏蔽
// 临时目录 / .tmp 残留的图片预览；服务端侧的白底合成 / 头像归属 / tidy-img-*
// 清理由 test_z84_image_pipeline_residual.py 端到端覆盖，这里做跨仓静态护栏。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EXIF / 降级如实告知', () {
    test('设置页与确认弹窗明确 WebP 与动图不支持', () {
      final src = File('lib/pages/profile/server_connection_page.dart').readAsStringSync();
      expect(src, contains('WebP / 动图不支持'));
      expect(src, contains('WebP 与动图不支持保留 EXIF 或动画'));
      expect(src, contains('会降级为静态 WebP'));
    });

    test('上传仍按开关附带 preserve_exif 表单字段', () {
      final src = File('lib/api/images_api.dart').readAsStringSync();
      expect(src, contains("'preserve_exif': 'true'"));
      expect(src, contains("prefs.getBool('preserve_exif')"));
    });
  });

  group('GC 临时目录与 .tmp 残留', () {
    test('GC 页有中文类型标注且不把临时残留当可预览图片', () {
      final src = File('lib/pages/profile/image_gc_page.dart').readAsStringSync();
      expect(src, contains("'images_tmpdir': '临时目录'"));
      expect(src, contains("'images_tmp': '原图临时文件'"));
      expect(src, contains("kind.endsWith('_tmp')"));
      expect(src, contains('final noPreview = isDocument || isTmp;'));
      expect(src, contains('leading: noPreview'));
      expect(src, contains('onTap: noPreview'));
    });

    test('服务端 tidy-img-* 过期目录清理 + 绑定窗口避让', () {
      final gc = File('../server/app/image_gc.py').readAsStringSync();
      expect(gc, contains('tidy-img-'));
      expect(gc, contains('"images_tmpdir"'));
      expect(gc, contains('shutil.rmtree('));
      expect(gc, contains('in_upload_window('));
      expect(gc, contains('GC_LOCK'));
    });
  });

  group('头像归属与透明通道', () {
    test('服务端校验头像上传者 / 同家庭归属并统一白底合成', () {
      final auth = File('../server/app/routers/auth.py').readAsStringSync();
      expect(auth, contains('avatar_stem_claimable(db, user, stem)'));
      final img = File('../server/app/routers/images.py').readAsStringSync();
      expect(img, contains('def avatar_stem_claimable('));
      expect(img, contains('Image.new("RGB", rgba.size, (255, 255, 255))'));
      expect(img, contains('"exif_preserved": exif_actually_preserved'));
      expect(img, contains('"alpha_flattened"'));
      expect(img, contains('"animated_dropped"'));
    });

    test('文档写明透明白底与 WebP / 动图降级', () {
      final api = File('../docs/API.md').readAsStringSync();
      expect(api, contains('白色背景合成'));
      expect(api, contains('exif_preserved=false'));
      expect(api, contains('tidy-img-'));
    });
  });
}
