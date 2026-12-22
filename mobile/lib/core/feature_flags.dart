/// Compile-time feature flags.
///
/// Unreleased features stay in the codebase but are hidden from store /
/// GitHub release builds unless explicitly enabled with `--dart-define`.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Paid Cloud VPS (Method A: dedicated VPS brokerage). Not yet public.
///
/// Enable for internal builds only:
/// `flutter run --dart-define=GAMEFORGE_CLOUD_VPS=true`
const bool kCloudVpsEnabled = bool.fromEnvironment('GAMEFORGE_CLOUD_VPS');

/// Riverpod handle for [kCloudVpsEnabled] so tests / internal builds can
/// override it without changing the compile-time default.
final cloudVpsEnabledProvider = Provider<bool>((ref) => kCloudVpsEnabled);
