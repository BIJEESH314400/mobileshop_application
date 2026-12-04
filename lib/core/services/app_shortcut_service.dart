import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../routes/app_routes.dart';
import '../routes/root_navigator_key.dart';
import '../utils/app_logger.dart';
import 'idle_lock_gate.dart';

/// Launcher app shortcuts and home-screen widget rows (2026-12-04).
/// The native side (MainActivity.kt, shortcuts.xml, the widget provider)
/// hands the requested route to this service.
///
/// A requested route opens only when:
///  1. Dashboard is the active screen (reached only after login or PIN
///     unlock), and
///  2. no PIN lock is due. IdleLockGate pushes the MPIN screen when the
///     app comes back to the foreground after the 5-minute idle budget.
///     That check uses the same saved timestamp as IdleLockGate, so the
///     shortcut waits instead of opening underneath the PIN screen.
///
/// Once the lock is dismissed, Dashboard becomes the active screen again,
/// and the pending route opens then.
class AppShortcutService {
  AppShortcutService._();

  static const _channel = MethodChannel('com.fourbmobiles.app/shortcuts');

  /// Register this in MaterialApp's navigatorObservers so pending routes
  /// get re-checked after every route change.
  static final NavigatorObserver navigatorObserver = _ShortcutNavigatorObserver();

  static String? _pendingRoute;
  static String? _topRouteName;
  static bool _checking = false;

  /// Call once from main(), after Firebase is initialized and before runApp().
  static Future<void> init() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShortcut') {
        _pendingRoute = call.arguments as String?;
        tryOpenPending();
      }
    });
    try {
      final route = await _channel.invokeMethod<String>('getInitialRoute');
      if (route != null) _pendingRoute = route;
    } catch (e, st) {
      AppLogger.error('AppShortcutService.init', e, st);
    }
  }

  /// Starts the open check. It is async (it reads the lock state), so the
  /// actual push happens in _openWhenUnlocked.
  static void tryOpenPending() {
    if (_pendingRoute == null || _checking) return;
    if (_topRouteName != AppRoutes.dashboard) return;
    if (FirebaseAuth.instance.currentUser == null) return;
    _checking = true;
    _openWhenUnlocked().whenComplete(() => _checking = false);
  }

  static Future<void> _openWhenUnlocked() async {
    final route = _pendingRoute;
    if (route == null) return;

    // Ask the live idle lock. If a PIN lock is due or showing, don't open
    // underneath it: the route stays pending and opens after unlock, when
    // Dashboard is active again.
    if (await IdleLockGate.isLockDue()) return;

    // Re-check after the await: the screen or the pending route may have
    // changed while we were waiting.
    if (_pendingRoute != route || _topRouteName != AppRoutes.dashboard) return;
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null) return;
    _pendingRoute = null;
    IdleLockGate.noteActivity();
    navigator.pushNamed(route);
  }

  static void _setTop(Route<dynamic>? route) {
    _topRouteName = route?.settings.name;
  }
}

class _ShortcutNavigatorObserver extends NavigatorObserver {
  void _checkAfterFrame() {
    // Deferred to after the frame so we never push while the navigator
    // is still processing the route change that called us.
    WidgetsBinding.instance.addPostFrameCallback((_) => AppShortcutService.tryOpenPending());
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppShortcutService._setTop(route);
    _checkAfterFrame();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppShortcutService._setTop(previousRoute);
    _checkAfterFrame();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppShortcutService._setTop(previousRoute);
    _checkAfterFrame();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    AppShortcutService._setTop(newRoute);
    _checkAfterFrame();
  }
}
