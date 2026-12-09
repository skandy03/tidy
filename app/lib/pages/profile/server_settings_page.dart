import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../providers/server_settings_provider.dart';
import '../../theme/app_text.dart';

/// 服务器配置页：首次启动引导 + 401 跳转。
/// 未注册过用户时显示注册（仅首用户可注册），否则显示登录。
class ServerSettingsPage extends StatefulWidget {
  final VoidCallback? onConfigured;

  const ServerSettingsPage({super.key, this.onConfigured});

  @override
  State<ServerSettingsPage> createState() => _ServerSettingsPageState();
}

class _ServerSettingsPageState extends State<ServerSettingsPage> {
  final _formKey = GlobalKey<FormState>();
  final _serverUrlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isRegisterMode = false;
  bool _isLoading = false;
  String? _error;

  /// 手动「测试连接」的独立状态：与登录互不影响（不锁登录按钮）。
  bool _isTesting = false;
  HealthCheckResult? _testResult;

  @override
  void initState() {
    super.initState();
    final server = context.read<ServerSettingsProvider>();
    _serverUrlController.text = server.serverUrl;
    _usernameController.text = server.username;
  }

  @override
  void dispose() {
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final server = context.read<ServerSettingsProvider>();
      if (_isRegisterMode) {
        await server.register(
          _serverUrlController.text.trim(),
          _usernameController.text.trim(),
          _passwordController.text,
        );
      } else {
        await server.login(
          _serverUrlController.text.trim(),
          _usernameController.text.trim(),
          _passwordController.text,
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_isRegisterMode ? '注册成功' : '登录成功')),
      );
      widget.onConfigured?.call();
    } catch (e) {
      setState(() {
        _error = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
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
      debugPrint('服务端健康检查异常: ' + e.toString());
      result = HealthCheckResult(
          ok: false, elapsedMs: 0, message: '连接失败，请检查地址与网络');
    }
    if (!mounted) return;
    setState(() {
      _isTesting = false;
      _testResult = result;
    });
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
    return Scaffold(
      appBar: AppBar(
        title: Text(_isRegisterMode ? '初始化服务器' : '连接服务器'),
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.dns_outlined,
                    size: 64,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '自托管服务器',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '输入你的简物服务器地址：IPv4 例如 http://192.168.1.10:8630；'
                    'IPv6 需用方括号包裹，例如 http://[fd00::1]:8630',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: _serverUrlController,
                    decoration: const InputDecoration(
                      labelText: '服务器地址',
                      hintText: 'http://192.168.1.10:8630',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.link_outlined),
                    ),
                    validator: _validateServerUrl,
                    keyboardType: TextInputType.url,
                    onChanged: (_) {
                      // 地址改了，上一次的测试结论就失效了
                      if (_testResult != null) setState(() => _testResult = null);
                    },
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _isTesting ? null : _testConnection,
                      icon: _isTesting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_check_outlined, size: 18),
                      label: Text(_isTesting ? '测试中…' : '测试连接'),
                    ),
                  ),
                  if (_testResult != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _testResult!.ok
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          size: 16,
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
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _usernameController,
                    decoration: const InputDecoration(
                      labelText: '用户名',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? '请输入用户名' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _passwordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: '密码',
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixText: _isRegisterMode ? '至少 6 位' : null,
                    ),
                    validator: (v) {
                      if (v == null || v.isEmpty) return '请输入密码';
                      if (_isRegisterMode && v.length < 6) return '密码至少 6 位';
                      return null;
                    },
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: AppText.bodySmall(context).copyWith(color: Theme.of(context).colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _isLoading ? null : _submit,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: _isLoading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_isRegisterMode ? '注册并登录' : '登录'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _isLoading
                        ? null
                        : () {
                            setState(() {
                              _isRegisterMode = !_isRegisterMode;
                              _error = null;
                            });
                          },
                    child: Text(_isRegisterMode
                        ? '已有用户？去登录'
                        : '首次使用？初始化管理员账号'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
