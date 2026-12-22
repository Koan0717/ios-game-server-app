import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/demo_backend_service.dart';
import '../../core/services/game_server_repository.dart';
import '../../core/theme/app_theme.dart';
import 'package:gameforge_app/core/utils/ascii_input.dart';

/// Authentication screen with one-tap demo mode launch and live backend login/register.
class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _baseUrlController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _displayNameController = TextEditingController();

  bool _isRegister = false;
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  bool _isStartingDemo = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final stored = ref.read(activeBaseUrlProvider);
    if (kIsWeb &&
        stored == 'http://127.0.0.1:8080' &&
        (Uri.base.scheme == 'http' || Uri.base.scheme == 'https')) {
      _baseUrlController.text = Uri.base.origin;
    } else {
      _baseUrlController.text = stored;
    }
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  Future<void> _enterDemoMode({int initialTab = 0}) async {
    if (_isStartingDemo || _isSubmitting) return;
    setState(() {
      _isStartingDemo = true;
      _errorMessage = null;
    });
    try {
      ref.read(selectedHomeTabProvider.notifier).select(initialTab);
      await ref.read(appModeProvider.notifier).setMode(AppMode.demo);
      await ref.read(authProvider.notifier).login(
            DemoGameServerRepository.demoEmail,
            DemoGameServerRepository.demoPassword,
          );
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _formatError(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isStartingDemo = false;
        });
      }
    }
  }

  Future<void> _submitLiveAuth() async {
    if (_isSubmitting || _isStartingDemo) return;
    final form = _formKey.currentState;
    if (form == null || !form.validate()) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final rawUrl = _baseUrlController.text.trim();
      await ref.read(activeBaseUrlProvider.notifier).setBaseUrl(rawUrl);
      await ref.read(appModeProvider.notifier).setMode(AppMode.remote);

      final email = _emailController.text.trim();
      final password = _passwordController.text;
      if (_isRegister) {
        await ref.read(authProvider.notifier).register(
              email: email,
              password: password,
              displayName: _displayNameController.text.trim(),
            );
      } else {
        await ref.read(authProvider.notifier).login(email, password);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _formatError(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  void _fillDemoCredentials() {
    setState(() {
      _isRegister = false;
      _emailController.text = DemoGameServerRepository.demoEmail;
      _passwordController.text = DemoGameServerRepository.demoPassword;
      _errorMessage = null;
    });
  }

  void _applyBaseUrlPreset(String url) {
    setState(() {
      _baseUrlController.text = url;
      _errorMessage = null;
    });
    ref.read(activeBaseUrlProvider.notifier).setBaseUrl(url);
  }

  String _formatError(Object error) {
    if (error is ApiException) {
      return error.message;
    }
    return '接続に失敗しました。URL・ネットワーク設定を確認してください。（$error）';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final busy = _isSubmitting || _isStartingDemo;

    return Scaffold(
      body: Stack(
        children: [
          // Subtle ambient radial glow backdrop for the gaming control-center aesthetic.
          Positioned(
            top: -120,
            left: -80,
            child: IgnorePointer(
              child: Container(
                width: 320,
                height: 320,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      AppColors.primary.withValues(alpha: 0.18),
                      AppColors.primary.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -140,
            right: -90,
            child: IgnorePointer(
              child: Container(
                width: 320,
                height: 320,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      AppColors.accent.withValues(alpha: 0.16),
                      AppColors.accent.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHeroHeader(textTheme),
                      const SizedBox(height: 20),
                      _buildDemoLaunchCard(textTheme, busy),
                      const SizedBox(height: 16),
                      _buildAuthFormCard(textTheme, busy),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroHeader(TextTheme textTheme) {
    return Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.primary.withValues(alpha: 0.28),
                AppColors.accent.withValues(alpha: 0.24),
              ],
            ),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.5),
              width: 1.4,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withValues(alpha: 0.22),
                blurRadius: 24,
                spreadRadius: 2,
              ),
            ],
          ),
          child: const Icon(
            Icons.dns_rounded,
            size: 36,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'GameForge',
          style: textTheme.headlineMedium?.copyWith(
            fontSize: 30,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'iOS / Android 対応ゲームサーバー統合管理',
          style: textTheme.bodySmall?.copyWith(fontSize: 13),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        const Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            _FeatureChip(icon: Icons.widgets_rounded, label: 'Docker対応'),
            _FeatureChip(icon: Icons.bedtime_rounded, label: '自動スリープ'),
            _FeatureChip(
              icon: Icons.wifi_tethering_rounded,
              label: 'LANルーム',
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDemoLaunchCard(TextTheme textTheme, bool busy) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.primary.withValues(alpha: 0.14),
            AppColors.accent.withValues(alpha: 0.10),
          ],
        ),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.rocket_launch_rounded,
                size: 18,
                color: AppColors.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'バックエンド未構築でも全機能を体験',
                  style: textTheme.bodySmall?.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: busy ? null : () => _enterDemoMode(initialTab: 0),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            ),
            icon: _isStartingDemo
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.bg,
                    ),
                  )
                : const Icon(Icons.play_circle_filled_rounded),
            label: const Text('デモモードで今すぐ試す（サーバー不要）'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: busy ? null : () => _enterDemoMode(initialTab: 1),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              side: BorderSide(
                color: AppColors.primary.withValues(alpha: 0.45),
              ),
            ),
            icon: const Icon(Icons.phone_android_rounded, size: 18),
            label: const Text('端末単体サーバーを開く（PC不要）'),
          ),
        ],
      ),
    );
  }

  Widget _buildAuthFormCard(TextTheme textTheme, bool busy) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'ライブバックエンドへ接続',
                style: textTheme.titleSmall?.copyWith(
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment<bool>(
                    value: false,
                    label: Text('ログイン'),
                    icon: Icon(Icons.login_rounded, size: 18),
                  ),
                  ButtonSegment<bool>(
                    value: true,
                    label: Text('新規登録'),
                    icon: Icon(Icons.person_add_rounded, size: 18),
                  ),
                ],
                selected: {_isRegister},
                onSelectionChanged: busy
                    ? null
                    : (selection) {
                        setState(() {
                          _isRegister = selection.first;
                          _errorMessage = null;
                        });
                      },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _baseUrlController,
                enabled: !busy,
                keyboardType: TextInputType.url,
                inputFormatters: AsciiInput.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'ホスト バックエンドURL',
                  hintText: 'http://192.168.x.x:8080',
                  helperText:
                      'Android エミュレータ: http://10.0.2.2:8080 / iOS・LAN: http://192.168.x.x:8080',
                  helperMaxLines: 2,
                  prefixIcon: Icon(Icons.dns_outlined),
                ),
                validator: (value) {
                  final trimmed = (value ?? '').trim();
                  if (trimmed.isEmpty) {
                    return 'バックエンドURLを入力してください';
                  }
                  return null;
                },
                onChanged: (value) {
                  if (value.trim().isNotEmpty) {
                    ref
                        .read(activeBaseUrlProvider.notifier)
                        .setBaseUrl(value.trim());
                  }
                },
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.android_rounded, size: 15),
                    label: const Text('10.0.2.2:8080'),
                    onPressed: busy
                        ? null
                        : () => _applyBaseUrlPreset('http://10.0.2.2:8080'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.wifi_rounded, size: 15),
                    label: const Text('192.168.1.50:8080'),
                    onPressed: busy
                        ? null
                        : () => _applyBaseUrlPreset('http://192.168.1.50:8080'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.computer_rounded, size: 15),
                    label: const Text('127.0.0.1:8080'),
                    onPressed: busy
                        ? null
                        : () => _applyBaseUrlPreset('http://127.0.0.1:8080'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_isRegister) ...[
                TextFormField(
                  controller: _displayNameController,
                  enabled: !busy,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '表示名',
                    hintText: '例: GameAdmin',
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                  validator: (value) {
                    if (_isRegister && (value ?? '').trim().isEmpty) {
                      return '表示名を入力してください';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _emailController,
                enabled: !busy,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'メールアドレス',
                  hintText: 'demo@gameforge.app',
                  prefixIcon: Icon(Icons.mail_outline_rounded),
                ),
                validator: (value) {
                  final trimmed = (value ?? '').trim();
                  if (trimmed.isEmpty || !trimmed.contains('@')) {
                    return '有効なメールアドレスを入力してください';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _passwordController,
                enabled: !busy,
                obscureText: _obscurePassword,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submitLiveAuth(),
                decoration: InputDecoration(
                  labelText: 'パスワード',
                  hintText: '4文字以上',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: _obscurePassword ? 'パスワードを表示' : 'パスワードを隠す',
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () {
                      setState(() {
                        _obscurePassword = !_obscurePassword;
                      });
                    },
                  ),
                ),
                validator: (value) {
                  if ((value ?? '').length < 4) {
                    return 'パスワードは4文字以上で入力してください';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  avatar: const Icon(
                    Icons.auto_fix_high_rounded,
                    size: 16,
                    color: AppColors.primary,
                  ),
                  label: const Text('demo@gameforge.app / demo1234 を自動入力'),
                  onPressed: busy ? null : _fillDemoCredentials,
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.error.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.error.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: AppColors.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: busy ? null : _submitLiveAuth,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  side: BorderSide(
                    color: AppColors.primary.withValues(alpha: 0.55),
                  ),
                  foregroundColor: AppColors.primary,
                ),
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primary,
                        ),
                      )
                    : Icon(
                        _isRegister
                            ? Icons.person_add_alt_1_rounded
                            : Icons.login_rounded,
                      ),
                label: Text(_isRegister ? 'アカウントを作成して接続' : 'ログインして接続'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
