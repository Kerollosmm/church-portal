import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/admin_repository.dart';
import '../../domain/features.dart';
import '../../domain/revisions.dart';
import 'admin_strings.dart';
import 'admin_validators.dart';
import 'confirm_named.dart';
import 'features_doc_shell.dart';
import 'save_diff.dart';
import 'screen_header.dart';
import 'state_switch.dart';
import 'unsaved_bar.dart';
import 'unsaved_guard.dart';

/// Top announcement banner screen (`settings/features` banner keys only).
class BannerScreen extends StatelessWidget {
  final AdminBackend repo;
  final bool isOwner;

  const BannerScreen({
    super.key,
    required this.repo,
    this.isOwner = true,
  });

  @override
  Widget build(BuildContext context) {
    return FeaturesDocShell<BannerEditorState>(
      repo: repo,
      allowedKeys: bannerFeatureRevisionKeys,
      isOwner: isOwner,
      builder: (
        context, {
        required editorKey,
        required initial,
        required exists,
        required updatedAt,
        required updatedBy,
        required canRevert,
        required reverting,
        required onRevert,
        required onSave,
      }) =>
          BannerEditor(
        key: editorKey,
        initial: initial,
        exists: exists,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        canRevert: canRevert,
        reverting: reverting,
        onRevert: onRevert,
        onSave: onSave,
      ),
    );
  }
}

/// Focused form editing `bannerEnabled`, `bannerAr`, `bannerEn`, and `bannerLink`.
class BannerEditor extends StatefulWidget {
  final FeatureSettings initial;
  final bool exists;
  final DateTime? updatedAt;
  final String updatedBy;
  final Future<void> Function(FeatureSettings) onSave;
  final bool canRevert;
  final bool reverting;
  final VoidCallback? onRevert;

  const BannerEditor({
    super.key,
    required this.initial,
    required this.onSave,
    this.exists = true,
    this.updatedAt,
    this.updatedBy = '',
    this.canRevert = false,
    this.reverting = false,
    this.onRevert,
  });

  @override
  State<BannerEditor> createState() => BannerEditorState();
}

class BannerEditorState extends State<BannerEditor> implements FeaturesDomainEditorState {
  late FeatureSettings _f = widget.initial;
  late FeatureSettings _savedBaseline = widget.initial;
  late final TextEditingController _bannerAr = TextEditingController(text: _f.bannerAr);
  late final TextEditingController _bannerEn = TextEditingController(text: _f.bannerEn);
  late final TextEditingController _bannerLink = TextEditingController(text: _f.bannerLink);
  final _formKey = GlobalKey<FormState>();
  bool _dirty = false;
  bool _saving = false;
  bool _pendingReset = false;

  @override
  bool get dirty => _dirty;

  @override
  bool get saving => _saving;

  @override
  void dispose() {
    _bannerAr.dispose();
    _bannerEn.dispose();
    _bannerLink.dispose();
    super.dispose();
  }

  FeatureSettings _collectFrom(FeatureSettings base) {
    final baseEn = base.englishEnabled ? null : _savedBaseline;
    return base.copyWith(
      bannerAr: _bannerAr.text.trim(),
      bannerEn: baseEn != null ? baseEn.bannerEn : _bannerEn.text.trim(),
      bannerLink: _bannerLink.text.trim(),
    );
  }

  @override
  FeatureSettings collect() => _collectFrom(_f);

  bool _computeDirty(FeatureSettings current) =>
      !sameValue(_collectFrom(current).toMap(), _savedBaseline.toMap());

  void _set(FeatureSettings next) => setState(() {
        _f = next;
        _dirty = _computeDirty(next);
      });

  void _onTextChanged(String _) {
    final nextDirty = _computeDirty(_f);
    if (nextDirty != _dirty) {
      setState(() => _dirty = nextDirty);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;
    final collected = collect();
    final diff = buildFeaturesSaveDiffRows(
      _savedBaseline,
      collected,
      isAr: context.isAr,
      tr: context.tr,
    );
    if (diff.isNotEmpty) {
      final confirmed = await confirmSaveDiff(context, diff);
      if (!confirmed || !mounted) return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final ok = context.tr('saved');
    final failed = context.tr('saveFailed', {'e': '{e}'});
    final isAr = context.isAr;
    setState(() => _saving = true);
    try {
      await widget.onSave(collected);
      messenger.showSnackBar(SnackBar(content: Text(ok)));
      if (mounted) {
        setState(() {
          _f = collected;
          _savedBaseline = collected;
          _dirty = false;
        });
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(failed.replaceAll('{e}', formatAdminError(e, isAr: isAr)))));
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        if (_pendingReset) {
          _pendingReset = false;
          _resetForm();
        }
      }
    }
  }

  void _resetForm() {
    if (_saving) {
      _pendingReset = true;
      return;
    }
    setState(() {
      _f = _savedBaseline;
      _bannerAr.text = _savedBaseline.bannerAr;
      _bannerEn.text = _savedBaseline.bannerEn;
      _bannerLink.text = _savedBaseline.bannerLink;
      _dirty = false;
    });
  }

  Future<void> _cancelEdits() async {
    final discard = await confirmDiscardChanges(context);
    if (!discard || !mounted) return;
    _resetForm();
  }

  @override
  Widget build(BuildContext context) {
    registerAdminStrings();
    return UnsavedGuard(
      dirty: _dirty,
      handlePop: false,
      onBrowserBackDiscard: _resetForm,
      child: Scaffold(
        backgroundColor: context.pal.background,
        bottomNavigationBar: UnsavedBar(
          dirty: _dirty,
          saving: _saving || widget.reverting,
          saveKey: const Key('features-save'),
          onSave: _save,
          onCancel: _cancelEdits,
        ),
        body: Form(
          key: _formKey,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                children: [
                  AdminScreenHeader(
                    title: context.tr('topBannerTitle'),
                    help: context.tr('help_banner'),
                    padding: const EdgeInsets.only(bottom: 12),
                  ),
                  if (widget.updatedAt != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        context.tr('updatedBy', {'t': ltrIsolate(fmtDateTime(widget.updatedAt!)), 'u': ltrIsolate(widget.updatedBy)}),
                        style: TextStyle(color: context.pal.muted, fontSize: 12),
                      ),
                    ),
                  if (widget.canRevert && widget.onRevert != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('editor-revert-last-save'),
                            onPressed: (_saving || widget.reverting) ? null : widget.onRevert,
                            icon: widget.reverting
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.settings_backup_restore_rounded),
                            label: Text(context.tr(widget.reverting ? 'reverting' : 'revertLastSave')),
                          ),
                        ],
                      ),
                    ),
                  Card(
                    margin: const EdgeInsets.only(bottom: 14),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            Icon(Icons.announcement_outlined, color: context.pal.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                context.tr('announcementBanner'),
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  color: context.pal.primary,
                                ),
                              ),
                            ),
                          ]),
                          const SizedBox(height: 8),
                          AdminStateSwitch(
                            key: const ValueKey('features-bannerEnabled'),
                            contentPadding: const EdgeInsetsDirectional.only(start: 4),
                            title: Text(context.tr('showBanner')),
                            value: _f.bannerEnabled,
                            onLabel: context.tr('switch_visible'),
                            offLabel: context.tr('switch_hidden'),
                            onChanged: (v) => _set(_f.copyWith(bannerEnabled: v)),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: TextFormField(
                              key: const ValueKey('features-bannerAr'),
                              controller: _bannerAr,
                              onChanged: _onTextChanged,
                              autovalidateMode: AutovalidateMode.onUserInteraction,
                              validator: (v) => (v ?? '').trim().length > 500 ? context.tr('tooLong') : null,
                              decoration: InputDecoration(labelText: context.tr('bannerAr')),
                            ),
                          ),
                          if (_f.englishEnabled)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: TextFormField(
                                key: const ValueKey('features-bannerEn'),
                                controller: _bannerEn,
                                onChanged: _onTextChanged,
                                textDirection: TextDirection.ltr,
                                autovalidateMode: AutovalidateMode.onUserInteraction,
                                validator: (v) => (v ?? '').trim().length > 500 ? context.tr('tooLong') : null,
                                decoration: InputDecoration(labelText: context.tr('bannerEn')),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: TextFormField(
                              key: const ValueKey('features-bannerLink'),
                              controller: _bannerLink,
                              onChanged: _onTextChanged,
                              textDirection: TextDirection.ltr,
                              autovalidateMode: AutovalidateMode.onUserInteraction,
                              validator: (v) {
                                final s = (v ?? '').trim();
                                if (s.length > 500) return context.tr('tooLong');
                                if (s.isNotEmpty && !isValidUrl(s, allowPath: true)) return context.tr('invalidUrl');
                                return null;
                              },
                              decoration: InputDecoration(
                                labelText: context.tr('bannerLink'),
                                hintText: '/mass-schedule  /  https://…',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
