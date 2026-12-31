import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/services/notification_permission.dart';
import '../features/automotive/automotive.dart';
import '../features/automotive/car_offline_screen.dart';
import '../features/automotive/car_routes.dart';
import '../features/automotive/car_settings_screen.dart';
import '../features/onboarding/onboarding_controller.dart';
import 'linthra_app.dart';
import 'router.dart';

/// What the Android Automotive build replaces in the phone's own bindings.
///
/// The playback engine, servers, library and downloads are all the same. Only
/// the screens differ, and what a car has no use for: the welcome pages and
/// the notification permission.
final List<Override> carApplicationOverrides = <Override>[
  runsInCarProvider.overrideWithValue(true),
  onboardingBootstrapProvider.overrideWith((ref) async => true),
  notificationPermissionProvider
      .overrideWithValue(const _NoNotificationPermission()),
  appRouterProvider.overrideWith(
    (ref) => GoRouter(
      navigatorKey: ref.watch(rootNavigatorKeyProvider),
      initialLocation: CarRoutes.settings,
      routes: <RouteBase>[
        GoRoute(
          path: CarRoutes.settings,
          builder: (context, state) => const CarSettingsScreen(),
          routes: <RouteBase>[
            GoRoute(
              path: 'offline',
              builder: (context, state) => const CarOfflineScreen(),
            ),
          ],
        ),
      ],
    ),
  ),
];

class _NoNotificationPermission implements NotificationPermission {
  const _NoNotificationPermission();

  @override
  Future<void> ensureGranted() async {}

  @override
  Future<NotificationPermissionStatus> status() async =>
      NotificationPermissionStatus.unknown;
}
