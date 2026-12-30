import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// Shared section card layout used across admin settings editors
/// (`AppearanceEditor`, `BannerEditor`, `FeaturesEditor`, and
/// `AdvancedOwnerScreen`).
class AdminSectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;
  final String? hint;
  final Key? cardKey;
  final Color? iconColor;
  final double headerSpacing;

  const AdminSectionCard({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.hint,
    this.cardKey,
    this.iconColor,
    this.headerSpacing = 8,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      key: cardKey,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(icon, color: iconColor ?? context.pal.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: context.pal.primary,
                  ),
                ),
              ),
            ]),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  hint!,
                  style: TextStyle(color: context.pal.muted, fontSize: 12.5),
                ),
              ),
            SizedBox(height: headerSpacing),
            ...children,
          ],
        ),
      ),
    );
  }
}
