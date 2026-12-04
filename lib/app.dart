import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'core/routes/app_routes.dart';
import 'core/routes/root_navigator_key.dart';
import 'core/services/app_shortcut_service.dart';
import 'core/services/chat_notification_watcher.dart';
import 'core/services/idle_lock_gate.dart';
import 'core/theme/app_font.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/app_theme_color.dart';
import 'features/theme/bloc/theme_bloc.dart';
import 'features/theme/bloc/theme_state.dart';

class MobileShopApp extends StatelessWidget {
  final ThemeMode initialThemeMode;
  final AppThemeColor initialThemeColor;
  final AppFont initialFont;
  const MobileShopApp({
    super.key,
    this.initialThemeMode = ThemeMode.light,
    this.initialThemeColor = AppThemeColor.indigo,
    this.initialFont = AppFont.manrope,
  });

  @override
  Widget build(BuildContext context) {
    // ThemeBloc lives above MaterialApp so any screen can read/toggle
    // it later — today only the Profile screen's Dark Mode row does.
    // ChatNotificationWatcher and IdleLockGate both sit above MaterialApp
    // so they keep running for the app's whole lifetime, independent of
    // whatever screen is currently on top -- see each one's own doc
    // comment for what it does. IdleLockGate is outermost since its
    // root Listener needs to see every tap anywhere in the app, and it
    // needs to intercept every app resume regardless of what else is
    // mounted.
    return IdleLockGate(
      child: ChatNotificationWatcher(
        child: BlocProvider(
          create: (_) => ThemeBloc(
            initialMode: initialThemeMode,
            initialThemeColor: initialThemeColor,
            initialFont: initialFont,
          ),
          child: BlocBuilder<ThemeBloc, ThemeState>(
            builder: (context, themeState) {
              return MaterialApp(
                navigatorKey: rootNavigatorKey,
                title: '4B Mobiles',
                debugShowCheckedModeBanner: false,
                theme: buildAppTheme(),
                darkTheme: buildAppDarkTheme(),
                themeMode: themeState.mode,
                initialRoute: AppRoutes.splash,
                routes: AppRoutes.routes,
                navigatorObservers: [AppShortcutService.navigatorObserver],
              );
            },
          ),
        ),
      ),
    );
  }
}
