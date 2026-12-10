import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/error_reporting.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';

/// Shared recovery view for failed Firestore streams across `/admin` screens.
///
/// Lives in the deferred `/admin` chunk (Golden Rule 12), formats errors with
/// [formatAdminError], reports each distinct stream error once through
/// [ErrorReporting.capture] without PII (Golden Rule 10), and exposes a
/// 48x48+ logical pixel retry button in both Arabic RTL and English LTR.
class AdminStreamErrorView extends StatefulWidget {
  final Object error;
  final StackTrace? stackTrace;
  final String section;
  final String? source;
  final VoidCallback onRetry;

  /// Compact card mode for inline admin widgets such as [AssistantSwitches].
  final bool compact;
  final Key? cardKey;
  final Key? retryButtonKey;
  final EdgeInsetsGeometry? margin;

  const AdminStreamErrorView({
    super.key,
    required this.error,
    this.stackTrace,
    required this.section,
    this.source,
    required this.onRetry,
    this.compact = false,
    this.cardKey,
    this.retryButtonKey,
    this.margin,
  });

  @override
  State<AdminStreamErrorView> createState() => _AdminStreamErrorViewState();
}

class _AdminStreamErrorViewState extends State<AdminStreamErrorView> {
  Object? _lastReportedError;
  String? _lastReportedSection;
  String? _lastReportedSource;

  @override
  void initState() {
    super.initState();
    _reportIfNeeded();
  }

  @override
  void didUpdateWidget(covariant AdminStreamErrorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reportIfNeeded();
  }

  void _reportIfNeeded() {
    if (identical(widget.error, _lastReportedError) &&
        widget.section == _lastReportedSection &&
        widget.source == _lastReportedSource) {
      return;
    }
    _lastReportedError = widget.error;
    _lastReportedSection = widget.section;
    _lastReportedSource = widget.source;
    ErrorReporting.capture(
      widget.error,
      widget.stackTrace,
      section: widget.section,
      source: widget.source,
    );
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    final pal = context.pal;
    final detail = formatAdminError(widget.error, isAr: context.isAr);

    if (widget.compact) {
      return Card(
        key: widget.cardKey ?? const Key('adminStreamErrorView'),
        color: pal.surface,
        margin: widget.margin ?? const EdgeInsets.fromLTRB(12, 12, 12, 0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: pal.hairline),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: pal.alertGround,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.error_outline, color: pal.alert, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr('adminStreamLoadErrorTitle'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: pal.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          detail,
                          style: TextStyle(
                            fontSize: 13,
                            color: pal.alert,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.icon(
                  key: widget.retryButtonKey ?? const Key('adminStreamErrorRetry'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: pal.primary,
                    foregroundColor: pal.onPrimary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: widget.onRetry,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(context.tr('retry')),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            key: widget.cardKey ?? const Key('adminStreamErrorView'),
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: pal.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: pal.hairline),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: pal.alertGround,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(Icons.error_outline, color: pal.alert, size: 30),
                ),
                const SizedBox(height: 16),
                Text(
                  context.tr('adminStreamLoadErrorTitle'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: pal.ink,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  context.tr('adminStreamLoadErrorSubtitle'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: pal.muted,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: pal.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: pal.hairline),
                  ),
                  child: Text(
                    detail,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: pal.muted,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  key: widget.retryButtonKey ?? const Key('adminStreamErrorRetry'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(140, 48),
                    backgroundColor: pal.primary,
                    foregroundColor: pal.onPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: widget.onRetry,
                  icon: const Icon(Icons.refresh, size: 20),
                  label: Text(context.tr('retry')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
