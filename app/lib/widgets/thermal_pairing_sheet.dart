import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/thermal_printer_service.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import '../theme/app_colors.dart';
import '../theme/app_icon_size.dart';
import 'error_state_view.dart';

/// 58mm 热敏打印机配对面板：扫描（含运行时权限）、配对、自检打印、清除记忆。
/// 配对 MAC 只存本机 PrefsStore，不进服务端。
Future<void> showThermalPairingSheet(BuildContext context) async {
  final service = ThermalPrinterService.instance;
  await service.init();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ThermalPairingSheet(service: service),
  );
}

class _ThermalPairingSheet extends StatefulWidget {
  final ThermalPrinterService service;

  const _ThermalPairingSheet({required this.service});

  @override
  State<_ThermalPairingSheet> createState() => _ThermalPairingSheetState();
}

class _ThermalPairingSheetState extends State<_ThermalPairingSheet> {
  List<ThermalDevice> _devices = [];
  bool _scanning = false;
  bool _busy = false;
  String? _message;
  // v1.15.0 R18：独立错误态（结构化权限原因 + 重试动作），不再靠中文 contains('权限')
  String? _error;
  bool _errorNeedsPermission = false;
  void Function()? _retry;

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _message = null;
      _error = null;
      _errorNeedsPermission = false;
      _retry = _scan;
      _devices = [];
    });
    try {
      final found = await widget.service.scanDevices();
      if (!mounted) return;
      setState(() {
        _devices = found;
        // v1.15.0 R18：Android 11 及以下蓝牙扫描依赖系统定位服务——空结果给中文引导
        _message = found.isEmpty
            ? '没有搜到设备，请确认打印机已开机并处于配对模式'
                '${Platform.isAndroid ? '；若系统定位服务未开启，请先开启（Android 11 及以下蓝牙扫描需要）' : ''}'
            : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyActionDetail(e.toString().replaceFirst('Bad state: ', ''));
        _errorNeedsPermission = e is ThermalPermissionDenied;
      });
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _pair(ThermalDevice device) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = null;
      _errorNeedsPermission = false;
      _retry = () => _pair(device);
    });
    try {
      // v1.13.0 F：pair() 内部先自检、成功才写记忆；失败已回滚，此处只收尾提示。
      await widget.service.pair(device);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(content: Text('已配对 ${device.name}，并打印自检标签')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '配对失败：${friendlyActionDetail(e.toString().replaceFirst('Bad state: ', ''))}';
        _errorNeedsPermission = e is ThermalPermissionDenied;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    await widget.service.clearPairing();
    if (!mounted) return;
    setState(() {
      _message = '已清除本机打印机配对';
      _error = null;
      _errorNeedsPermission = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final paired = widget.service.pairedMac;
    return Padding(
      padding: EdgeInsets.only(
        left: AppSpacing.lg,
        right: AppSpacing.lg,
        top: AppSpacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + AppSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('58mm 热敏打印机', style: AppText.titleMedium(context)),
          const SizedBox(height: AppSpacing.xs),
          Row(
            spacing: AppSpacing.xs,
            children: [
              const Icon(Icons.warning_amber_outlined, size: AppIconSize.xs),
              Text('尚未完成真机验证',
                  style: AppText.bodySmall(context).copyWith(
                    color: AppColors.of(context).warning,
                  )),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            paired != null && paired.isNotEmpty
                ? '已配对：${paired.length >= 4 ? paired.substring(paired.length - 4) : paired}'
                : '未配对打印机；配对信息只保存在本机，失败时请改用系统打印',
            style: AppText.bodySmall(context),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            // v1.15.0 R18：主按钮补 48dp 命中档
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _scanning || _busy ? null : _scan,
            icon: _scanning
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.bluetooth_searching_outlined),
            label: const Text('搜索蓝牙打印机'),
          ),
          if (_message != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(_message!, style: AppText.bodySmall(context)),
          ],
          // v1.15.0 R18：独立错误态——24dp error 图标 + 文案 + 重试 Action
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline,
                    size: AppIconSize.lg,
                    color: Theme.of(context).colorScheme.error),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(_error!,
                      style: AppText.bodySmall(context).copyWith(
                          color: Theme.of(context).colorScheme.error)),
                ),
                if (_retry != null)
                  TextButton(
                    onPressed: _busy || _scanning ? null : _retry,
                    style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48)),
                    child: const Text('重试'),
                  ),
              ],
            ),
            if (_errorNeedsPermission) ...[
              TextButton(
                onPressed: () => openAppSettings(),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: const Text('前往系统设置开启蓝牙权限'),
              ),
            ],
          ],
          if (_devices.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _devices.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final d = _devices[i];
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.print_outlined),
                    title: Text(d.name),
                    subtitle: Text(d.mac),
                    trailing: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: _busy ? null : () => _pair(d),
                  );
                },
              ),
            ),
          ],
          if (paired != null && paired.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            TextButton(
              onPressed: _busy ? null : _clear,
              child: const Text('清除配对记忆'),
            ),
          ],
        ],
      ),
    );
  }
}
