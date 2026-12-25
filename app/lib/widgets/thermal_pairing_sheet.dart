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

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _message = null;
      _devices = [];
    });
    try {
      final found = await widget.service.scanDevices();
      if (!mounted) return;
      setState(() {
        _devices = found;
        _message = found.isEmpty ? '没有搜到设备，请确认打印机已开机并处于配对模式' : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = friendlyActionDetail(e.toString().replaceFirst('Bad state: ', '')));
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _pair(ThermalDevice device) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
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
      setState(() => _message = '配对失败：${friendlyActionDetail(e.toString().replaceFirst('Bad state: ', ''))}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    await widget.service.clearPairing();
    if (!mounted) return;
    setState(() => _message = '已清除本机打印机配对');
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
            if (_message!.contains('权限')) ...[
              const SizedBox(height: AppSpacing.xs),
              TextButton(
                onPressed: () => openAppSettings(),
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
                separatorBuilder: (_, __) => const Divider(height: 1),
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
