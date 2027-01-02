import 'package:flutter/material.dart';
import 'dart:async';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../models/models.dart';
import '../../providers/server_settings_provider.dart';
import '../../theme/app_text.dart';
import '../../theme/app_colors.dart';
import '../../utils/server_url_guard.dart';
import '../../utils/tap_throttle.dart';
import 'invite_scanner_page.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_icon_size.dart';
import '../../widgets/error_state_view.dart';
import '../../services/prefs_store.dart';
import '../../widgets/upgrade_guide_card.dart';

/// 服务器配置页：首次启动引导 + 401 跳转。
///
/// v6 三入口布局（计划 5.1）：
/// - 登录（默认）：屋主与成员日常登录共用，零差异；
/// - 扫邀请码加入：家人拿码注册即登录（POST /api/auth/join），也支持手输；
/// - 首用户初始化：仅当 /api/auth/status 报告未初始化时放行（服务端裁决）。
enum _EntryMode { login, join, register }

class ServerSettingsPage extends StatefulWidget {
  final VoidCallback? onConfigured;

  /// 外部带邀请码进入（扫码 deep link 场景）：直接落到加入表单并预填码。
  final String? initialInviteCode;

  const ServerSettingsPage({super.key, this.onConfigured, this.initialInviteCode});

  @override
  State<ServerSettingsPage> createState() => _ServerSettingsPageState();
}

class _ServerSettingsPageState extends State<ServerSettingsPage> {
  final _formKey = GlobalKey<FormState>();
  final _serverUrlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _inviteCodeController = TextEditingController();
  final _nicknameController = TextEditingController();
  _EntryMode _mode = _EntryMode.login;
  bool _isLoading = false;
  bool _isProbingInit = false;
  bool? _initialized; // /api/auth/status 探测结果
  // v1.13.14 第 2 项：探测防抖 400ms + 代次守卫——每敲一个字不再立刻打请求，
  // 旧响应也不会覆盖新输入；探测失败明确提示「无法连接服务器」，不再误报「已初始化」
  Timer? _probeDebounce;
  int _probeGen = 0;
  String? _probeError;
  String? _error;
  // v1.15.0 G17：换签升级引导（新装/未配置态首启显示，看过即不再提示）
  bool _showUpgradeGuide = false;

  /// v1.13.12 第 9 项：邀请码/加入入口 500ms 防连点（连点不重复提交、不重复压栈）。
  final TapThrottle _submitThrottle = TapThrottle();
  final TapThrottle _scanThrottle = TapThrottle();

  /// 手动「测试连接」的独立状态：与登录互不影响（不锁登录按钮）。
  bool _isTesting = false;
  HealthCheckResult? _testResult;

  @override
  void initState() {
    super.initState();
    final server = context.read<ServerSettingsProvider>();
    _serverUrlController.text = server.serverUrl;
    _usernameController.text = server.username;
    if (widget.initialInviteCode != null) {
      _mode = _EntryMode.join;
      _inviteCodeController.text = widget.initialInviteCode!;
    }
    _probeInitialized();
    _maybeShowUpgradeGuide();
  }

  /// v1.15.0 G17：没看过换签引导就显示（只读 prefs，不改任何状态）。
  void _maybeShowUpgradeGuide() {
    PrefsStore().getUpgradeGuideSeen().then((seen) {
      if (!seen && mounted) setState(() => _showUpgradeGuide = true);
    });
  }

  /// v1.15.0 G17：关闭引导并落盘，之后不再提示。
  void _dismissUpgradeGuide() {
    setState(() => _showUpgradeGuide = false);
    PrefsStore().setUpgradeGuideSeen(true);
  }

  @override
  void dispose() {
    _probeDebounce?.cancel();
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _inviteCodeController.dispose();
    _nicknameController.dispose();
    super.dispose();
  }

  /// v1.13.14 第 2 项：地址输入防抖 400ms，避免每敲一个字就探测一次。
  void _scheduleProbe() {
    _probeDebounce?.cancel();
    _probeDebounce = Timer(const Duration(milliseconds: 400), _probeInitialized);
  }

  Future<void> _probeInitialized() async {
    final gen = ++_probeGen;
    final url = _serverUrlController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _initialized = null;
        _probeError = null;
      });
      return;
    }
    setState(() {
      _isProbingInit = true;
      _probeError = null;
    });
    final server = context.read<ServerSettingsProvider>();
    bool? result;
    try {
      result = await server.fetchInitializedAt(url);
    } catch (_) {
      // 探测失败：不再当作「已初始化」（那会误导首用户以为注册被关）
      result = null;
    }
    // 代次守卫：输入已变则丢弃本次结果，避免旧响应覆盖新输入
    if (!mounted || gen != _probeGen) return;
    setState(() {
      _initialized = result;
      _probeError = result == null ? '无法连接服务器，请检查地址' : null;
      _isProbingInit = false;
    });
  }

  Future<void> _scanInviteCode() async {
    if (!_scanThrottle.allow()) return;
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const InviteScannerPage()),
    );
    if (code != null && code.isNotEmpty && mounted) {
      setState(() {
        _mode = _EntryMode.join;
        _inviteCodeController.text = code;
        _error = null;
      });
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (!_submitThrottle.allow()) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final server = context.read<ServerSettingsProvider>();
      switch (_mode) {
        case _EntryMode.register:
          await server.register(
            _serverUrlController.text.trim(),
            _usernameController.text.trim(),
            _passwordController.text,
          );
          break;
        case _EntryMode.join:
          await server.joinByInvite(
            _serverUrlController.text.trim(),
            _inviteCodeController.text,
            _usernameController.text.trim(),
            _passwordController.text,
            _nicknameController.text.trim().isNotEmpty
                ? _nicknameController.text.trim()
                : _usernameController.text.trim(),
          );
          break;
        case _EntryMode.login:
          await server.login(
            _serverUrlController.text.trim(),
            _usernameController.text.trim(),
            _passwordController.text,
          );
          break;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${_submitLabel(_mode)}成功')),
      );
      widget.onConfigured?.call();
    } catch (e) {
      setState(() {
        _error = friendlyErrorDetail(e.toString());
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  String _submitLabel(_EntryMode mode) {
    switch (mode) {
      case _EntryMode.register:
        return '注册并登录';
      case _EntryMode.join:
        return '加入家庭';
      case _EntryMode.login:
        return '登录';
    }
  }

  /// 只测连通性：走免鉴权 `/api/health`，**不需要用户名密码、不需要登录**。
  /// 纯只读——不保存地址、不改 ApiClient 实例地址、不动 token。
  Future<void> _testConnection() async {
    final urlError = _validateServerUrl(_serverUrlController.text);
    if (urlError != null) {
      setState(() {
        _testResult = HealthCheckResult(ok: false, elapsedMs: 0, message: urlError);
      });
      return;
    }
    setState(() {
      _isTesting = true;
      _testResult = null;
    });
    HealthCheckResult result;
    try {
      result = await ApiClient.instance
          .checkHealthAt(_serverUrlController.text.trim());
    } catch (e) {
      debugPrint('服务端健康检查异常: $e');
      result = HealthCheckResult(
          ok: false, elapsedMs: 0, message: '连接失败，请检查地址与网络');
    }
    if (!mounted) return;
    setState(() {
      _isTesting = false;
      _testResult = result;
    });
  }

  /// v1.9.4 I10：已保存服务器档案下拉——选中即填入地址 + 切换该地址的凭证。
  /// 若目标档案已有 token（曾登录过），直接 switchTo 免重输；否则只填地址待登录。
  Future<void> _showServerProfilesMenu(ServerSettingsProvider provider) async {
    final selected = await showMenu<ServerProfile>(
      context: context,
      position: RelativeRect.fromLTRB(
        24, kToolbarHeight + 180, 24, MediaQuery.of(context).size.height - 180),
      items: [
        for (final p in provider.profiles)
          PopupMenuItem<ServerProfile>(
            value: p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(Icons.dns_outlined, size: AppIconSize.xs,
                        color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text(p.label, overflow: TextOverflow.ellipsis)),
                    if (provider.currentProfile?.key == p.key)
                      const Icon(Icons.check, size: AppIconSize.xs),
                  ],
                ),
                Text(
                  p.url.replaceFirst(RegExp(r'^https?://'), ''),
                  style: AppText.bodySmall(context),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
      ],
    );
    if (selected == null || !mounted) return;
    if (selected.token.isNotEmpty) {
      // 已登录过的档案：整套切换地址+凭证，无串号/401
      await provider.switchTo(selected);
      if (!mounted) return;
      setState(() {
        _serverUrlController.text = provider.serverUrl;
        _usernameController.text = provider.username;
        _testResult = null;
      });
      _probeInitialized();
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已切换到「${selected.label}」')));
    } else {
      // 未登录过的档案：只填地址，等用户输账号密码登录
      setState(() {
        _serverUrlController.text = selected.url;
        _testResult = null;
      });
      _probeInitialized();
    }
  }

  /// v1.9.4 I10：保存当前输入框地址为一个档案（弹窗填别名）
  Future<void> _saveCurrentServer() async {
    final url = _serverUrlController.text.trim();
    final error = _validateServerUrl(url);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    final labelCtrl = TextEditingController(text: '');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保存服务器地址'),
        content: TextField(
          controller: labelCtrl,
          decoration: const InputDecoration(
            labelText: '别名（如：家里 WiFi / 外网）',
            hintText: '留空则使用地址',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final provider = context.read<ServerSettingsProvider>();
    await provider.addProfile(labelCtrl.text, url);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('地址已保存')));
  }

  String? _validateServerUrl(String? v) {
    if (v == null || v.trim().isEmpty) return '请输入服务器地址';
    final url = v.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return '地址需以 http:// 或 https:// 开头';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final isJoin = _mode == _EntryMode.join;
    final isRegister = _mode == _EntryMode.register;
    // v1.9.4 I10：已保存的服务器档案（inner Content 下拉用）
    final serverProvider = context.watch<ServerSettingsProvider>();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isJoin ? '扫码加入家庭' : (isRegister ? '初始化服务器' : '连接服务器'),
        ),
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // v1.15.0 G17：换签升级引导（一次性，点「知道了」后不再出现）
                  if (_showUpgradeGuide) ...<Widget>[
                    UpgradeGuideCard(onDismiss: _dismissUpgradeGuide),
                    const SizedBox(height: AppSpacing.lg),
                  ],
                  // v1.15.3 F1：登录页品牌回位（罐体图 108dp 深浅双版 + 简物 Tidy）
                  Image.asset(
                    Theme.of(context).brightness == Brightness.dark
                        ? 'assets/splash_welcome_dark.png'
                        : 'assets/splash_welcome.png',
                    width: 108,
                    height: 108,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text('简物 Tidy',
                      textAlign: TextAlign.center,
                      style: AppText.titleLarge(context)),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    isJoin
                        ? '用屋主的邀请码加入家庭'
                        : (isRegister ? '初始化你的简物服务器' : '登录到自托管服务器'),
                    textAlign: TextAlign.center,
                    style: AppText.bodySmall(context),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  TextFormField(
                    controller: _serverUrlController,
                    decoration: InputDecoration(
                      labelText: '服务器地址',
                      hintText: 'http://192.168.1.10:8630',
                      helperText: 'IPv4 例如 http://192.168.1.10:8630；'
                          'IPv6 需用方括号包裹，例如 http://[fd00::1]:8630',
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.link_outlined),
                      // v1.9.4 I10：已保存地址下拉（内网/公网快速切换）
                      suffixIcon: serverProvider.profiles.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '选择已保存的服务器',
                              icon: const Icon(Icons.arrow_drop_down_circle_outlined),
                              onPressed: () => _showServerProfilesMenu(serverProvider),
                            ),
                    ),
                    validator: _validateServerUrl,
                    keyboardType: TextInputType.url,
                    onChanged: (_) {
                      // v1.14.3 第 8 组：地址改了，旧探测结论与旧登录红字一并清掉
                      setState(() {
                        _testResult = null;
                        _error = null;
                      });
                      // v1.13.14 第 2 项：防抖探测（此前每个字符都打一次请求）
                      _scheduleProbe();
                    },
                  ),
                  // v1.13.6 第 1 项：仅提示，不阻断保存（局域网/Tailscale 明文是产品前提）
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _serverUrlController,
                    builder: (ctx, value, _) {
                      final warning = publicHttpWarning(value.text);
                      if (warning == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.warning_amber_outlined,
                                size: AppIconSize.xs,
                                color: AppColors.of(ctx).warning),
                            const SizedBox(width: AppSpacing.xs),
                            Expanded(
                              child: Text(warning,
                                  style: AppText.bodySmall(ctx).copyWith(
                                      color: AppColors.of(ctx).warning)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  // v1.9.4 I10：保存此地址（别名可编辑），与登录凭证按地址隔离
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _saveCurrentServer,
                      icon: const Icon(Icons.bookmark_add_outlined, size: AppIconSize.xs),
                      label: const Text('保存此地址'),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _isTesting ? null : _testConnection,
                        icon: _isTesting
                            ? const SizedBox(
                                width: AppSpacing.lg,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.network_check_outlined, size: AppIconSize.sm),
                        label: Text(_isTesting ? '测试中…' : '测试连接'),
                      ),
                      if (isJoin) ...[
                        const SizedBox(width: AppSpacing.md),
                        FilledButton.tonalIcon(
                          onPressed: _scanInviteCode,
                          icon: const Icon(Icons.qr_code_scanner_outlined, size: AppIconSize.sm),
                          label: const Text('扫码'),
                          // v1.16 V1-1c：tonal 保留 secondaryContainer。
                          style: FilledButton.styleFrom(
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            foregroundColor: Theme.of(context)
                                .colorScheme
                                .onSecondaryContainer,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_testResult != null) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _testResult!.ok
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          size: AppIconSize.xs,
                          color: _testResult!.ok
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.error,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _testResult!.ok
                                ? '连接成功，耗时 ${_testResult!.elapsedMs} ms'
                                : (_testResult!.message ?? '连接失败'),
                            style: AppText.bodySmall(context).copyWith(color: _testResult!.ok
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.error),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  if (isJoin) ...[
                    TextFormField(
                      controller: _inviteCodeController,
                      decoration: const InputDecoration(
                        labelText: '邀请码（6 位）',
                        hintText: '如 8CJW2M',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.key_outlined),
                      ),
                      textCapitalization: TextCapitalization.characters,
                      validator: (v) {
                        final t = v?.trim() ?? '';
                        if (t.isEmpty) return '请输入邀请码';
                        if (t.length != 6 && t.length != 4) {
                          return '邀请码为 6 位（旧版 4 位）';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    TextFormField(
                      controller: _nicknameController,
                      decoration: const InputDecoration(
                        labelText: '家庭内昵称（可选）',
                        hintText: '如"妈妈"，动态里会显示这个名字',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.badge_outlined),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                  ],
                  TextFormField(
                    controller: _usernameController,
                    decoration: InputDecoration(
                      labelText: isJoin ? '设置用户名' : '用户名',
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.person_outline),
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? '请输入用户名' : null,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  TextFormField(
                    controller: _passwordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: isJoin ? '设置密码' : '密码',
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixText: (isRegister || isJoin) ? '至少 6 位' : null,
                    ),
                    validator: (v) {
                      if (v == null || v.isEmpty) return '请输入密码';
                      if ((isRegister || isJoin) && v.length < 6) return '密码至少 6 位';
                      return null;
                    },
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      _error!,
                      style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xl),
                  FilledButton(
                    onPressed: _isLoading ? null : _submit,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                      child: _isLoading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_submitLabel(_mode)),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _modeSwitcher(),
                  if (isRegister) ...[
                    const SizedBox(height: AppSpacing.md),
                    _registerHintCard(context),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 「初始化」入口说明：仅面向全新服务器，创建第一个屋主账号，
  /// 不触碰服务器上的任何已有数据。
  Widget _registerHintCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.5), // alpha: 设计灰底（≈surfaceContainerHigh，保留设计值）
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: AppIconSize.sm, color: cs.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              '「初始化」只用于全新服务器：创建第一个账号并自动成为屋主，'
              '不会改动或删除服务器上的任何数据。'
              '已能登录的服务器请用「登录」，家人请用「邀请加入」。',
              style: AppText.bodySmall(context),
            ),
          ),
        ],
      ),
    );
  }

  /// 三入口切换（5.1）：登录 / 扫邀请码加入 / 首用户初始化。
  /// 初始化入口在服务端已初始化时禁用（探测 /api/auth/status）。
  Widget _modeSwitcher() {
    return Column(
      children: [
        SegmentedButton<_EntryMode>(
          segments: [
            const ButtonSegment(
              value: _EntryMode.login,
              icon: Icon(Icons.login_outlined, size: AppIconSize.sm),
              label: Text('登录'),
            ),
            const ButtonSegment(
              value: _EntryMode.join,
              icon: Icon(Icons.family_restroom_outlined, size: AppIconSize.sm),
              label: Text('邀请加入'),
            ),
            ButtonSegment(
              value: _EntryMode.register,
              icon: _isProbingInit
                  ? const SizedBox(
                      width: AppSpacing.lg,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.rocket_launch_outlined, size: AppIconSize.sm),
              label: const Text('初始化'),
            ),
          ],
          selected: {_mode},
          onSelectionChanged: (modes) {
            final m = modes.first;
            if (m == _EntryMode.register && _initialized == true) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('系统已初始化，注册已关闭；家人请用邀请码加入')),
              );
              return;
            }
            setState(() {
              _mode = m;
              _error = null;
            });
          },
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _modeHint,
          textAlign: TextAlign.center,
          style: AppText.bodySmall(context),
        ),
      ],
    );
  }

  String get _modeHint {
    switch (_mode) {
      case _EntryMode.login:
        return '屋主和成员都从这里登录（同一个账号体系）';
      case _EntryMode.join:
        // v1.15.0 P1-3：有效期由服务端默认决定，生成后显示实际到期时间
        return '邀请码由屋主在「家庭管理 → 成员」里生成，生成后显示实际有效期';
      case _EntryMode.register:
        // v1.13.14 第 2 项：探测失败给出准确原因，而不是笼统的「已初始化」
        if (_probeError != null) return _probeError!;
        return _initialized == false
            ? '全新服务器：创建第一个（屋主）账号'
            : '仅全新服务器可用；已初始化的服务器请登录或用邀请码加入';
    }
  }
}
