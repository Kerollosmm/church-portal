import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../domain/share.dart';

/// Harmonized WhatsApp brand green (≥ 4.5:1 contrast with white).
const whatsappGreen = Color(0xFF1F7A4C); // palette-exempt: WhatsApp brand (harmonized)

/// Display style for [WhatsAppShareAction].
enum WhatsAppShareVariant { labeled, icon }

/// Reusable 1-tap WhatsApp share button with >= 48x48dp hit area and explicit
/// Arabic/English accessibility semantics.
///
/// Always invokes `openUrl(whatsappShareUri(...).toString())` directly so both
/// mobile and desktop web open WhatsApp immediately instead of falling back to
/// clipboard copy.
class WhatsAppShareAction extends StatelessWidget {
  final String title;
  final String path;
  final String? text;
  final String Function()? textBuilder;
  final String? parishName;
  final bool? english;
  final bool onEspresso;
  final WhatsAppShareVariant variant;
  final VoidCallback? onPressed;

  const WhatsAppShareAction({
    super.key,
    required this.title,
    required this.path,
    this.text,
    this.textBuilder,
    this.parishName,
    this.english,
    this.onEspresso = false,
    this.variant = WhatsAppShareVariant.labeled,
    this.onPressed,
  });

  const WhatsAppShareAction.icon({
    super.key,
    required this.title,
    required this.path,
    this.text,
    this.textBuilder,
    this.parishName,
    this.english,
    this.onEspresso = false,
    this.onPressed,
  }) : variant = WhatsAppShareVariant.icon;

  String _semanticLabel(BuildContext context) {
    final action = context.tr('shareWhatsapp');
    final target = title.trim();
    return target.isEmpty ? action : '$action — $target';
  }

  void _launch(BuildContext context) {
    if (onPressed != null) {
      onPressed!();
      return;
    }
    final isEnglish = english ?? !context.isAr;
    final payload = textBuilder != null ? textBuilder!() : text;
    openUrl(
      whatsappShareUri(
        title: title,
        path: path,
        text: payload,
        parishName: parishName,
        english: isEnglish,
      ).toString(),
    );
  }

  Widget _brandBadge({double size = 24, double iconSize = 14}) => ExcludeSemantics(
        child: SizedBox(
          width: size,
          height: size,
          child: DecoratedBox(
            decoration: const BoxDecoration(color: whatsappGreen, shape: BoxShape.circle),
            child: Center(
              child: Icon(
                Icons.chat_rounded,
                size: iconSize,
                color: Colors.white, // palette-exempt: white icon on darkened WhatsApp brand badge
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final semantic = _semanticLabel(context);
    if (variant == WhatsAppShareVariant.icon) {
      return IconButton(
        tooltip: semantic,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        onPressed: () => _launch(context),
        icon: Semantics(
          label: semantic,
          child: _brandBadge(size: 28, iconSize: 16),
        ),
      );
    }

    final pal = context.pal;
    final poster = pal.poster;
    final bg = onEspresso ? espressoTintSurface(pal, 0.16) : pal.surface;
    final fg = onEspresso ? poster.espressoInk : pal.ink;
    final borderColor = onEspresso
        ? espressoGoldInk(pal).withValues(alpha: 0.65)
        : whatsappGreen.withValues(alpha: 0.55);

    return OutlinedButton.icon(
      onPressed: () => _launch(context),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: bg,
        foregroundColor: fg,
        side: BorderSide(color: borderColor, width: 1.2),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13),
      ),
      icon: _brandBadge(),
      label: Semantics(
        label: semantic,
        child: ExcludeSemantics(child: Text(context.tr('shareWhatsapp'))),
      ),
    );
  }
}
