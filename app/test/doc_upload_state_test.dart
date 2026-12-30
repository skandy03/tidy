import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('v1.15.0 V5 源码守卫：附件上传状态机五态 + 失败可重试 + 替换确认', () {
    final docs =
        File('lib/widgets/item_documents_section.dart').readAsStringSync();
    expect(docs.contains('enum DocUploadPhase'), isTrue);
    expect(docs.contains('class _PendingDocUpload'), isTrue);
    expect(docs.contains("'处理中…'"), isTrue);
    expect(docs.contains("'上传中…'"), isTrue);
    expect(docs.contains("child: const Text('重试')"), isTrue);
    expect(docs.contains('不影响其他字段保存'), isTrue);
    expect(docs.contains("Text('替换文件')"), isTrue);
    expect(docs.contains("title: '替换附件'"), isTrue);
    expect(docs.contains('_docIcon(doc.mime)'), isTrue);
    expect(docs.contains('Icons.insert_drive_file_outlined'), isTrue);
    expect(docs.contains('_removePending'), isTrue);
  });

  test('v1.15.0 V5 源码守卫：封面分态文案（处理中 / 上传中 / 失败保存时重试）', () {
    final cover =
        File('lib/pages/add/form_sections/cover_book.dart').readAsStringSync();
    expect(cover.contains("'processing'"), isTrue);
    expect(cover.contains("'uploading'"), isTrue);
    expect(cover.contains('上传失败，保存时将自动重试'), isTrue);
    final submit =
        File('lib/pages/add/form_sections/submit_flow.dart').readAsStringSync();
    expect(submit.contains("_coverUploadState = 'uploading'"), isTrue);
    expect(submit.contains("_coverUploadState = 'failed'"), isTrue);
  });
}
