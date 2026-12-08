import 'package:flutter/widgets.dart';

/// NexChat design tokens — the single source of truth for type sizes,
/// spacing and component sizes. Never write a raw number for these in a
/// screen; pick the token whose *role* matches.
///
/// Type scale (Cairo, tuned for Arabic):
///
/// | Token     | px | Use for                                                  |
/// |-----------|----|----------------------------------------------------------|
/// | micro     | 10 | badges, unread counters, tiny chips                      |
/// | caption   | 11 | timestamps, meta lines, tab-bar labels                   |
/// | label     | 12 | secondary labels, helper text, small buttons             |
/// | bodySm    | 13 | list subtitles, message previews, captions under titles  |
/// | body      | 14 | default body text, chat bubbles, form fields             |
/// | bodyLg    | 15 | list item titles, menu items, primary buttons            |
/// | titleSm   | 16 | card titles, section headers, dialog buttons             |
/// | title     | 18 | app-bar titles, dialog/sheet titles                      |
/// | headline  | 20 | screen headers inside content                            |
/// | headlineLg| 22 | big tab-root headers (Conversations, Discover…)          |
/// | display   | 24 | profile names, hero numbers                              |
/// | displayLg | 28 | onboarding / auth hero titles                            |
/// | hero      | 32 | splash / landing hero                                    |
class AppFontSize {
  AppFontSize._();
  static const micro = 10.0;
  static const caption = 11.0;
  static const label = 12.0;
  static const bodySm = 13.0;
  static const body = 14.0;
  static const bodyLg = 15.0;
  static const titleSm = 16.0;
  static const title = 18.0;
  static const headline = 20.0;
  static const headlineLg = 22.0;
  static const display = 24.0;
  static const displayLg = 28.0;
  static const hero = 32.0;
}

/// 4-pt spacing grid. Use for padding, gaps and margins.
class AppSpacing {
  AppSpacing._();
  static const xxs = 2.0;
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0; // default screen side padding
  static const xl = 20.0;
  static const xxl = 24.0;
  static const xxxl = 32.0;

  /// Horizontal padding for every screen body.
  static const screen = lg;

  static const gapXs = SizedBox(width: xs, height: xs);
  static const gapSm = SizedBox(width: sm, height: sm);
  static const gapMd = SizedBox(width: md, height: md);
  static const gapLg = SizedBox(width: lg, height: lg);
  static const gapXl = SizedBox(width: xl, height: xl);
  static const gapXxl = SizedBox(width: xxl, height: xxl);
}

/// Icon sizes.
class AppIconSize {
  AppIconSize._();
  static const xs = 14.0; // inline with caption text
  static const sm = 18.0; // inline with body text, chips
  static const md = 22.0; // list leading/trailing, app-bar actions
  static const lg = 26.0; // tab bar, big actions
  static const xl = 32.0; // empty-state small
  static const hero = 56.0; // empty-state illustration
}

/// Avatar diameters.
class AppAvatarSize {
  AppAvatarSize._();
  static const xs = 28.0; // reactions, stacked faces
  static const sm = 36.0; // chat bubble sender, app-bar
  static const md = 48.0; // list rows (conversations, contacts)
  static const lg = 64.0; // stories ring, cards
  static const xl = 88.0; // profile header
  static const xxl = 112.0; // own profile / call screen
}

/// Tap-target and control heights.
class AppControlSize {
  AppControlSize._();
  static const minTap = 44.0; // never smaller than this
  static const buttonSm = 36.0;
  static const button = 48.0; // primary button / text field
  static const buttonLg = 54.0; // auth / hero CTA
  static const listTile = 64.0; // conversation / contact row
  static const appBar = 56.0;
}

/// Limits for the OS "font size" accessibility setting so layouts don't break.
const kMinTextScale = 0.9;
const kMaxTextScale = 1.2;
