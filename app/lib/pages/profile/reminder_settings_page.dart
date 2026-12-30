import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../api/api_client.dart';
import '../../providers/settings_provider.dart';
import '../../services/notification_service.dart';
import '../../services/backup_reminder_service.dart';
import '../../utils/alarm_settings.dart';
import '../../theme/app_text.dart';
import '../../theme/app_spacing.dart';
import '../../theme/data_palette.dart';
import '../../theme/app_icon_size.dart';
import '../../utils/prefs_namespace.dart';
import '../../widgets/filter_chip.dart';

class ReminderSettingsPage extends StatefulWidget {
  const ReminderSettingsPage({super.key});

  @override
  State<ReminderSettingsPage> createState() => _ReminderSettingsPageState();
}

class _ReminderSettingsPageState extends State<ReminderSettingsPage>
    with WidgetsBindingObserver {
  static const List<int> _warningOffsetOptions = [1, 3, 7, 15, 30];
  static const String _exactAlarmPermissionKey = 'exact_alarm_permission_granted';
  
  bool _notificationPermissionGranted = false;
  bool _exactAlarmPermissionGranted = false;

  // 备份提醒（v1.7.20 P7f：自备份与恢复页迁入，提醒类设置集中一处）
  int _reminderDays = 30;
  DateTime? _lastBackupAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPermissions();
    _loadBackupInfo();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // v1.14.2 G16 前半：从系统设置返回时实查，避免开关与真实权限失同步
    if (state == AppLifecycleState.resumed) _checkPermissions();
  }

  Future<void> _loadBackupInfo() async {
    final service = BackupReminderService();
    final days = await service.getIntervalDays();
    final last = await service.lastBackupAt();
    if (!mounted) return;
    setState(() {
      _reminderDays = days;
      _lastBackupAt = last;
    });
  }

  Future<void> _checkPermissions() async {
    final notificationStatus = await Permission.notification.status;
    final exactAlarmStatus = await Permission.scheduleExactAlarm.status;
    if (!mounted) return;
    // v1.14.2 A3：不再依赖 `_exactAlarmPermissionKey` 缓存，实查系统权限
    setState(() {
      _notificationPermissionGranted = notificationStatus.isGranted;
      _exactAlarmPermissionGranted = exactAlarmStatus.isGranted;
    });
  }

  String _getOffsetLabel(int offset) {
    return '提前$offset天';
  }

  /// v1.9.3 G5：淡色圆底图标（F7/F8 `_tintedIcon` 同款规格）。
  Widget _tintedIcon(IconData icon, Color color) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: AppIconSize.md, color: color),
    );
  }

  Future<void> _handleExpireNotificationToggle(bool value, SettingsProvider settingsProvider) async {
    if (value) {
      await _ensurePermissions();
      settingsProvider.toggleExpireNotification(true);
      await _updateReminders();
    } else {
      settingsProvider.toggleExpireNotification(false);
      await _updateReminders();
    }
  }

  Future<void> _ensurePermissions() async {
    if (!_notificationPermissionGranted) {
      final result = await Permission.notification.request();
      if (result.isGranted) {
        setState(() => _notificationPermissionGranted = true);
      }
    }
  }

  Future<void> _requestNotificationPermission() async {
    final status = await Permission.notification.request();
    setState(() {
      _notificationPermissionGranted = status.isGranted;
    });
  }

  Future<void> _requestExactAlarmPermission(bool value) async {
    if (value) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('闹钟与提醒权限'),
          content: const Text(
            '此权限需要手动授权，请按以下步骤操作：\n\n'
            '1. 点击"前往设置"打开权限申请页面\n'
            '2. 将"闹钟与提醒"设置为"允许"\n'
            '3. 返回后点击"已授权"确认',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.pop(context);
                await AlarmSettingsHelper.openAlarmSettings();
              },
              child: const Text('前往设置'),
            ),
          ],
        ),
      );
      
      if (!mounted) return;
      if (confirmed == null) {
        final userConfirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('确认授权'),
            content: const Text('您是否已在系统设置中开启了"闹钟与提醒"权限？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('还没有'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('已授权'),
              ),
            ],
          ),
        );
        
        if (userConfirmed == true) {
          final prefs = await NamespacedPrefs.getInstance();
          await prefs.setBool(_exactAlarmPermissionKey, true);
          setState(() => _exactAlarmPermissionGranted = true);
        }
      }
    } else {
      final prefs = await NamespacedPrefs.getInstance();
      await prefs.setBool(_exactAlarmPermissionKey, false);
      setState(() => _exactAlarmPermissionGranted = false);
    }
  }

  Future<void> _updateReminders() async {
    final api = Provider.of<ApiClient>(context, listen: false);
    final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);
    await NotificationService().checkAndScheduleExpireReminders(api, settingsProvider);
  }

  /// C 项：开关每日汇总——开启时先确保通知权限。
  Future<void> _handleDailySummaryToggle(
      bool value, SettingsProvider settingsProvider) async {
    if (value) {
      await _ensurePermissions();
    }
    await settingsProvider.toggleDailySummary(value);
    _refreshDailySummary();
  }

  void _refreshDailySummary() {
    final api = Provider.of<ApiClient>(context, listen: false);
    final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);
    // 计数涉及逐物品属性请求：后台跑，页面不转圈。
    NotificationService()
        .refreshDailySummarySchedule(api, settingsProvider)
        .catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('提醒设置'),
      ),
      body: Consumer<SettingsProvider>(
        builder: (context, settingsProvider, _) {
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              // v1.9.3 G5：卡头圆底图标；chip 与步进器分两行，基线对齐不拥挤
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: _tintedIcon(Icons.timer_outlined, AppDataPalette.functionIcon['share']!),
                      title: const Text('即将过期阈值'),
                      subtitle: Text(
                        '${settingsProvider.expiringThresholdDays} 天内过期视为即将过期，'
                        '仅影响列表档位与文案，不改变提醒时间。',
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                      child: _buildChoiceChipsGrid([
                        for (final preset in const [7, 14, 30])
                          AppFilterChip(
                            label: '$preset 天',
                            selected:
                                settingsProvider.expiringThresholdDays == preset,
                            onTap: () => settingsProvider
                                .setExpiringThresholdDays(preset),
                          ),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          IconButton(
                            tooltip: '减少 1 天',
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: () {
                              if (settingsProvider.expiringThresholdDays > 1) {
                                settingsProvider.setExpiringThresholdDays(settingsProvider.expiringThresholdDays - 1);
                              }
                            },
                          ),
                          SizedBox(
                            width: 40,
                            child: Center(
                              child: Text(
                                '${settingsProvider.expiringThresholdDays} 天',
                                style: AppText.titleSmall(context),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '增加 1 天',
                            icon: const Icon(Icons.add_circle_outline),
                            onPressed: () {
                              settingsProvider.setExpiringThresholdDays(settingsProvider.expiringThresholdDays + 1);
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // v1.9.3 G5：卡头圆底图标 + 时间选择行统一 ListTile 节奏
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: _tintedIcon(
                          Icons.notifications_active_outlined, AppDataPalette.functionIcon['import']!),
                      title: const Text('过期提前提醒'),
                      subtitle: const Text('选择提醒时间点（可多选）'),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: _buildChoiceChipsGrid(
                        _warningOffsetOptions.map((offset) {
                          final isSelected = settingsProvider.expireWarningOffsets.contains(offset);
                          return AppFilterChip(
                            label: _getOffsetLabel(offset),
                            selected: isSelected,
                            onTap: () {
                              final currentOffsets = List<int>.from(settingsProvider.expireWarningOffsets);
                              if (!isSelected) {
                                if (!currentOffsets.contains(offset)) {
                                  currentOffsets.add(offset);
                                  currentOffsets.sort();
                                }
                              } else {
                                currentOffsets.remove(offset);
                              }
                              settingsProvider.setExpireWarningOffsets(currentOffsets);
                              _updateReminders();
                            },
                          );
                        }).toList(),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      title: const Text('过期提醒时间'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${settingsProvider.expireNotificationTime.hour.toString().padLeft(2, '0')}:${settingsProvider.expireNotificationTime.minute.toString().padLeft(2, '0')}',
                            style: AppText.titleMedium(context),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Icon(Icons.access_time_outlined,
                              color: Theme.of(context).colorScheme.primary),
                        ],
                      ),
                      onTap: () async {
                        final selectedTime = await showTimePicker(
                          context: context,
                          initialTime: settingsProvider.expireNotificationTime,
                        );
                        if (selectedTime != null) {
                          settingsProvider.setExpireNotificationTime(selectedTime);
                          _updateReminders();
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // v1.9.3 G5：开关项统一圆底图标，与系统设置页开关组同族
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    SwitchListTile(
                      secondary: _tintedIcon(Icons.schedule_send_outlined, AppDataPalette.functionIcon['share']!),
                      title: const Text('启用过期提醒'),
                      subtitle: const Text('在设置的提醒时间点通知'),
                      value: settingsProvider.enableExpireNotification,
                      onChanged: (value) {
                        _handleExpireNotificationToggle(value, settingsProvider);
                      },
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: _tintedIcon(Icons.notifications_outlined,
                          Theme.of(context).colorScheme.primary),
                      title: const Text('通知权限'),
                      subtitle: const Text('允许APP发送通知'),
                      value: _notificationPermissionGranted,
                      onChanged: (value) {
                        if (value) {
                          _requestNotificationPermission();
                        } else {
                          openAppSettings();
                        }
                      },
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: _tintedIcon(Icons.alarm_on_outlined, AppDataPalette.functionIcon['import']!),
                      title: const Text('闹钟与提醒权限'),
                      subtitle: const Text('需要手动授权，允许APP在指定时间发送提醒'),
                      value: _exactAlarmPermissionGranted,
                      onChanged: _requestExactAlarmPermission,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // C 项（v1.7.14）：每日巡检汇总——一天一条概括通知，
              // 替代逐物品通知的碎片化；与逐物品过期提醒相互独立。
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                        secondary: _tintedIcon(Icons.fact_check_outlined,
                            Theme.of(context).colorScheme.primary),
                        title: const Text('每日巡检汇总'),
                        subtitle: const Text(
                          '每天一条概括通知（内容可在下方挑选），'
                          '保修按购买日期+保修月数计算，与逐物品过期提醒相互独立',
                        ),
                        value: settingsProvider.enableDailySummary,
                        onChanged: (value) =>
                            _handleDailySummaryToggle(value, settingsProvider),
                      ),
                      if (settingsProvider.enableDailySummary) ...[
                        const Divider(),
                        const SizedBox(height: AppSpacing.xs),
                        // v1.8.1 F4：提醒内容三开关——只把勾选的维度进汇总文案，
                        // 推送时间点仍共用一个。
                        SwitchListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          dense: true,
                          title: const Text('过期到期'),
                          value: settingsProvider.summaryIncludeExpiry,
                          onChanged: (value) {
                            settingsProvider.setSummaryIncludeExpiry(value);
                            _refreshDailySummary();
                          },
                        ),
                        SwitchListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          dense: true,
                          title: const Text('保修将至'),
                          // v1.13.15 M15：开关同时门控逐件提醒与每日汇总，副标题写明
                          subtitle: const Text('逐件提醒与每日巡检汇总'),
                          value: settingsProvider.summaryIncludeWarranty,
                          onChanged: (value) {
                            settingsProvider.setSummaryIncludeWarranty(value);
                            _refreshDailySummary();
                          },
                        ),
                        SwitchListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          dense: true,
                          title: const Text('周期维护 / 换电池'),
                          subtitle: const Text('按物品维护周期（逐件提醒与每日巡检汇总）'),
                          value: settingsProvider.summaryIncludeMaintenance,
                          onChanged: (value) {
                            settingsProvider.setSummaryIncludeMaintenance(value);
                            _refreshDailySummary();
                          },
                        ),
                        SwitchListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          dense: true,
                          title: const Text('库存待购（低库存/待耗尽）'),
                          value: settingsProvider.summaryIncludeStock,
                          onChanged: (value) {
                            settingsProvider.setSummaryIncludeStock(value);
                            _refreshDailySummary();
                          },
                        ),
                        // A 组：家庭动态段（默认关）——24h 内家人动态条数进汇总
                        SwitchListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          dense: true,
                          title: const Text('家庭动态'),
                          subtitle: const Text('汇总近 24 小时家人动态条数'),
                          value: settingsProvider.summaryIncludeActivity,
                          onChanged: (value) {
                            settingsProvider.setSummaryIncludeActivity(value);
                            _refreshDailySummary();
                          },
                        ),
                        // v1.11.0 §3.5：借出待还段（默认关）——逾期未还笔数进汇总；
                        // 双重门控：另受模块总开关 enable_loans 制约（任一关都不拉请求）。
                        SwitchListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          dense: true,
                          title: const Text('借出待还'),
                          subtitle: const Text('汇总逾期未归还的借出笔数'),
                          value: settingsProvider.summaryIncludeLoans,
                          onChanged: (value) {
                            settingsProvider.setSummaryIncludeLoans(value);
                            _refreshDailySummary();
                          },
                        ),
                        const Divider(),
                        const SizedBox(height: AppSpacing.xs),
                        // v1.9.3 G5：汇总时间行统一 ListTile 节奏（时间右置 + 时钟图标）
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          title: Text(
                            '汇总时间',
                            style: AppText.bodyLarge(context).copyWith(fontWeight: FontWeight.w600),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${settingsProvider.dailySummaryTime.hour.toString().padLeft(2, '0')}:${settingsProvider.dailySummaryTime.minute.toString().padLeft(2, '0')}',
                                style: AppText.titleMedium(context),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Icon(Icons.access_time_outlined,
                                  color: Theme.of(context).colorScheme.primary),
                            ],
                          ),
                          onTap: () async {
                            final selectedTime = await showTimePicker(
                              context: context,
                              initialTime: settingsProvider.dailySummaryTime,
                            );
                            if (selectedTime != null) {
                              await settingsProvider
                                  .setDailySummaryTime(selectedTime);
                              _refreshDailySummary();
                            }
                          },
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                          child: Text(
                            '通知计数为上次打开 App 时的快照，以 App 内为准。',
                            style: AppText.bodySmall(context).copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // v1.7.20 P7f：备份提醒卡自「备份与恢复」页迁入——
              // 提醒类设置集中一处，备份页分块后三块均为纯数据。
              _buildBackupReminderSection(context),
            ],
          );
        },
      ),
    );
  }

  // v1.13.3：两组 ChoiceChip 统一三列等宽网格（首块左边缘 + 列边界同时对齐）。
  // 可用宽直接取 LayoutBuilder 约束（已扣除卡片外边距与本行 16dp 内边距）。
  Widget _buildChoiceChipsGrid(List<Widget> chips) {
    const gap = AppSpacing.sm; // 8
    return LayoutBuilder(builder: (context, constraints) {
      final cell = (constraints.maxWidth - 2 * gap) / 3;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: chips.map((c) => SizedBox(width: cell, child: c)).toList(),
      );
    });
  }

  /// 备份提醒：上次完整备份时间 + 间隔设置（迁自备份与恢复页，文案去 ZIP）。
  /// v1.9.3 G5：卡头圆底图标、上次备份单行化、说明精简、下拉 outlined 风。
  Widget _buildBackupReminderSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          // v1.13.3：说明并入卡头 subtitle（与标题/上次备份同列），删除独立 Padding。
          ListTile(
            titleAlignment: ListTileTitleAlignment.top,
            leading: _tintedIcon(Icons.backup_outlined, AppDataPalette.functionIcon['share']!),
            title: Text('备份提醒', style: AppText.titleMedium(context)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '上次完整备份：${_lastBackupAt == null ? '从未' : DateFormat('yyyy-MM-dd HH:mm').format(_lastBackupAt!)}',
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '提醒针对全量数据：JSON 导出计入，CSV 不算；本机设置体量小、可随时重配，不纳入此提醒。',
                  style: AppText.bodySmall(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          ListTile(
            title: const Text('提醒间隔'),
            trailing: DropdownButton<int>(
              value: _reminderDays,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 0, child: Text('关闭')),
                DropdownMenuItem(value: 7, child: Text('7 天')),
                DropdownMenuItem(value: 30, child: Text('30 天')),
                DropdownMenuItem(value: 90, child: Text('90 天')),
              ],
              onChanged: (value) async {
                if (value == null) return;
                await BackupReminderService().setIntervalDays(value);
                await _loadBackupInfo();
              },
            ),
          ),
        ],
      ),
    );
  }
}
