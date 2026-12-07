import 'dart:io';

import 'package:flutter/widgets.dart';

/// Which device family Apolo is running on, used to pick the interface style.
enum UiPlatform { android, ios, linux, windows10, windows11, macos, other }

/// Central helper deciding between the phone interface (tabs at the bottom,
/// full-screen player) and the desktop interface (sidebar, player bar,
/// keyboard shortcuts).
///
/// For testing either layout on any machine, set the `APOLO_UI` environment
/// variable to `mobile` or `desktop`:
///   APOLO_UI=mobile apolo
class PlatformUi {
  PlatformUi._();

  static final UiPlatform current = _detect();

  /// Below this window width a desktop build falls back to the phone layout
  /// (e.g. the window was snapped narrow).
  static const double desktopMinWidth = 760;

  static bool get isAndroid => current == UiPlatform.android;
  static bool get isLinux => current == UiPlatform.linux;
  static bool get isWindows =>
      current == UiPlatform.windows10 || current == UiPlatform.windows11;
  static bool get isWindows11 => current == UiPlatform.windows11;
  static bool get isMacOS => current == UiPlatform.macos;

  static bool get isDesktop => isLinux || isWindows || isMacOS;
  static bool get isMobile => !isDesktop;

  static String? get _override {
    final v = Platform.environment['APOLO_UI']?.trim().toLowerCase();
    return (v == 'mobile' || v == 'desktop') ? v : null;
  }

  /// True when the desktop interface should be shown for this window size.
  static bool useDesktopLayout(BuildContext context) {
    final forced = _override;
    if (forced != null) return forced == 'desktop';
    return isDesktop && MediaQuery.sizeOf(context).width >= desktopMinWidth;
  }

  /// Human-readable name (Ajustes, reportes de error).
  static String get label => switch (current) {
        UiPlatform.android => 'Android',
        UiPlatform.ios => 'iOS',
        UiPlatform.linux => 'Linux',
        UiPlatform.windows10 => 'Windows 10',
        UiPlatform.windows11 => 'Windows 11',
        UiPlatform.macos => 'macOS',
        UiPlatform.other => Platform.operatingSystem,
      };

  static UiPlatform _detect() {
    if (Platform.isAndroid) return UiPlatform.android;
    if (Platform.isIOS) return UiPlatform.ios;
    if (Platform.isLinux) return UiPlatform.linux;
    if (Platform.isMacOS) return UiPlatform.macos;
    if (Platform.isWindows) {
      // Windows 11 still reports "10.0"; it's told apart by build >= 22000.
      // operatingSystemVersion looks like: "Windows 10 Pro" 10.0 (Build 22631)
      final m = RegExp(r'Build (\d+)')
          .firstMatch(Platform.operatingSystemVersion);
      final build = int.tryParse(m?.group(1) ?? '') ?? 0;
      return build >= 22000 ? UiPlatform.windows11 : UiPlatform.windows10;
    }
    return UiPlatform.other;
  }
}
