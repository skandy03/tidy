/// 录入来源方式。
///
/// 决定「保存继续 / 保存返回」回到哪个入口；进入表单后**不再变化**。
/// 表单内临时切换数据来源（如手动录入页里点扫码按钮）只影响填充，不改变本枚举。
enum EntryMode { manual, barcode, vision, chat }

/// 录入表单统一的 pop 信号。
///
/// 四种入口共用同一类型，避免 `MaterialPageRoute<T>` 泛型与 pop 值不匹配。
enum ContinueSignal {
  /// 已保存，继续录入下一件（由入口决定如何重新开始）。
  next,

  /// 已保存，结束本批次（返回上一页）。
  done,
}
