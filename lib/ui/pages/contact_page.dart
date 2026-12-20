import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/services.dart' show TextInput;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/launch.dart';
import '../../core/theme.dart';
import '../../data/content_repository.dart';
import '../../data/error_reporting.dart';
import '../../domain/assistant_notices.dart';
import '../../domain/booking_policy.dart';
import '../../domain/cairo_time.dart';
import '../../domain/coptic_feasts.dart' show copticMultiDayFastOn;
import '../../domain/error_privacy.dart';
import '../../domain/features.dart';
import '../../domain/liturgical_guidance.dart';
import '../../domain/models.dart';
import '../../domain/rules.dart';
import '../../domain/schedule.dart' show activeSeasonsAt, seasonsScheduleStateKey;
import '../../domain/time_format.dart';
import '../../state/contact_providers.dart';
import '../../state/providers.dart';
import '../widgets/cards.dart';
import '../widgets/common.dart';
import '../widgets/deferred_date_localizations.dart';
import '../widgets/highlight_target.dart';
import '../widgets/map_embed.dart';
import 'home_page.dart' show PhoneRow;

/// Shared across visits to the page within a session.
var _rateLimiter = ContactRateLimiter();

@visibleForTesting
void resetContactRateLimiterForTest({
  Duration minInterval = const Duration(seconds: 60),
  int maxPerWindow = 3,
}) =>
    _rateLimiter = ContactRateLimiter(minInterval: minInterval, maxPerWindow: maxPerWindow);

/// Mirrors `Icons.schedule_send_rounded` in RTL layouts (ADR-208).
const IconData _kScheduleSendRtlIcon = IconData(0xf012c, fontFamily: 'MaterialIcons', matchTextDirection: true);

class ContactPage extends ConsumerWidget {
  final String? highlightId;
  final String? initialCategory;
  final String? initialSubtype;
  const ContactPage({super.key, this.highlightId, this.initialCategory, this.initialSubtype});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final f = ref.watch(featuresProvider);
    final showInfo = f.enabled(Sections.contactInfo);
    final showSocial = f.enabled(Sections.socials);
    final showForm = f.enabled(Sections.contactForm);
    return DeferredDateLocalizationsScope(
      child: PageBody(
      eager: (highlightId ?? '').isNotEmpty,
      header: CustomizablePageHeader(
          pageKey: CustomizablePages.contact,
          title: context.tr('contact'), subtitle: context.tr('dir_contact'), icon: Icons.call_rounded),
      children: [
        const PageIntro(pageKey: CustomizablePages.contact),
        AsyncSection<ChurchSettings>(
          provider: settingsProvider,
          retry: settingsProvider,
          loading: const SkeletonList(count: 2, itemHeight: 220),
          builder: (context, s) {
            final hasInfo = showInfo || showSocial;
            final info = HighlightTarget(
              highlighted: highlightId == 'contact',
              child: _InfoColumn(s: s, showInfo: showInfo, showSocial: showSocial),
            );
            final form = ContactForm(
              initialCategory: initialCategory,
              initialSubtype: initialSubtype,
            );
            final Widget top;
            if (hasInfo && showForm) {
              top = wide
                  ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: info),
                      const SizedBox(width: 16),
                      Expanded(child: form),
                    ])
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [info, const SizedBox(height: 16), form]);
            } else {
              top = hasInfo ? info : (showForm ? form : const SizedBox.shrink());
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              top,
              if (showInfo) ...[
                SectionTitle(context.tr('location'), icon: Icons.location_on_rounded),
                ChurchMap(settings: s, height: 380),
              ],
            ]);
          },
        ),
      ],
    ),
    );
  }
}

class _InfoColumn extends StatelessWidget {
  final ChurchSettings s;
  final bool showInfo, showSocial;
  const _InfoColumn({required this.s, this.showInfo = true, this.showSocial = true});

  bool get _hasSocials =>
      [s.whatsappChannel, s.whatsapp, s.facebook, s.youtube, s.instagram].any((u) => u.isNotEmpty);

  bool get _hasDestination {
    if (s.mapsQuery.trim().isNotEmpty) return true;
    if (s.lat != null && s.lng != null) return true;
    return s.addressAr.trim().isNotEmpty;
  }

  Widget? _buildAddressActions(BuildContext context, String address) {
    final hasDirections = _hasDestination;
    final hasAddress = address.isNotEmpty;
    if (!hasDirections && !hasAddress) return null;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (hasDirections) ...[
          FilledButton.icon(
            key: const Key('addressDirectionsBtn'),
            onPressed: () => openUrl(mapsDirectionsUrl(s)),
            icon: const Icon(Icons.directions),
            label: Text(context.tr('directions')),
          ),
          OutlinedButton.icon(
            key: const Key('addressOpenMapsBtn'),
            onPressed: () => openUrl(mapsSearchUrl(s)),
            icon: const Icon(Icons.location_on_outlined),
            label: Text(context.tr('openInMaps')),
          ),
        ],
        if (hasAddress)
          OutlinedButton.icon(
            key: const Key('addressCopyBtn'),
            style: OutlinedButton.styleFrom(
              backgroundColor: context.pal.surfaceAlt,
              foregroundColor: context.pal.ink,
              side: BorderSide(color: context.pal.hairline),
            ),
            onPressed: () => copyTextWithFeedback(
              context,
              text: address,
              copiedMessage: context.tr('copied'),
              copyFailedMessage: context.tr('addressCopyFailed', {'a': address}),
            ),
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(context.tr('copyAddress')),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final address = context.pick(s.addressAr, s.addressEn).trim();
    final addressActions = _buildAddressActions(context, address);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showInfo && s.phones.isNotEmpty) ...[
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('phones'),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: context.pal.primary)),
            const SizedBox(height: 6),
            for (final p in s.phones) PhoneRow(phone: p),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      ],
      if (showSocial && _hasSocials) ...[
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('social'),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: context.pal.primary)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (s.whatsappChannel.isNotEmpty)
                ActionChipButton(
                    icon: Icons.campaign_rounded,
                    label: context.tr('whatsappChannel'),
                    color: whatsappGreen,
                    onTap: () => openUrl(s.whatsappChannel)),
              if (s.whatsapp.isNotEmpty)
                ActionChipButton(
                    icon: Icons.chat_rounded,
                    label: context.tr('whatsapp'),
                    color: whatsappGreen,
                    onTap: () => openWhatsApp(s.whatsapp)),
              if (s.facebook.isNotEmpty)
                ActionChipButton(
                    icon: Icons.facebook, label: context.tr('facebook'), color: facebookBlue, onTap: () => openUrl(s.facebook)),
              if (s.youtube.isNotEmpty)
                ActionChipButton(
                    icon: Icons.live_tv_rounded,
                    label: context.tr('youtube'),
                    color: youtubeRed,
                    onTap: () => openUrl(s.youtube)),
              if (s.instagram.isNotEmpty)
                ActionChipButton(
                    icon: Icons.photo_camera_rounded,
                    label: context.tr('instagram'),
                    color: instagramPink,
                    onTap: () => openUrl(s.instagram)),
            ]),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      ],
      if (showInfo)
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('address'),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: context.pal.primary)),
            const SizedBox(height: 6),
            IconLine(Icons.location_on_outlined, address,
                style: const TextStyle(fontWeight: FontWeight.w700, height: 1.5)),
            const SizedBox(height: 10),
            Text(context.tr('transport'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            IconLine(Icons.directions_bus_outlined, context.pick(s.transportAr, s.transportEn)),
            if (addressActions != null) ...[
              const SizedBox(height: 12),
              addressActions,
            ],
          ]),
        ),
      ),
    ]);
  }
}

/// Whether [error] indicates a Firestore permission denial (rules rejection or
/// `meta/contact_rate` cooldown).
bool _isPermissionDeniedError(Object error) {
  if (error is FirebaseException && error.code == 'permission-denied') return true;
  return '$error'.contains('permission-denied');
}

/// Public contact form (no login). Validated client-side with the same
/// limits enforced by firestore.rules, plus a client-side rate limit.
class ContactForm extends ConsumerStatefulWidget {
  final String? initialCategory;
  final String? initialSubtype;
  const ContactForm({super.key, this.initialCategory, this.initialSubtype});

  @override
  ConsumerState<ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends ConsumerState<ContactForm> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _message = TextEditingController();
  final _honeypot = TextEditingController();
  final _nameFocus = FocusNode();
  final _phoneFocus = FocusNode();
  final _emailFocus = FocusNode();
  final _messageFocus = FocusNode();
  final _subtypeFocus = FocusNode();
  final _dateFocus = FocusNode();
  final _timeFocus = FocusNode();
  final _deceasedNameFocus = FocusNode();
  final _consentFocus = FocusNode();
  final _honeypotFocus = FocusNode(skipTraversal: true, canRequestFocus: false);
  final _date = TextEditingController();
  final _time = TextEditingController();
  final _deceasedName = TextEditingController();
  final _subtypeKey = GlobalKey();
  final _dateKey = GlobalKey();
  final _timeKey = GlobalKey();
  final _deceasedNameKey = GlobalKey();
  final _nameKey = GlobalKey();
  final _phoneKey = GlobalKey();
  final _emailKey = GlobalKey();
  final _messageKey = GlobalKey();
  final _consentKey = GlobalKey();
  final _statusBannerKey = GlobalKey();
  Map<ContactField, ContactError> _errors = const {};

  /// Chosen category slot (ADR-028); null = the first visible one.
  String? _slot;
  int _resetCount = 0;
  bool _anonymous = false;
  String _bookingType = '';
  bool _sending = false;
  bool _consented = false;
  LocalizedMessage? _status;
  ContactSubmissionSummary? _statusSummary;
  _ContactStatusTone _statusTone = _ContactStatusTone.error;
  ContactDraft? _queuedDraftBaseline;
  int _formRevision = 0;
  int? _queuedRevision;
  bool _suppressRevisionBump = false;
  late final Map<TextEditingController, String> _lastControllerText;
  late final Map<TextEditingController, VoidCallback> _controllerListeners;
  Timer? _retryTimer;
  Completer<void>? _retryDelayCompleter;

  static const _throttleRetryDelay = Duration(seconds: 11);

  void _bumpRevision() {
    if (!_suppressRevisionBump) {
      _formRevision++;
    }
  }

  void _onControllerChanged(TextEditingController c) {
    final text = c.text;
    if (_lastControllerText[c] == text) return;
    _lastControllerText[c] = text;
    _bumpRevision();
  }

  void _runWithoutRevisionBump(void Function() fn) {
    final prev = _suppressRevisionBump;
    _suppressRevisionBump = true;
    try {
      fn();
    } finally {
      _suppressRevisionBump = prev;
    }
  }

  void _applyInitialSelection() {
    final initCat = widget.initialCategory?.trim();
    final initSub = widget.initialSubtype?.trim();
    if (initCat != null && initCat.isNotEmpty) _slot = initCat;
    if (initSub != null && initSub.isNotEmpty) _bookingType = initSub;
  }

  @override
  void initState() {
    super.initState();
    final tracked = [_name, _phone, _email, _message, _date, _time, _deceasedName];
    _lastControllerText = {for (final c in tracked) c: c.text};
    _controllerListeners = {
      for (final c in tracked) c: () => _onControllerChanged(c),
    };
    for (final entry in _controllerListeners.entries) {
      entry.key.addListener(entry.value);
    }
    _nameFocus.addListener(_onNameFocusChange);
    _phoneFocus.addListener(_onPhoneFocusChange);
    _emailFocus.addListener(_onEmailFocusChange);
    _messageFocus.addListener(_onMessageFocusChange);
    final queue = ref.read(contactQueueProvider);
    if (queue.draft != null) {
      _runWithoutRevisionBump(() => _restoreDraft(queue.draft!));
      _queuedDraftBaseline = queue.draft;
      _queuedRevision = _formRevision;
    } else {
      _applyInitialSelection();
    }
    if (queue.phase == ContactQueuePhase.failed) {
      unawaited(ref.read(contactQueueProvider.notifier).acknowledgeFailedNotice());
    }
  }

  @override
  void didUpdateWidget(covariant ContactForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final queryChanged = widget.initialCategory != oldWidget.initialCategory ||
        widget.initialSubtype != oldWidget.initialSubtype;
    if (queryChanged && !ref.read(contactQueueProvider).hasPendingWrites) {
      _runWithoutRevisionBump(() {
        _slot = widget.initialCategory?.trim();
        if (_slot != null && _slot!.isEmpty) _slot = null;
        _bookingType = widget.initialSubtype?.trim() ?? '';
        _resetCount++;
        _errors = const {};
      });
    }
  }

  void _restoreDraft(ContactDraft draft) {
    final base = _queuedDraftBaseline;
    bool canRestoreText(String current, String baseVal) =>
        base != null ? current == baseVal : current.isEmpty;

    if (canRestoreText(_name.text, base?.name ?? '')) _name.text = draft.name;
    if (canRestoreText(_phone.text, base?.phone ?? '')) _phone.text = draft.phone;
    if (canRestoreText(_email.text, base?.email ?? '')) _email.text = draft.email;
    if (canRestoreText(_message.text, base?.message ?? '')) _message.text = draft.message;
    if (canRestoreText(_date.text, base?.preferredDate ?? '')) _date.text = draft.preferredDate;
    if (canRestoreText(_time.text, base?.preferredTime ?? '')) _time.text = draft.preferredTime;
    if (canRestoreText(_deceasedName.text, base?.deceasedName ?? '')) _deceasedName.text = draft.deceasedName;

    var slotChanged = false;
    if (base != null ? _slot == base.slot : _slot == null) {
      if (_slot != draft.slot) {
        _slot = draft.slot;
        slotChanged = true;
      }
    }
    if (base != null ? _bookingType == base.bookingType : _bookingType.isEmpty) {
      _bookingType = draft.bookingType;
    }
    if (base != null ? _anonymous == base.anonymous : !_anonymous) {
      _anonymous = draft.anonymous;
    }
    if (base != null ? _consented == base.consented : !_consented) {
      _consented = draft.consented;
    }
    if (slotChanged || base == null) {
      _resetCount++;
    }
  }

  ContactDraft _collectDraft({String? bookingType}) => ContactDraft(
        name: _name.text,
        phone: _phone.text,
        email: _email.text,
        message: _message.text,
        preferredDate: _date.text,
        preferredTime: _time.text,
        deceasedName: _deceasedName.text,
        slot: _slot,
        bookingType: bookingType ?? _bookingType,
        anonymous: _anonymous,
        consented: _consented,
      );

  @override
  void dispose() {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_retryDelayCompleter != null && !_retryDelayCompleter!.isCompleted) {
      _retryDelayCompleter!.complete();
    }
    _retryDelayCompleter = null;
    for (final entry in _controllerListeners.entries) {
      entry.key.removeListener(entry.value);
    }
    _nameFocus.removeListener(_onNameFocusChange);
    _phoneFocus.removeListener(_onPhoneFocusChange);
    _emailFocus.removeListener(_onEmailFocusChange);
    _messageFocus.removeListener(_onMessageFocusChange);
    for (final c in [_name, _phone, _email, _message, _honeypot, _date, _time, _deceasedName]) {
      c.dispose();
    }
    for (final f in [
      _nameFocus,
      _phoneFocus,
      _emailFocus,
      _messageFocus,
      _subtypeFocus,
      _dateFocus,
      _timeFocus,
      _deceasedNameFocus,
      _consentFocus,
      _honeypotFocus,
    ]) {
      f.dispose();
    }
    super.dispose();
  }

  void _setRetryStatus(int seconds) {
    if (!mounted) return;
    setState(() {
      _status = LocalizedMessage('contactRetryingIn', numericArgs: {'t': seconds});
      _statusSummary = null;
      _statusTone = _ContactStatusTone.retrying;
    });
  }

  Future<bool> _waitForThrottleRetry() async {
    if (!mounted) return false;
    var remaining = _throttleRetryDelay.inSeconds;
    _setRetryStatus(remaining);
    _scrollToStatusBanner();
    final completer = Completer<void>();
    _retryDelayCompleter = completer;
    _retryTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      remaining--;
      if (!mounted || remaining <= 0) {
        timer.cancel();
        _retryTimer = null;
        if (!completer.isCompleted) completer.complete();
        return;
      }
      _setRetryStatus(remaining);
    });
    await completer.future;
    if (identical(_retryDelayCompleter, completer)) {
      _retryDelayCompleter = null;
    }
    return mounted;
  }

  void _clearFieldErrors(List<ContactField> fields) {
    if (!fields.any(_errors.containsKey)) return;
    setState(() {
      final next = Map.of(_errors);
      for (final f in fields) {
        next.remove(f);
      }
      _errors = next;
    });
  }

  void _setFieldError(ContactField field, ContactError? error) {
    if (_errors[field] == error) return;
    setState(() {
      final next = Map.of(_errors);
      if (error == null) {
        next.remove(field);
      } else {
        next[field] = error;
      }
      _errors = next;
    });
  }

  List<Season> _readActiveSeasons() {
    final now = ref.read(nowProvider).value ?? DateTime.now();
    final seasons = ref.read(seasonsProvider).value ?? const <Season>[];
    return activeSeasonsAt(seasons, now);
  }

  bool _readEffectiveWeddingOff() => isWeddingBookingEffectivelyOff(
        weddingBookingOff: ref.read(featuresProvider).weddingBookingOff,
        seasons: ref.read(seasonsProvider).value ?? const <Season>[],
        now: ref.read(nowProvider).value ?? DateTime.now(),
      );

  ContactCategory? _currentCategory() => _category(
        _contactSettings(ref.read(contactSettingsProvider).value, _readEffectiveWeddingOff()),
      );

  /// Auto-selects the sole remaining booking subtype (e.g. condolence during
  /// fasts when `weddingBookingOff` hides weddings) without overriding manual
  /// selections or restored queued drafts.
  String _effectiveBookingType(ContactCategory? cat) {
    if (cat == null || !cat.isBooking) return '';
    if (cat.subtype(_bookingType) != null) return _bookingType;
    if (cat.subtypes.length == 1) return cat.subtypes.single.key;
    return '';
  }

  void _onNameFocusChange() => _onFieldBlur(_nameFocus, ContactField.name);
  void _onPhoneFocusChange() => _onFieldBlur(_phoneFocus, ContactField.phone);
  void _onEmailFocusChange() => _onFieldBlur(_emailFocus, ContactField.email);
  void _onMessageFocusChange() => _onFieldBlur(_messageFocus, ContactField.message);

  void _onFieldBlur(FocusNode node, ContactField field) {
    if (!mounted || node.hasFocus || _sending) return;
    final cat = _currentCategory();
    final anonymous = _anonymous && (cat?.allowsAnonymous ?? false);
    if (anonymous && field != ContactField.message) return;
    final booking = cat?.isBooking ?? false;
    final error = switch (field) {
      ContactField.name => validateContactName(_name.text),
      ContactField.phone => validateContactPhone(_phone.text, required: booking),
      ContactField.email => validateContactEmail(_email.text),
      ContactField.message => validateContactMessage(_message.text),
      _ => null,
    };
    _setFieldError(field, error);
  }

  ContactField? _firstErrorField(Map<ContactField, ContactError> errors) {
    const order = [
      ContactField.subtype,
      ContactField.date,
      ContactField.time,
      ContactField.deceasedName,
      ContactField.name,
      ContactField.phone,
      ContactField.contact,
      ContactField.email,
      ContactField.message,
      ContactField.consent,
    ];
    for (final field in order) {
      if (errors.containsKey(field)) return field;
    }
    return null;
  }

  GlobalKey _keyForField(ContactField field) => switch (field) {
        ContactField.subtype => _subtypeKey,
        ContactField.date => _dateKey,
        ContactField.time => _timeKey,
        ContactField.deceasedName => _deceasedNameKey,
        ContactField.name => _nameKey,
        ContactField.phone || ContactField.contact => _phoneKey,
        ContactField.email => _emailKey,
        ContactField.message => _messageKey,
        ContactField.consent => _consentKey,
      };

  FocusNode _focusForField(ContactField field) => switch (field) {
        ContactField.subtype => _subtypeFocus,
        ContactField.date => _dateFocus,
        ContactField.time => _timeFocus,
        ContactField.deceasedName => _deceasedNameFocus,
        ContactField.name => _nameFocus,
        ContactField.phone || ContactField.contact => _phoneFocus,
        ContactField.email => _emailFocus,
        ContactField.message => _messageFocus,
        ContactField.consent => _consentFocus,
      };

  void _scrollToFirstError(Map<ContactField, ContactError> errors) {
    final first = _firstErrorField(errors);
    if (first == null) return;
    final targetKey = _keyForField(first);
    final focusNode = _focusForField(first);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      focusNode.requestFocus();
      final targetCtx = targetKey.currentContext;
      if (targetCtx == null) return;
      final duration = MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 250);
      Scrollable.ensureVisible(
        targetCtx,
        duration: duration,
        curve: Curves.easeOutCubic,
        alignment: 0.15,
      );
    });
  }

  void _scrollToStatusBanner() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final targetCtx = _statusBannerKey.currentContext;
      if (targetCtx == null) return;
      final duration = MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 250);
      Scrollable.ensureVisible(
        targetCtx,
        duration: duration,
        curve: Curves.easeOutCubic,
        alignment: 0.5,
      );
    });
  }

  String? _err(ContactField f) {
    final e = _errors[f];
    if (e == null) return null;
    if (e == ContactError.weddingDateForbidden) {
      final parsed = DateTime.tryParse(_date.text.trim());
      final fast = parsed == null ? null : weddingBlockedFastOn(parsed, activeSeasons: _readActiveSeasons());
      if (fast != null) {
        return context.tr('errWeddingDateForbidden', {'reason': context.pick(fast.ar, fast.en)});
      }
      return context.tr('errWeddingDateForbiddenGeneric');
    }
    return context.tr(switch (e) {
      ContactError.nameEmpty => 'errNameEmpty',
      ContactError.nameTooShort => 'errNameTooShort',
      ContactError.nameTooLong => 'errNameTooLong',
      ContactError.phoneInvalid => 'errPhone',
      ContactError.emailInvalid => 'errEmail',
      ContactError.phoneOrEmailRequired => 'errPhoneOrEmail',
      ContactError.messageEmpty => 'errMessageEmpty',
      ContactError.messageTooShort => 'errMessageTooShort',
      ContactError.messageTooLong => 'errMessageTooLong',
      ContactError.consentRequired => 'errConsent',
      ContactError.phoneRequired => 'errPhoneRequired',
      ContactError.subtypeRequired => 'errSubtype',
      ContactError.dateInvalid => 'errDate',
      ContactError.weddingDateForbidden => 'errWeddingDateForbiddenGeneric',
      ContactError.timeInvalid => 'errTime',
      ContactError.timeInPast => 'errTimePast',
      ContactError.deceasedNameLength => 'errDeceasedName',
    });
  }

  /// The contact types, protecting condolence visibility and hiding the
  /// wedding booking choice while a fast or season preset hides it (ADR-042).
  static ContactSettings _contactSettings(ContactSettings? stored, bool weddingOff) {
    final cfg = (stored ?? ContactSettings.defaults).withCondolenceSafety();
    return weddingOff ? cfg.withoutWedding() : cfg;
  }

  Future<void> _submit() async {
    if (_sending || ref.read(contactQueueProvider).hasPendingWrites) return; // a submission is already in flight or queued
    FocusScope.of(context).unfocus();
    final rawCfg = ref.read(contactSettingsProvider).value ?? ContactSettings.defaults;
    final clockNow = ref.read(nowProvider).value ?? DateTime.now();
    final seasons = ref.read(seasonsProvider).value ?? const <Season>[];
    final weddingOff = isWeddingBookingEffectivelyOff(
      weddingBookingOff: ref.read(featuresProvider).weddingBookingOff,
      seasons: seasons,
      now: clockNow,
    );
    final cfg = _contactSettings(rawCfg, weddingOff);
    final cat = _category(cfg);
    final effectiveBookingType = _effectiveBookingType(cat);
    final v = validateContactForm(ContactFormInput(
      name: _name.text,
      phone: _phone.text,
      email: _email.text,
      message: _message.text,
      consented: _consented,
      category: cat,
      anonymous: _anonymous,
      bookingType: effectiveBookingType,
      preferredDate: _date.text,
      preferredTime: _time.text,
      deceasedName: _deceasedName.text,
      now: clockNow,
      activeSeasons: activeSeasonsAt(seasons, clockNow),
    ));
    setState(() {
      _errors = v.errors;
      _status = null;
      _statusSummary = null;
    });
    if (!v.isValid) {
      _scrollToFirstError(v.errors);
      return;
    }
    // Bots fill hidden fields: pretend success, send nothing.
    if (_honeypot.text.isNotEmpty) {
      _done(const LocalizedMessage('sent'), _ContactStatusTone.success);
      return;
    }
    final now = DateTime.now();
    final wait = _rateLimiter.waitTime(now);
    if (wait > Duration.zero) {
      setState(() {
        _status = LocalizedMessage('rateLimited', numericArgs: {'t': wait.inSeconds + 1});
        _statusSummary = null;
        _statusTone = _ContactStatusTone.error;
      });
      _scrollToStatusBanner();
      return;
    }
    final lang = context.isAr ? 'ar' : 'en';
    final isAnonymous = _anonymous && (cat?.allowsAnonymous ?? false);
    final isBooking = cat?.isBooking ?? false;
    final submittedSummary = ContactSubmissionSummary(
      anonymous: isAnonymous,
      slot: cat?.slot ?? _slot,
      bookingType: isBooking ? effectiveBookingType : '',
      preferredDate: isBooking ? _date.text.trim() : '',
    );
    ref.read(contactQueueProvider.notifier).clearNotice();
    final draft = _collectDraft(bookingType: effectiveBookingType);
    final submittedRevision = _formRevision;
    setState(() => _sending = true);

    Future<ContactSubmitResult> sendOnce() => ref.read(contactQueueProvider.notifier).submit(
          ContactSubmissionRequest(
            payload: v.payload!,
            lang: lang,
            draft: draft,
            summary: submittedSummary,
            onSynced: () => _rateLimiter.recordSubmission(DateTime.now()),
            onRejected: () => _rateLimiter.recordSubmission(DateTime.now()),
          ),
        );

    var retriedPermissionDenied = false;
    while (true) {
      try {
        final result = await sendOnce();
        if (result.isQueuedOffline) {
          _queuedDraftBaseline = draft;
          _queuedRevision = submittedRevision;
          _done(const LocalizedMessage('contactQueuedOffline'), _ContactStatusTone.queued);
        } else {
          _done(
            const LocalizedMessage('sent'),
            _ContactStatusTone.success,
            summary: submittedSummary,
            clearForm: _formRevision == submittedRevision,
          );
        }
        return;
      } on TimeoutException {
        // Not confirmed in time. Firestore may still deliver the queued batch
        // (a resend would duplicate it) or the server throttle may reject it,
        // so never promise delivery and never invite a resend: keep the
        // visitor's text in the form so it is not lost, point them to the
        // church office, and throttle an immediate resend.
        _rateLimiter.recordSubmission(DateTime.now());
        _done(const LocalizedMessage('sendTimeoutRetry'), _ContactStatusTone.error);
        return;
      } on ContactUnavailableException {
        _done(const LocalizedMessage('contactUnavailable'), _ContactStatusTone.error);
        return;
      } catch (e, st) {
        final permDenied = _isPermissionDeniedError(e);
        if (permDenied && !retriedPermissionDenied) {
          retriedPermissionDenied = true;
          // Wait out a possible global 10 s meta/contact_rate collision while
          // keeping "Sending…", a live countdown retry notice, and the draft
          // intact, then retry once (which mints a fresh document ID inside
          // submitContact). If the retry still fails, report a clear error
          // without calling it "busy" since validation rejections also throw
          // permission-denied.
          final stillMounted = await _waitForThrottleRetry();
          if (!stillMounted) return;
          continue;
        }
        // The error only (never the form's text, ADR-034). A permission-denied
        // write can stem from a consecutive rate collision or rules validation.
        ErrorReporting.capture(
          ContactSubmitFailure.from(e),
          st,
          section: 'contact',
          source: permDenied ? 'permission-denied' : null,
        );
        _done(const LocalizedMessage('sendFailed'), _ContactStatusTone.error);
        return;
      }
    }
  }

  void _done(
    LocalizedMessage msg,
    _ContactStatusTone tone, {
    ContactSubmissionSummary? summary,
    bool clearForm = true,
  }) {
    if (!mounted) return;
    setState(() {
      _sending = false;
      _status = msg;
      _statusSummary = summary;
      _statusTone = tone;
      if (tone == _ContactStatusTone.success && clearForm) {
        _clearFormFields();
      }
    });
    _scrollToStatusBanner();
  }

  void _clearFormFields() {
    _runWithoutRevisionBump(() {
      _queuedDraftBaseline = null;
      _queuedRevision = null;
      _name.clear();
      _phone.clear();
      _email.clear();
      _message.clear();
      _honeypot.clear();
      _date.clear();
      _time.clear();
      _deceasedName.clear();
      _bookingType = '';
      _slot = null;
      _resetCount++;
      _anonymous = false;
      _consented = false; // each message needs its own consent
      TextInput.finishAutofillContext(shouldSave: true);
    });
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  DateTime _cairoTodayDate() {
    final c = CairoTime.fromInstant(ref.read(nowProvider).value ?? DateTime.now());
    return DateTime(c.year, c.month, c.day);
  }

  /// The selected category (the first visible one by default), or null when
  /// none is configured (legacy message without a category).
  ContactCategory? _category(ContactSettings cfg) {
    final list = cfg.visible;
    for (final c in list) {
      if (c.slot == _slot) return c;
    }
    return list.isEmpty ? null : list.first;
  }

  ContactCategory? _categoryForSlot(ContactSettings cfg, ContactSettings rawCfg, String? slot) {
    if (slot != null && slot.isNotEmpty) {
      return cfg.bySlot(slot) ?? rawCfg.bySlot(slot);
    }
    final list = cfg.visible;
    return list.isEmpty ? null : list.first;
  }

  String _bookingOccasionLabel(ContactCategory? cat, ContactSettings rawCfg, String? slot, String bookingType) {
    if (bookingType.isEmpty) return '';
    final sub = cat?.subtype(bookingType) ?? rawCfg.bySlot(slot)?.subtype(bookingType);
    if (sub != null) {
      final label = context.pick(sub.labelAr, sub.labelEn).trim();
      if (label.isNotEmpty) return label;
    }
    return bookingType;
  }

  String _confirmationMessage(ContactSubmissionSummary? summary, ContactSettings cfg, ContactSettings rawCfg) {
    if (summary == null) return context.tr('sent');
    if (summary.anonymous) return context.tr('sentAnonymous');
    final cat = _categoryForSlot(cfg, rawCfg, summary.slot);
    final preferredDate = summary.preferredDate.trim();
    final isBooking = (cat?.isBooking ?? false) || summary.bookingType.isNotEmpty || preferredDate.isNotEmpty;
    if (isBooking && preferredDate.isNotEmpty) {
      final dateLabel = formatLooseDate(preferredDate, arabic: context.isAr);
      final occasion = _bookingOccasionLabel(cat, rawCfg, summary.slot, summary.bookingType);
      if (occasion.isNotEmpty) {
        return context.tr('sentBooking', {'occasion': occasion, 'date': dateLabel});
      }
      return context.tr('sentBookingDateOnly', {'date': dateLabel});
    }
    return context.tr('sent');
  }

  Future<void> _pickDate() async {
    final today = _cairoTodayDate();
    final lastDate = DateTime(today.year + 2, 12, 31);
    final parsed = DateTime.tryParse(_date.text);
    final isWedding = _effectiveBookingType(_currentCategory()) == ContactSettings.weddingSubtype;
    final activeSeasons = isWedding ? _readActiveSeasons() : const <Season>[];
    final DateTime? initial;
    if (isWedding) {
      final parsedAllowed = parsed != null &&
          !parsed.isBefore(today) &&
          !parsed.isAfter(lastDate) &&
          weddingBlockedFastOn(parsed, activeSeasons: activeSeasons) == null;
      initial = parsedAllowed ? parsed : nextAllowedWeddingDate(today, lastDate, activeSeasons: activeSeasons);
      if (initial == null) return;
    } else {
      initial = parsed == null || parsed.isBefore(today) || parsed.isAfter(lastDate) ? today : parsed;
    }
    final picked = await showDatePicker(
      context: context,
      firstDate: today,
      currentDate: today,
      lastDate: lastDate,
      initialDate: initial,
      selectableDayPredicate: isWedding
          ? (day) => weddingBlockedFastOn(day, activeSeasons: activeSeasons) == null
          : null,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date.text = '${picked.year}-${_two(picked.month)}-${_two(picked.day)}';
      final next = Map.of(_errors)..remove(ContactField.date);
      if (next[ContactField.time] == ContactError.timeInPast) next.remove(ContactField.time);
      _errors = next;
    });
  }

  Future<void> _pickTime() async {
    final nowCairo = CairoTime.fromInstant(ref.read(nowProvider).value ?? DateTime.now());
    final parsedMin = parseHm(_time.text);
    final initial = parsedMin != null
        ? TimeOfDay(hour: parsedMin ~/ 60, minute: parsedMin % 60)
        : TimeOfDay(hour: nowCairo.hour, minute: nowCairo.minute);
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _time.text = '${_two(picked.hour)}:${_two(picked.minute)}';
      _errors = Map.of(_errors)..remove(ContactField.time);
    });
  }

  Widget _buildDateTimeFields(BuildContext context) {
    final dateField = KeyedSubtree(
      key: _dateKey,
      child: TextField(
        key: const Key('preferredDate'),
        controller: _date,
        focusNode: _dateFocus,
        readOnly: true,
        onTap: _pickDate,
        textDirection: _date.text.isNotEmpty ? TextDirection.ltr : null,
        decoration: InputDecoration(
          labelText: '${context.tr('preferredDate')} *',
          hintText: context.tr('preferredDateHint'),
          errorText: _err(ContactField.date),
          errorMaxLines: 3,
          suffixIcon: IconButton(
            tooltip: context.tr('pickDate'),
            icon: Icon(Icons.calendar_today_rounded, color: context.pal.goldText),
            onPressed: _pickDate,
          ),
        ),
      ),
    );
    final timeField = KeyedSubtree(
      key: _timeKey,
      child: TextField(
        key: const Key('preferredTime'),
        controller: _time,
        focusNode: _timeFocus,
        readOnly: true,
        onTap: _pickTime,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: '${context.tr('preferredTime')} *',
          hintText: 'HH:MM',
          errorText: _err(ContactField.time),
          suffixIcon: IconButton(
            tooltip: context.tr('pickTime'),
            icon: Icon(Icons.schedule_rounded, color: context.pal.goldText),
            onPressed: _pickTime,
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 300) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: dateField),
              const SizedBox(width: 8),
              Expanded(child: timeField),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [dateField, const SizedBox(height: 8), timeField],
        );
      },
    );
  }

  Widget _buildDeceasedNameField(BuildContext context) => KeyedSubtree(
        key: _deceasedNameKey,
        child: TextField(
          key: const Key('deceasedName'),
          controller: _deceasedName,
          focusNode: _deceasedNameFocus,
          maxLength: contactNameMax,
          textInputAction: TextInputAction.next,
          onChanged: (_) => _clearFieldErrors(const [ContactField.deceasedName]),
          decoration: InputDecoration(
            labelText: '${context.tr('deceasedName')} *',
            hintText: context.tr('deceasedNameHint'),
            errorText: _err(ContactField.deceasedName),
            prefixIcon: Icon(Icons.local_florist_outlined, color: context.pal.goldText),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    ref.listen<ContactQueueState>(contactQueueProvider, (prev, next) {
      if (!mounted) return;
      if (prev?.phase == ContactQueuePhase.pending && next.phase == ContactQueuePhase.sent) {
        setState(() {
          _sending = false;
          _status = const LocalizedMessage('sent');
          _statusSummary = next.summary;
          _statusTone = _ContactStatusTone.success;
          if (_queuedRevision == null || _formRevision == _queuedRevision) {
            _clearFormFields();
          } else {
            _queuedDraftBaseline = null;
            _queuedRevision = null;
          }
        });
        _scrollToStatusBanner();
      } else if (prev?.phase != ContactQueuePhase.failed && next.phase == ContactQueuePhase.failed) {
        unawaited(ref.read(contactQueueProvider.notifier).acknowledgeFailedNotice());
        setState(() {
          _sending = false;
          if (next.draft != null && (_queuedRevision == null || _formRevision == _queuedRevision)) {
            _runWithoutRevisionBump(() => _restoreDraft(next.draft!));
          }
          _queuedDraftBaseline = null;
          _queuedRevision = null;
          _status = const LocalizedMessage('contactQueuedFailed');
          _statusSummary = null;
          _statusTone = _ContactStatusTone.error;
        });
        _scrollToStatusBanner();
      }
    });

    final contactErr = _err(ContactField.contact);
    final rawCfg = ref.watch(contactSettingsProvider).value ?? ContactSettings.defaults;
    final seasons = ref.watch(seasonsProvider).value ?? const <Season>[];
    final features = ref.watch(featuresProvider);
    ref.watch(nowProvider.select((n) => seasonsScheduleStateKey(seasons, n.value ?? DateTime.now())));
    final now = ref.read(nowProvider).value ?? DateTime.now();
    final effectiveWeddingOff = isWeddingBookingEffectivelyOff(
      weddingBookingOff: features.weddingBookingOff,
      seasons: seasons,
      now: now,
    );
    final cfg = _contactSettings(rawCfg, effectiveWeddingOff);
    final String? weddingPauseNotice;
    if (effectiveWeddingOff) {
      final presetNotice = resolveSeasonPresetNotice(features, seasons, now);
      final activeFastingSeason = activeSeasonsAt(seasons, now).where((s) => isFastingSeasonKey(s.key)).firstOrNull;
      final cairoToday = CairoTime.fromInstant(now);
      final activeFast = copticMultiDayFastOn(DateTime(cairoToday.year, cairoToday.month, cairoToday.day));
      weddingPauseNotice = contactWeddingPauseNotice(
        arabic: context.isAr,
        presetNotice: presetNotice,
        activeFast: activeFast,
        activeFastingSeason: activeFastingSeason,
      );
    } else {
      weddingPauseNotice = null;
    }
    final queue = ref.watch(contactQueueProvider);
    final hasPendingWrites = queue.hasPendingWrites;
    final String? visibleStatus;
    final _ContactStatusTone visibleTone;
    if (hasPendingWrites) {
      visibleStatus = const LocalizedMessage('contactQueuedOffline').resolve(context);
      visibleTone = _ContactStatusTone.queued;
    } else if (_status == null && _statusSummary == null && queue.phase == ContactQueuePhase.failed) {
      visibleStatus = const LocalizedMessage('contactQueuedFailed').resolve(context);
      visibleTone = _ContactStatusTone.error;
    } else if (_status == null && _statusSummary == null && _errors.isEmpty && queue.phase == ContactQueuePhase.sent) {
      visibleStatus = _confirmationMessage(queue.summary, cfg, rawCfg);
      visibleTone = _ContactStatusTone.success;
    } else if (_statusSummary != null) {
      visibleStatus = _confirmationMessage(_statusSummary, cfg, rawCfg);
      visibleTone = _statusTone;
    } else {
      visibleStatus = _status?.resolve(context);
      visibleTone = _statusTone;
    }
    final cats = cfg.visible;
    final cat = _category(cfg);
    final anonymous = _anonymous && (cat?.allowsAnonymous ?? false);
    final booking = cat?.isBooking ?? false;
    final effectiveSub = _effectiveBookingType(cat);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AutofillGroup(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(context.tr('contactForm'),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: context.pal.primary)),
            if (queue.hasUnverifiedPrevious) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Container(
                  key: const Key('contactUnverifiedNotice'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: context.pal.notice,
                    border: Border.all(color: context.pal.noticeEdge),
                    borderRadius: BorderRadius.circular(kBannerRadius),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(Icons.info_outline_rounded, color: context.pal.noticeInk),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.tr('contactUnverifiedPrevious'),
                          style: TextStyle(color: context.pal.noticeInk, fontWeight: FontWeight.w600, height: 1.45),
                        ),
                      ),
                      IconButton(
                        key: const Key('dismissUnverifiedContactButton'),
                        tooltip: context.tr('close'),
                        onPressed: () => ref.read(contactQueueProvider.notifier).dismissUnverifiedNotice(),
                        icon: Icon(Icons.close_rounded, color: context.pal.noticeInk),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (cats.length > 1) ...[
              // Rebuilt when the admin-managed list (settings/contact,
              // ADR-028) arrives or changes: a form field keeps its first
              // value, so a default type must not stay selected (PR #23).
              KeyedSubtree(
                key: ValueKey('contactCats-$_resetCount-${[for (final c in cats) c.slot].join(',')}'),
                child: DropdownButtonFormField<String>(
                  key: const Key('contactCategory'),
                  isExpanded: true,
                  initialValue: cat?.slot,
                  decoration: InputDecoration(labelText: context.tr('contactCategory'), prefixIcon: const Icon(Icons.forum_outlined)),
                  items: [
                    for (final c in cats) DropdownMenuItem(value: c.slot, child: Text(context.pick(c.labelAr, c.labelEn))),
                  ],
                  onChanged: (v) => setState(() {
                    _formRevision++;
                    _slot = v;
                    _bookingType = '';
                    _errors = const {};
                  }),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (cat?.allowsAnonymous ?? false) ...[
              SwitchListTile(
                key: const Key('anonSwitch'),
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('sendAnonymously'), style: const TextStyle(fontWeight: FontWeight.w700)),
                value: _anonymous,
                onChanged: (v) => setState(() {
                  _formRevision++;
                  _anonymous = v;
                  _errors = const {};
                }),
              ),
              if (anonymous)
                Container(
                  key: const Key('anonHint'),
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.pal.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: context.pal.hairline),
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.privacy_tip_outlined, color: context.pal.goldText),
                    const SizedBox(width: 8),
                    Expanded(child: Text(context.tr('anonymousHint'), style: TextStyle(height: 1.6, color: context.pal.ink))),
                  ]),
                ),
            ],
            if (booking && cat!.subtypes.isNotEmpty) ...[
              Focus(
                focusNode: _subtypeFocus,
                child: Semantics(
                  container: true,
                  hint: _err(ContactField.subtype),
                  child: Column(
                    key: _subtypeKey,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('${context.tr('bookingType')} *', style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        for (final s in cat.subtypes)
                          ChoiceChip(
                            key: ValueKey('subtype-${s.key}'),
                            label: Text(context.pick(s.labelAr, s.labelEn)),
                            selected: effectiveSub == s.key,
                            onSelected: (_) => setState(() {
                              _formRevision++;
                              _bookingType = s.key;
                              final next = Map.of(_errors)..remove(ContactField.subtype);
                              if (s.key != condolenceBookingType) next.remove(ContactField.deceasedName);
                              if (s.key == ContactSettings.weddingSubtype) {
                                final rawDate = _date.text.trim();
                                if (isValidIsoDate(rawDate) &&
                                    weddingBlockedFastOn(
                                          DateTime.parse(rawDate),
                                          activeSeasons: _readActiveSeasons(),
                                        ) !=
                                        null) {
                                  next[ContactField.date] = ContactError.weddingDateForbidden;
                                }
                              } else if (next[ContactField.date] == ContactError.weddingDateForbidden) {
                                next.remove(ContactField.date);
                              }
                              _errors = next;
                            }),
                          ),
                      ]),
                      if (weddingPauseNotice != null) ...[
                        const SizedBox(height: 8),
                        Semantics(
                          container: true,
                          child: Container(
                            key: const Key('contactWeddingPauseNotice'),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: context.pal.notice,
                              borderRadius: BorderRadius.circular(kBannerRadius),
                              border: Border.all(color: context.pal.noticeEdge),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(Icons.info_outline_rounded, size: 18, color: context.pal.noticeInk),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    weddingPauseNotice,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: context.pal.noticeInk, fontWeight: FontWeight.w600, height: 1.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      if (_err(ContactField.subtype) != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(_err(ContactField.subtype)!,
                                style: TextStyle(color: context.pal.alert, fontSize: 12.5)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (booking) ...[
              _buildDateTimeFields(context),
              const SizedBox(height: 8),
              if (effectiveSub == ContactSettings.weddingSubtype) ...[
                Container(
                  key: const Key('weddingDatePolicyNote'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: context.pal.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: context.pal.hairline),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(Icons.info_outline_rounded, size: 18, color: context.pal.goldText),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.tr('weddingDatePolicyNote'),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.pal.ink, height: 1.5),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (effectiveSub == condolenceBookingType) ...[
                _buildDeceasedNameField(context),
                const SizedBox(height: 8),
              ],
            ],
            if (!anonymous) ...[
            KeyedSubtree(
              key: _nameKey,
              child: TextField(
                controller: _name,
                focusNode: _nameFocus,
                maxLength: contactNameMax,
                autofillHints: const [AutofillHints.name],
                textInputAction: TextInputAction.next,
                onChanged: (_) => _clearFieldErrors(const [ContactField.name]),
                decoration: InputDecoration(
                    labelText: '${context.tr('name')} *',
                    errorText: _err(ContactField.name),
                    errorMaxLines: 2,
                    prefixIcon: const Icon(Icons.person)),
              ),
            ),
            const SizedBox(height: 8),
            KeyedSubtree(
              key: _phoneKey,
              child: Semantics(
                hint: contactErr,
                child: TextField(
                  controller: _phone,
                  focusNode: _phoneFocus,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  textInputAction: TextInputAction.next,
                  textDirection: TextDirection.ltr,
                  onChanged: (_) => _clearFieldErrors(const [ContactField.phone, ContactField.contact]),
                  decoration: InputDecoration(
                    labelText: booking ? '${context.tr('phone')} *' : context.tr('phone'),
                    hintText: '01XXXXXXXXX',
                    helperText: context.tr('phoneHelper'),
                    helperMaxLines: 2,
                    errorText: _err(ContactField.phone),
                    errorMaxLines: 2,
                    prefixIcon: const Icon(Icons.phone_iphone),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            KeyedSubtree(
              key: _emailKey,
              child: Semantics(
                hint: contactErr,
                child: TextField(
                  controller: _email,
                  focusNode: _emailFocus,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  textDirection: TextDirection.ltr,
                  onChanged: (_) => _clearFieldErrors(const [ContactField.email, ContactField.contact]),
                  decoration: InputDecoration(
                    labelText: context.tr(booking ? 'emailOptional' : 'email'),
                    errorText: _err(ContactField.email),
                    errorMaxLines: 2,
                    prefixIcon: const Icon(Icons.alternate_email),
                  ),
                ),
              ),
            ),
            if (contactErr != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    contactErr,
                    key: const Key('contactMethodError'),
                    style: TextStyle(color: context.pal.alert, fontSize: 12.5),
                  ),
                ),
              )
            else if (!booking)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  context.tr('contactMethodHint'),
                  key: const Key('contactMethodHint'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.pal.muted),
                ),
              ),
            const SizedBox(height: 12),
            ],
            KeyedSubtree(
              key: _messageKey,
              child: TextField(
                controller: _message,
                focusNode: _messageFocus,
                minLines: 4,
                maxLines: 8,
                maxLength: contactMessageMax,
                onChanged: (_) => _clearFieldErrors(const [ContactField.message]),
                decoration: InputDecoration(
                  labelText: '${context.tr('message')} *',
                  alignLabelWithHint: true,
                  helperText: context.tr('messageHelper'),
                  helperMaxLines: 2,
                  errorText: _err(ContactField.message),
                  errorMaxLines: 2,
                ),
              ),
            ),
            // Egyptian PDPL privacy notice + explicit consent (FR-CT-06).
            // Anonymous messages store no identity: the notice says so (ADR-028).
            Text(context.tr(anonymous ? 'privacyNoticeAnon' : 'privacyNotice'),
                key: const Key('privacyNotice'), style: Theme.of(context).textTheme.bodySmall),
            KeyedSubtree(
              key: _consentKey,
              child: CheckboxListTile(
                focusNode: _consentFocus,
                value: _consented,
                onChanged: (v) => setState(() {
                  _formRevision++;
                  _consented = v ?? false;
                  if (_consented && _errors.containsKey(ContactField.consent)) {
                    _errors = Map.of(_errors)..remove(ContactField.consent);
                  }
                }),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr(anonymous ? 'consentLabelAnon' : 'consentLabel')),
                subtitle: _err(ContactField.consent) == null
                    ? null
                    : Text(_err(ContactField.consent)!, style: TextStyle(color: context.pal.alert, fontSize: 12.5)),
              ),
            ),
            if (_errors.isNotEmpty) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Container(
                  key: const Key('contactValidationSummary'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: context.pal.alert.withValues(alpha: 0.08),
                    border: Border.all(color: context.pal.alert),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(children: [
                    Icon(Icons.warning_amber_rounded, color: context.pal.alert, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        context.tr('errFormSummary'),
                        style: TextStyle(color: context.pal.alert, fontWeight: FontWeight.w600, fontSize: 12.5),
                      ),
                    ),
                  ]),
                ),
              ),
            ],
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('contactSendButton'),
              onPressed: (_sending || hasPendingWrites) ? null : _submit,
              icon: _sending
                  ? SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: context.pal.disabledSpinnerFor()))
                  : Icon(hasPendingWrites ? _kScheduleSendRtlIcon : Icons.send_rounded),
              label: Text(context.tr(_sending ? 'sending' : 'send')),
            ),
            if (visibleStatus != null)
              Padding(
                key: _statusBannerKey,
                padding: const EdgeInsets.only(top: 12),
                // Screen readers announce the send result.
                child: Semantics(
                  liveRegion: true,
                  child: Container(
                    key: Key(visibleTone == _ContactStatusTone.queued
                        ? 'contactQueuedStatus'
                        : (visibleTone == _ContactStatusTone.error && queue.phase == ContactQueuePhase.failed
                            ? 'contactQueuedError'
                            : 'contactStatusBanner')),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: switch (visibleTone) {
                        _ContactStatusTone.success => context.pal.success.withValues(alpha: 0.1),
                        _ContactStatusTone.queued || _ContactStatusTone.retrying => context.pal.notice,
                        _ContactStatusTone.error => context.pal.alert.withValues(alpha: 0.1),
                      },
                      border: switch (visibleTone) {
                        _ContactStatusTone.queued || _ContactStatusTone.retrying =>
                          Border.all(color: context.pal.noticeEdge),
                        _ContactStatusTone.error => Border.all(color: context.pal.errorBorder),
                        _ContactStatusTone.success => null,
                      },
                      borderRadius: BorderRadius.circular(kBannerRadius),
                    ),
                    child: Row(children: [
                      Icon(
                        switch (visibleTone) {
                          _ContactStatusTone.success => Icons.check_circle,
                          _ContactStatusTone.queued => _kScheduleSendRtlIcon,
                          _ContactStatusTone.retrying => Icons.schedule_rounded,
                          _ContactStatusTone.error => Icons.error_outline,
                        },
                        color: switch (visibleTone) {
                          _ContactStatusTone.success => context.pal.success,
                          _ContactStatusTone.queued || _ContactStatusTone.retrying => context.pal.noticeInk,
                          _ContactStatusTone.error => context.pal.alert,
                        },
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          visibleStatus,
                          style: visibleTone == _ContactStatusTone.queued || visibleTone == _ContactStatusTone.retrying
                              ? TextStyle(color: context.pal.noticeInk, fontWeight: FontWeight.w600)
                              : null,
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
          ]),
            ),
            // Honeypot (invisible to humans, excluded from focus, semantics, and autofill).
            ExcludeFocus(
              child: ExcludeSemantics(
                child: Offstage(
                  child: TextField(
                    controller: _honeypot,
                    focusNode: _honeypotFocus,
                    autofillHints: null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _ContactStatusTone { success, queued, retrying, error }
