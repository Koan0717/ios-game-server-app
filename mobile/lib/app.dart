import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/models/models.dart';
import 'core/providers/app_providers.dart';
import 'core/services/demo_backend_service.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/auth_screen.dart';
import 'features/dashboard/home_shell.dart';

/// Root application widget switching cleanly between [AuthScreen] and [HomeShell].
class GameForgeApp extends ConsumerWidget {
  const GameForgeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final token = ref.watch(authTokenProvider);
    final mode = ref.watch(appModeProvider);

    Widget home;
    if (token == null || token.isEmpty) {
      home = const AuthScreen();
    } else {
      final authAsync = ref.watch(authProvider);
      home = authAsync.when(
        data: (user) => user != null ? const HomeShell() : const AuthScreen(),
        loading: () => _AuthLoadingScreen(mode: mode),
        error: (error, _) => _AuthErrorScreen(
          error: error,
          onRetry: () => ref.read(authProvider.notifier).refresh(),
          onReturnToLogin: () => ref.read(authProvider.notifier).logout(),
          onTryDemo: () async {
            await ref.read(appModeProvider.notifier).setMode(AppMode.demo);
            await ref.read(authProvider.notifier).login(
                  DemoGameServerRepository.demoEmail,
                  DemoGameServerRepository.demoPassword,
                );
          },
        ),
      );
    }

    return MaterialApp(
      title: 'GameForge',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: home,
    );
  }
}

class _AuthLoadingScreen extends StatelessWidget {
  const _AuthLoadingScreen({required this.mode});

  final AppMode mode;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.45),
                  ),
                ),
                child: const Icon(
                  Icons.dns_rounded,
                  color: AppColors.primary,
                  size: 32,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'GameForge',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                '${mode.label}へ接続しています…',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 20),
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuthErrorScreen extends StatelessWidget {
  const _AuthErrorScreen({
    required this.error,
    required this.onRetry,
    required this.onReturnToLogin,
    required this.onTryDemo,
  });

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback onReturnToLogin;
  final VoidCallback onTryDemo;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: AppColors.error.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(
                          Icons.cloud_off_rounded,
                          color: AppColors.error,
                          size: 28,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'セッションの確認に失敗しました',
                        style: Theme.of(context).textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        error.toString(),
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('再試行'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: onTryDemo,
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text('デモモードで開く'),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: onReturnToLogin,
                        child: const Text('ログイン画面へ戻る'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
