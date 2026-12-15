import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// Carries the main-content [FocusNode] from [AppShell] so skip links can move
/// keyboard focus directly into the page's primary content.
class MainLandmarkScope extends InheritedWidget {
  final FocusNode? focusNode;
  const MainLandmarkScope({super.key, this.focusNode, required super.child});

  static MainLandmarkScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MainLandmarkScope>();

  @override
  bool updateShouldNotify(MainLandmarkScope old) => old.focusNode != focusNode;
}

/// Semantic navigation landmark (`<nav>`, WCAG 1.3.1 / 2.4.1, ADR-205).
class NavigationLandmark extends StatelessWidget {
  final String? label;
  final Widget child;
  const NavigationLandmark({super.key, this.label, required this.child});

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        explicitChildNodes: true,
        role: SemanticsRole.navigation,
        label: label ?? context.pick('التنقل الرئيسي', 'Main navigation'),
        child: child,
      );
}

/// Semantic main content landmark (`<main>`, WCAG 1.3.1 / 2.4.1, ADR-205) for
/// box-based pages that do not embed a [FooterLandmark] inside them.
class MainLandmark extends StatelessWidget {
  final FocusNode? focusNode;
  final Widget child;
  const MainLandmark({super.key, this.focusNode, required this.child});

  @override
  Widget build(BuildContext context) {
    final content = focusNode == null
        ? child
        : Focus(
            focusNode: focusNode,
            canRequestFocus: true,
            skipTraversal: true,
            child: child,
          );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      role: SemanticsRole.main,
      label: context.pick('المحتوى الرئيسي', 'Main content'),
      child: content,
    );
  }
}

/// Sliver variant of [MainLandmark] so [PageBody] keeps `<main>` and its
/// sibling [FooterLandmark] (`contentInfo`) un-nested as required by ARIA.
class SliverMainLandmark extends StatelessWidget {
  final Widget sliver;
  const SliverMainLandmark({super.key, required this.sliver});

  @override
  Widget build(BuildContext context) => SliverSemantics(
        container: true,
        explicitChildNodes: true,
        role: SemanticsRole.main,
        label: context.pick('المحتوى الرئيسي', 'Main content'),
        sliver: sliver,
      );
}

/// Semantic footer landmark (`<footer>` / `contentinfo`, ADR-205).
class FooterLandmark extends StatelessWidget {
  final Widget child;
  const FooterLandmark({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        explicitChildNodes: true,
        role: SemanticsRole.contentInfo,
        label: context.pick('تذييل الموقع', 'Site footer'),
        child: child,
      );
}

/// Keyboard-accessible "Skip to main content" link (WCAG 2.4.1, ADR-205).
/// Visually hidden until focused so it stays out of pointer layouts while
/// remaining first in keyboard Tab order.
class SkipToMainLink extends StatefulWidget {
  final String currentPath;
  final VoidCallback onSkip;
  const SkipToMainLink({super.key, this.currentPath = '/', required this.onSkip});

  @override
  State<SkipToMainLink> createState() => _SkipToMainLinkState();
}

class _SkipToMainLinkState extends State<SkipToMainLink> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final label = context.pick('الانتقال إلى المحتوى الرئيسي', 'Skip to main content');
    final path = widget.currentPath.isEmpty ? '/' : widget.currentPath;
    return IgnorePointer(
      ignoring: !_focused,
      child: Opacity(
        opacity: _focused ? 1.0 : 0.0,
        alwaysIncludeSemantics: true,
        child: Semantics(
          container: true,
          link: true,
          linkUrl: Uri(path: path, fragment: 'main-content'),
          label: label,
          child: Material(
            color: pal.bar,
            elevation: _focused ? 6 : 0,
            shape: StadiumBorder(side: BorderSide(color: pal.onBar, width: 2)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('skipToMainLink'),
              onTap: widget.onSkip,
              onFocusChange: (focused) {
                if (mounted && _focused != focused) setState(() => _focused = focused);
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: ExcludeSemantics(
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        label,
                        style: TextStyle(color: pal.onBar, fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                    ),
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
