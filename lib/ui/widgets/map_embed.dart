import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/models.dart';
import '../../state/providers.dart';
import 'map_embed_stub.dart' if (dart.library.js_interop) 'map_embed_web.dart' as platform;
import 'poster_system.dart';

/// Builds the map view for an embed URL (iframe on web, [fallback] elsewhere).
typedef MapViewBuilder = Widget Function(BuildContext context, String embedUrl, Widget fallback);

/// Embedded Google Map (iframe on web, static card elsewhere) with
/// "Open in Google Maps" and GPS directions buttons.
class ChurchMap extends ConsumerWidget {
  final ChurchSettings settings;
  final double height;

  /// Map adapter (tests inject a fake that records the embed URL).
  final MapViewBuilder mapView;
  const ChurchMap({super.key, required this.settings, this.height = 300, this.mapView = platform.buildMapView});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOnline = ref.watch(connectivityProvider).value ?? ref.watch(connectivityEnvProvider).isOnline;
    final fallback = _fallback(context);
    return PosterSurfaceCard(
      variant: PosterSurfaceVariant.parchment,
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: height,
          child: isOnline
              ? mapView(context, mapsEmbedUrl(settings, lang: context.isAr ? 'ar' : 'en'), fallback)
              : fallback,
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              ExcludeSemantics(child: Icon(Icons.location_on, color: context.pal.primary)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(context.pick(settings.addressAr, settings.addressEn),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                onPressed: () => openUrl(mapsSearchUrl(settings)),
                icon: const Icon(Icons.map_outlined),
                label: Text(context.tr('openInMaps')),
              ),
              OutlinedButton.icon(
                onPressed: () => openUrl(mapsDirectionsUrl(settings)),
                icon: const Icon(Icons.directions),
                label: Text(context.tr('directions')),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _fallback(BuildContext context) {
    final poster = context.pal.poster;
    return FocusRingInkWell(
      inkWellKey: const Key('mapEmbedFallback'),
      onTap: () => openUrl(mapsSearchUrl(settings)),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(kPosterRadius)),
      focusBorderColor: context.pal.primary,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              poster.parchmentSurface,
              Color.alphaBlend(poster.gold.withValues(alpha: 0.14), poster.parchmentSurface),
            ],
          ),
        ),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ExcludeSemantics(child: Icon(Icons.map_rounded, size: 56, color: context.pal.primary)),
            const SizedBox(height: 8),
            Text(context.tr('location'), style: TextStyle(fontWeight: FontWeight.w700, color: poster.parchmentInk)),
          ]),
        ),
      ),
    );
  }
}

/// Wraps a map view with click-to-interact protection:
/// When inactive, scroll and wheel events pass through freely.
/// Tapping unlocks interactivity, displaying a lock button to relock.
class MapInteractionGuard extends StatefulWidget {
  final Widget child;
  final WidgetBuilder? activeChildBuilder;
  final ValueChanged<bool>? onActiveChanged;
  final bool initialActive;
  final Object? resetToken;

  const MapInteractionGuard({
    super.key,
    required this.child,
    this.activeChildBuilder,
    this.onActiveChanged,
    this.initialActive = false,
    this.resetToken,
  });

  @override
  State<MapInteractionGuard> createState() => _MapInteractionGuardState();
}

class _MapInteractionGuardState extends State<MapInteractionGuard> {
  late bool _active;
  bool _shieldFocused = false;

  @override
  void initState() {
    super.initState();
    _active = widget.initialActive;
  }

  @override
  void didUpdateWidget(covariant MapInteractionGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetToken != oldWidget.resetToken) {
      _setActive(widget.initialActive);
    } else if (widget.initialActive != oldWidget.initialActive && widget.initialActive != _active) {
      _setActive(widget.initialActive);
    }
  }

  void _setActive(bool value) {
    if (_active == value) return;
    setState(() => _active = value);
    widget.onActiveChanged?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    return TapRegion(
      onTapOutside: (_) {
        if (_active) _setActive(false);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: !_active,
            child: _active && widget.activeChildBuilder != null
                ? widget.activeChildBuilder!(context)
                : widget.child,
          ),
          if (!_active)
            Positioned.fill(
              child: Semantics(
                key: const Key('mapInteractShield'),
                container: true,
                button: true,
                label: context.tr('mapTapToInteract'),
                onTap: () => _setActive(true),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: FocusableActionDetector(
                    onFocusChange: (focused) {
                      if (mounted && _shieldFocused != focused) {
                        setState(() => _shieldFocused = focused);
                      }
                    },
                    actions: <Type, Action<Intent>>{
                      ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _setActive(true)),
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _setActive(true),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              context.pal.poster.parchmentSurface.withValues(alpha: 0.24),
                              context.pal.poster.parchmentSurface.withValues(alpha: 0.08),
                              context.pal.poster.parchmentSurface.withValues(alpha: 0.92),
                            ],
                            stops: const [0.0, 0.72, 1.0],
                          ),
                          border: _shieldFocused ? Border.all(color: context.pal.primary, width: 3) : null,
                        ),
                        alignment: Alignment.center,
                        child: ExcludeSemantics(
                          child: Builder(builder: (context) {
                            final poster = context.pal.poster;
                            final pill = Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                              decoration: BoxDecoration(
                                color: poster.espressoSurface,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: _shieldFocused ? poster.espressoInk : poster.gold.withValues(alpha: 0.65),
                                  width: _shieldFocused ? 2.5 : kPosterBorderWidth,
                                ),
                                boxShadow: [
                                  BoxShadow(color: context.pal.shadow(0.28), blurRadius: 12, offset: const Offset(0, 3)),
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.touch_app_rounded, color: poster.gold, size: 20),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      context.tr('mapTapToInteract'),
                                      style: TextStyle(
                                        color: poster.espressoInk,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                            if (widget.activeChildBuilder == null) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                child: pill,
                              );
                            }
                            return Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 72,
                                    height: 72,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: poster.parchmentSurface.withValues(alpha: 0.92),
                                      border: Border.all(
                                        color: poster.gold.withValues(alpha: 0.62),
                                        width: kPosterBorderWidth,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Icon(
                                      Icons.map_rounded,
                                      key: const Key('mapFacadeIcon'),
                                      size: 38,
                                      color: context.pal.primary,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  pill,
                                ],
                              ),
                            );
                          }),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_active)
            PositionedDirectional(
              top: 12,
              end: 12,
              child: FilledButton.icon(
                key: const Key('mapLockScrollBtn'),
                style: FilledButton.styleFrom(
                  backgroundColor: context.pal.bar,
                  foregroundColor: context.pal.onBar,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  elevation: 4,
                ),
                onPressed: () => _setActive(false),
                icon: const Icon(Icons.lock_outline_rounded, size: 16),
                label: Text(
                  context.tr('mapLockScroll'),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
