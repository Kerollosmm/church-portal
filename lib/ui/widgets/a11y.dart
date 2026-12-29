import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/semantics.dart' show AttributedString, LocaleStringAttribute;
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// User-controlled pause state for ambient/looping animations ([HeroStage],
/// `_PulseDot`, WCAG 2.2.2 Pause, Stop, Hide — ADR-206).
final ValueNotifier<bool> userMotionPaused = ValueNotifier<bool>(false);

/// Toggles [userMotionPaused] between paused and playing.
void toggleUserMotionPaused() => userMotionPaused.value = !userMotionPaused.value;

final Set<Object> _visibleHeroMotionToggles = <Object>{};

/// Whether any mounted [HeroStage] currently has its labeled [HeroMotionToggle]
/// visible inside the viewport. Used by [AppShell] to suppress the duplicate
/// live-banner pause icon while the hero toggle is on screen and restore it as
/// soon as the hero scrolls out of view.
final ValueNotifier<bool> heroMotionToggleVisible = ValueNotifier<bool>(false);

void _syncHeroMotionToggleNotifier() {
  final next = _visibleHeroMotionToggles.isNotEmpty;
  if (heroMotionToggleVisible.value != next) heroMotionToggleVisible.value = next;
}

/// Records whether [owner]'s [HeroMotionToggle] is currently visible inside the
/// viewport. Safe to call during `dispose()` or layout-time scroll updates.
void setHeroMotionToggleVisible(Object owner, {required bool visible}) {
  final changed = visible ? _visibleHeroMotionToggles.add(owner) : _visibleHeroMotionToggles.remove(owner);
  if (!changed) return;
  final next = _visibleHeroMotionToggles.isNotEmpty;
  if (heroMotionToggleVisible.value == next) return;
  if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncHeroMotionToggleNotifier());
  } else {
    heroMotionToggleVisible.value = next;
  }
}

/// Effective pause state for user-togglable animations (`_PulseDot` and its
/// banner toggle): auto-pauses when OS reduced-motion
/// ([MediaQuery.disableAnimationsOf] or off-web [MediaQuery.accessibleNavigationOf])
/// is active, while still allowing the visitor to toggle manually via
/// [userMotionPaused].
bool isMotionPausedFor(BuildContext context, bool userPaused, {bool isWeb = kIsWeb}) {
  final osReduced =
      MediaQuery.disableAnimationsOf(context) || (!isWeb && MediaQuery.accessibleNavigationOf(context));
  return osReduced ? !userPaused : userPaused;
}

/// Localized Arabic / English action label for motion pause/play toggles.
String motionToggleLabel(BuildContext context, {required bool paused}) => paused
    ? context.pick('تشغيل الحركة', 'Play animation')
    : context.pick('إيقاف الحركة', 'Pause animation');

/// Returns the opposite app locale (`en` when currently Arabic, `ar` when English).
Locale oppositeLocale(BuildContext context) =>
    context.isAr ? const Locale('en') : const Locale('ar');

/// Builds an [AttributedString] tagged with [LocaleStringAttribute] across its
/// full range so assistive technologies switch pronunciation (WCAG 3.1.2).
AttributedString localizedAttributedString(String text, {required Locale locale}) =>
    AttributedString(
      text,
      attributes: text.isEmpty
          ? const []
          : [LocaleStringAttribute(range: TextRange(start: 0, end: text.length), locale: locale)],
    );

/// Resolves a bilingual content field together with its actual [Locale] and
/// whether it fell back to the opposite language.
({String text, Locale locale, bool isFallback}) pickWithLocale(
  BuildContext context,
  String ar,
  String en,
) {
  if (context.isAr) {
    if (ar.isNotEmpty) return (text: ar, locale: const Locale('ar'), isFallback: false);
    return (text: en, locale: const Locale('en'), isFallback: en.isNotEmpty);
  }
  if (en.isNotEmpty) return (text: en, locale: const Locale('en'), isFallback: false);
  return (text: ar, locale: const Locale('ar'), isFallback: ar.isNotEmpty);
}

/// Renders [text] with an explicit semantic [LocaleStringAttribute] when its
/// [locale] differs from the active app locale (WCAG 3.1.2 Language of Parts).
class LocaleTaggedText extends StatelessWidget {
  final String text;
  final Locale locale;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  const LocaleTaggedText(
    this.text, {
    super.key,
    required this.locale,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  @override
  Widget build(BuildContext context) {
    final activeLang = Localizations.localeOf(context).languageCode;
    final widget = Text(
      text,
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
    if (text.isEmpty || locale.languageCode == activeLang) return widget;
    return Semantics(
      attributedLabel: localizedAttributedString(text, locale: locale),
      child: ExcludeSemantics(child: widget),
    );
  }
}

/// High-contrast 48x48dp pause/play control for ambient hero and live-dot
/// animations (WCAG 2.2.2 Pause, Stop, Hide — ADR-206).
class HeroMotionToggle extends StatelessWidget {
  final bool paused;
  final VoidCallback onToggle;

  const HeroMotionToggle({
    super.key,
    required this.paused,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final label = motionToggleLabel(context, paused: paused);
    return OutlinedButton.icon(
      key: const Key('heroMotionToggle'),
      onPressed: onToggle,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: const StadiumBorder(),
        backgroundColor: pal.poster.parchmentSurface.withValues(alpha: pal.dark ? 0.84 : 0.88),
        foregroundColor: pal.poster.parchmentInk,
        side: BorderSide(color: pal.poster.goldBorder.withValues(alpha: 0.72), width: 1.2),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontSize: 12.5, fontWeight: FontWeight.w700),
      ),
      icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 18),
      label: Text(label),
    );
  }
}
