// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import 'dart:html' as html;
import '../widgets/edit_cart_entry_dialog.dart';
import '../utils/cart_entry_review.dart';
import '../utils/exhibitor_entry_order.dart';
import '../widgets/meat_pen_tattoos.dart';
// lib/screens/cart_screen.dart

import 'package:flutter/material.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:ringmaster_show/widgets/ringmaster_page_shell.dart';

import '../utils/date_time_utils.dart';
import '../utils/entry_discount.dart';
import '../utils/section_breed_scope.dart';
import '../utils/species_sex.dart';
import '../services/app_session.dart';
import '../services/stripe_connect_service.dart';
import '../widgets/stripe_payment_confirmation_dialog.dart';
import '../services/show_payment_configuration_service.dart';
import '../services/square_checkout_service.dart';
import '../services/payment_quote_preview_service.dart';
import '../services/entry_discount_service.dart';
import '../widgets/discounts/cart_discount_codes.dart';
import '../widgets/cart_registration_requirements_dialog.dart';
import '../widgets/rm_widgets.dart';
import '../widgets/show_layout_scope.dart';
import '../services/exhibitor_fee_service.dart';
import '../services/show_addon_service.dart';
import '../models/show_addon.dart';
import 'show_addons_screen.dart';

import 'enter_show_screen.dart';
import 'my_entries_screen.dart';
import 'square_payment_return_screen.dart';

SupabaseClient get supabase => ringMasterClient;

enum EntryCartResult { addAnotherExhibitor }

class CartScreen extends StatefulWidget {
  final String cartId;
  final String showId;
  final String showName;
  final bool returnToEntry;

  const CartScreen({
    super.key,
    required this.cartId,
    required this.showId,
    required this.showName,
    this.returnToEntry = false,
  });

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  bool _loading = true;
  bool _pricingReady = false;
  List<Map<String, dynamic>> _pricedBalances = [];
  List<Map<String, dynamic>> _acceptedCodes = [];
  bool get _freeCart =>
      _pricingReady &&
      _hasCheckoutItems &&
      _pricedBalances.isNotEmpty &&
      _pricedBalances.every((b) => (b['balance_due_cents'] as num? ?? 0) == 0);

  Future<void> _applyDiscountCode(String code, String exhibitorId) async {
    await EntryDiscountService.cart(
      cartId: widget.cartId,
      code: code,
      exhibitorId: exhibitorId,
    );
    await _load();
  }

  Map<String, dynamic> _serverFees(List<Map<String, dynamic>> items) {
    if (!_pricingReady) return {};
    final ids = items.map((i) => i['exhibitor_id']).toSet();
    final rows = _pricedBalances
        .where(
          (b) => identical(items, _items) || ids.contains(b['exhibitor_id']),
        )
        .toList();
    double amount(String key) =>
        rows.fold<num>(0, (sum, b) => sum + (b[key] as num? ?? 0)) / 100.0;
    // The server includes the one-time exhibitor fee in its show-fee subtotal.
    // That fee has its own labeled line below, so display only the remainder
    // as per-show fees. Use the same balance snapshot to avoid counting it twice.
    final showFee =
        rows.fold<num>(0, (sum, balance) {
          final snapshot = balance['fee_snapshot'] as Map?;
          return sum +
              (balance['show_fee_subtotal_cents'] as num? ?? 0) -
              (snapshot?['exhibitor_fee_cents'] as num? ?? 0);
        }) /
        100.0;
    return {
      'entries_subtotal': amount('entries_subtotal_cents'),
      'fur_subtotal': amount('fur_subtotal_cents'),
      'show_fee': showFee,
      'discount_amount': amount('discount_cents'),
      'total': amount('balance_due_cents'),
    };
  }

  bool _editing = false;
  bool _loadFailed = false;

  Future<void> _editCartEntry(Map<String, dynamic> item) async {
    if (!_canAddExhibitors || _cartBusy || _loading) return;
    setState(() => _editing = true);
    try {
      final catalog =
          (await supabase
                      .from('breeds')
                      .select('id,name,species,class_system,has_prejunior')
                      .eq('species', item['species'])
                      .eq('is_active', true)
                      .or(
                        'local_show_id.is.null,local_show_id.eq.${widget.showId}',
                      )
                      .order('name')
                  as List)
              .cast<Map<String, dynamic>>();
      final configured =
          (await supabase
                      .from('show_breeds')
                      .select('breed_id,is_enabled,class_system_override')
                      .eq('show_id', widget.showId)
                  as List)
              .cast<Map<String, dynamic>>();
      final settings = {for (final b in configured) b['breed_id']: b};
      final section = _sectionById['${item['section_id']}'];
      final breeds = catalog
          .where(
            (b) =>
                (configured.isEmpty ||
                    settings[b['id']]?['is_enabled'] == true ||
                    item['meat_pen_id'] != null) &&
                (section == null || sectionAllowsBreed(section, b['name'])),
          )
          .map(
            (b) => <String, dynamic>{
              ...b,
              'class_system':
                  settings[b['id']]?['class_system_override'] ??
                  b['class_system'],
            },
          )
          .toList();
      if (!mounted) return;
      final expected = {
        for (final key in [
          'tattoo',
          'breed',
          'variety',
          'sex',
          'class_name',
          'fur_variety',
          'meat_pen_tattoos',
        ])
          key: item[key],
      };
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => EditCartEntryDialog(
          item: item,
          breeds: breeds,
          description:
              '${_exhibitorLabelById[item['exhibitor_id']] ?? 'Exhibitor'} · ${section?['display_name'] ?? 'Section'}',
          onSave: (changes) async {
            await supabase.rpc(
              'edit_entry_cart_item',
              params: {
                'p_cart_id': widget.cartId,
                'p_item_id': item['id'],
                'p_expected': expected,
                'p_changes': changes,
              },
            );
          },
        ),
      );
      if (saved == true && mounted) await _load();
    } catch (e) {
      if (mounted) setState(() => _msg = 'Unable to edit entry: $e');
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  void _printEntryReview() {
    if (_loading || _cartBusy || _loadFailed) return;
    final fees = _calculateFeesForItems(_items);
    final currency = fees['currency'] as String;
    final feeLines = <String>[
      for (final group in _groupItemsByExhibitor().entries)
        '${_exhibitorLabelById[group.key] ?? 'Exhibitor'} — ${_buildExhibitorFeeLine(exhibitorItems: group.value, currency: currency)}',
      for (final fee in _exhibitorFees.where(
        (f) => !_items.any((i) => i['exhibitor_id'] == f.exhibitorId),
      ))
        '${fee.label} — ${_exhibitorLabelById[fee.exhibitorId] ?? 'Exhibitor'}: ${_money(fee.amountCents / 100, currency: currency)}',
      for (final addon in _addons)
        '${addon['name']} × ${addon['quantity']} — ${_exhibitorLabelById[addon['exhibitor_id']] ?? 'Exhibitor'}: ${_money((addon['quantity'] as num) * (addon['unit_price_cents'] as num) / 100, currency: currency)}',
      'Cart total before online payment fee: ${_money(fees['total'] as double, currency: currency)}',
      if (_selectedPaymentTiming == 'online' && _quotePreview != null) ...[
        'Online payment fee: ${_money(_quotePreview!.onlineFeeCents / 100, currency: currency)}',
        'Cart total due online: ${_money(_quotePreview!.amountDueCents / 100, currency: currency)}',
      ],
      for (final balance in _submittedBalances)
        'Previously submitted balance due (separate from this cart): ${_money((balance['due_cents'] as num) / 100, currency: balance['currency'].toString())}',
    ];
    final document = buildCartEntryReview(
      showName: widget.showName,
      showDate: '${_show?['start_date'] ?? ''}',
      items: _items,
      submittedEntries: _submittedEntries,
      exhibitorNames: _exhibitorLabelById,
      sections: _sectionById,
      feeLines: feeLines,
      notices: [
        if (_cartLocked)
          'This cart is locked. Check My Entries for its submission status.',
        if (_cartReviewUnavailable)
          'Previously submitted entries and duplicate checks are unavailable. Refresh the cart before submitting.',
        if (_duplicateMatches.isNotEmpty)
          'Possible duplicate entries require review in the cart before submitting.',
        ..._breedScopeErrors,
        if (_selectedPaymentTiming == 'online' && _quotePreview == null)
          'Online payment total is not available yet. Refresh the cart before paying.',
        'Amounts reflect the current cart. Entries for other shows are not included.',
      ],
    );
    final blob = html.Blob([document], 'text/html;charset=utf-8');
    final url = html.Url.createObjectUrlFromBlob(blob);
    html.window.open(url, '_blank');
    Future.delayed(
      const Duration(minutes: 1),
      () => html.Url.revokeObjectUrl(url),
    );
  }

  bool _confirming = false;
  bool _payingOnline = false;
  bool _cancellingCheckout = false;
  bool _cartLocked = false;
  String? _activePaymentSessionId;
  String? _cartPaymentProvider;
  bool _handledStripeReturn = false;
  String? _msg;
  String? _checkoutUrl;

  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _submittedEntries = [];
  List<Map<String, dynamic>> _submittedBalances = [];
  List<Map<String, dynamic>> _duplicateMatches = [];
  bool _cartReviewUnavailable = false;
  bool _reviewingMatch = false;
  bool get _cartReviewBlocksCheckout =>
      !_cartLocked &&
      (_cartReviewUnavailable ||
          _reviewingMatch ||
          _duplicateMatches.isNotEmpty);

  bool get _canAddExhibitors {
    final opensAt = DateTime.tryParse('${_show?['entry_open_at'] ?? ''}');
    return _show != null &&
        _show?['is_locked'] != true &&
        _show?['finalized_at'] == null &&
        !_cartLocked &&
        !_deadlinePassed() &&
        !(opensAt?.isAfter(DateTime.now()) ?? false) &&
        !AppSession.supportReadOnly;
  }

  bool get _cartBusy =>
      _confirming ||
      _payingOnline ||
      _cancellingCheckout ||
      _reviewingMatch ||
      _editing;

  List<ExhibitorFee> _exhibitorFees = [];
  List<Map<String, dynamic>> _addons = [];
  bool _addonsAvailable = false;
  int get _addonsTotalCents => _addons.fold(
    0,
    (total, r) =>
        total +
        (r['quantity'] as num).toInt() * (r['unit_price_cents'] as num).toInt(),
  );
  bool get _hasCheckoutItems =>
      _items.isNotEmpty || _exhibitorFees.isNotEmpty || _addons.isNotEmpty;
  Map<String, dynamic>? _show;
  Map<String, Map<String, dynamic>> _sectionById = {};
  List<String> _breedScopeErrors = [];
  Map<String, dynamic>? _feeSettings;
  Map<String, Map<String, dynamic>> _sectionFeeBySectionId = {};
  ShowPaymentConfiguration? _paymentConfiguration;
  String _selectedPaymentTiming = 'at_show';
  String? _selectedOnlineProvider;
  String? _squareClientAttemptKey;
  PaymentQuotePreview? _quotePreview;
  bool _quotePreviewLoading = false;
  int _quotePreviewRequest = 0;
  String? _quotePreviewError;
  static const String _defaultOnlinePaymentFeeLabel = 'Online Payment Fee';
  static const String _defaultOnlinePaymentFeeDescription =
      'This show charges an Online Payment Fee for electronic payments. This fee helps cover payment processing costs, payment provider charges, and online entry services.';

  final Map<String, String> _exhibitorLabelById = {};
  final Set<String> _canadianExhibitorIds = {};

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      if (mounted) {
        _handleStripeReturnIfPresent();
      }
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
      _quotePreview = null;
      _quotePreviewRequest++;
      _pricingReady = false;
      _msg = null;
      _checkoutUrl = null;
    });

    try {
      final cart = await supabase
          .from('entry_carts')
          .select(
            'status,payment_status,payment_provider,active_payment_session_id,completed_payment_session_id',
          )
          .eq('id', widget.cartId)
          .maybeSingle();
      final show = await supabase
          .from('shows')
          .select(
            'id,name,entry_close_at,entry_open_at,start_date,is_locked,finalized_at,'
            'online_payment_fee_mode,online_payment_fee_label,'
            'online_payment_fee_description',
          )
          .eq('id', widget.showId)
          .single();

      final fee = await supabase
          .from('show_fee_settings')
          .select(
            'show_id,currency,fee_per_entry,fee_per_show,fur_fee,'
            'multi_show_discount_enabled,multi_show_discount_type,multi_show_discount_value,'
            'multi_show_discount_basis,multi_show_discount_scope,'
            'multi_show_discount_min_entries,multi_show_discount_max_entries,'
            'multi_show_discount_required_shows,'
            'canada_special_discount_enabled,canada_special_discount_type,'
            'canada_special_discount_value,canada_special_discount_scope,'
            'canada_special_show_letters',
          )
          .eq('show_id', widget.showId)
          .maybeSingle();

      final sectionsRes = await supabase
          .from('show_sections')
          .select(
            'id,display_name,kind,letter,sort_order,breed_scope,allowed_breed_ids',
          )
          .eq('show_id', widget.showId)
          .order('sort_order');

      final sections = (sectionsRes as List).cast<Map<String, dynamic>>();
      await attachAllowedBreedNames(
        sections: sections,
        loadBreeds: () async =>
            ((await supabase
                        .from('breeds')
                        .select('id,name')
                        .or(
                          'local_show_id.is.null,local_show_id.eq.${widget.showId}',
                        ))
                    as List)
                .cast<Map<String, dynamic>>(),
      );
      final sectionIds = sections
          .map((s) => s['id'].toString())
          .where((id) => id.isNotEmpty)
          .toList();

      final sectionFeesRes = sectionIds.isEmpty
          ? <Map<String, dynamic>>[]
          : await supabase
                .from('show_section_fee_settings')
                .select(
                  'section_id,fee_per_entry,fee_per_show,fur_fee,updated_at',
                )
                .inFilter('section_id', sectionIds);

      final sectionFees = (sectionFeesRes as List).cast<Map<String, dynamic>>();

      final items = await supabase
          .from('entry_cart_items')
          .select(
            'id,exhibitor_id,section_id,animal_id,species,meat_pen_id,meat_pen_tattoos,breed,variety,fur_variety,sex,tattoo,animal_name,class_name,created_at,is_fur,is_exhibitor_fee_carrier,is_show_addon_carrier',
          )
          .eq('cart_id', widget.cartId)
          .order('created_at');

      final paymentConfiguration = await ShowPaymentConfigurationService.load(
        widget.showId,
      );
      final parsedSections = {for (final s in sections) s['id'].toString(): s};

      final parsedSectionFees = {
        for (final row in sectionFees) row['section_id'].toString(): row,
      };

      final parsedItems = (items as List)
          .cast<Map<String, dynamic>>()
          .where(
            (item) =>
                item['is_exhibitor_fee_carrier'] != true &&
                item['is_show_addon_carrier'] != true,
          )
          .toList();
      final exhibitorFees = await ExhibitorFee.forCart(widget.cartId);
      final addons = await ShowAddonService().cart(widget.cartId);
      final addonsAvailable = await ShowAddonService().available(widget.showId);
      final pricing = (items as List).isEmpty || AppSession.supportReadOnly
          ? <String, dynamic>{'balances': [], 'codes': []}
          : await EntryDiscountService.cart(cartId: widget.cartId);
      final pricedBalances = (pricing['balances'] as List)
          .map((b) => Map<String, dynamic>.from(b))
          .toList();
      final acceptedCodes = (pricing['codes'] as List)
          .map((b) => Map<String, dynamic>.from(b))
          .toList();
      final breedScopeErrors = <String>[];
      for (final item in parsedItems) {
        final section = parsedSections[item['section_id']?.toString()];
        if (section == null || sectionAllowsBreed(section, item['breed'])) {
          continue;
        }
        final sectionLabel = (section['display_name'] ?? section['letter'])
            .toString();
        breedScopeErrors.add(
          '${item['animal_name'] ?? item['tattoo'] ?? 'Animal'} (${item['breed']}) '
          'cannot be entered in $sectionLabel. Allowed: '
          '${sectionBreedScopeDescription(section)}.',
        );
      }

      await _loadExhibitorLabelsForCart([
        ...parsedItems,
        ...addons,
        ...exhibitorFees.map(
          (fee) => <String, dynamic>{'exhibitor_id': fee.exhibitorId},
        ),
      ]);

      Map<String, dynamic> review = {};
      var cartReviewUnavailable = false;
      if (!AppSession.supportReadOnly) {
        try {
          final response = await supabase.rpc(
            'get_entry_cart_review',
            params: {'p_cart_id': widget.cartId},
          );
          if (response is Map) review = Map<String, dynamic>.from(response);
        } catch (_) {
          cartReviewUnavailable = true;
        }
      }
      List<Map<String, dynamic>> reviewRows(String key) =>
          (review[key] as List? ?? []).cast<Map<String, dynamic>>();

      final readyProviders = paymentConfiguration.providers
          .where((provider) => provider.enabled && provider.ready)
          .map((provider) => provider.provider)
          .toList();
      final preferred = paymentConfiguration.defaultOnlineProvider;
      final selectedProvider = readyProviders.contains(preferred)
          ? preferred
          : (readyProviders.isEmpty ? null : readyProviders.first);
      final selectedTiming = paymentConfiguration.requireOnlinePayment
          ? 'online'
          : paymentConfiguration.allowAtShow
          ? 'at_show'
          : 'online';

      if (!mounted) return;
      setState(() {
        _activePaymentSessionId = cart?['active_payment_session_id']
            ?.toString();
        _cartPaymentProvider = cart?['payment_provider']?.toString();
        _cartLocked =
            _activePaymentSessionId != null ||
            cart?['completed_payment_session_id'] != null ||
            ['pending', 'paid', 'refunded'].contains(cart?['payment_status']) ||
            (cart?['status'] != null && cart?['status'] != 'active');
        _pricedBalances = pricedBalances;
        _acceptedCodes = acceptedCodes;
        _pricingReady =
            !AppSession.supportReadOnly &&
            ((items as List).isEmpty || pricedBalances.isNotEmpty);
        _show = show;
        _feeSettings = fee;
        _sectionById = parsedSections;
        _items = parsedItems;
        _submittedEntries = reviewRows('entries');
        _submittedBalances = reviewRows('balances');
        _duplicateMatches = reviewRows(
          'matches',
        ).where((match) => match['confirmed'] != true).toList();
        _cartReviewUnavailable = cartReviewUnavailable;
        _exhibitorFees = exhibitorFees;
        _addons = addons;
        _addonsAvailable = addonsAvailable;
        _breedScopeErrors = breedScopeErrors;
        _paymentConfiguration = paymentConfiguration;
        _selectedOnlineProvider = selectedProvider;
        _selectedPaymentTiming = selectedTiming;
        _sectionFeeBySectionId = parsedSectionFees;
        _loading = false;
      });
      await _refreshQuotePreview();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
        _msg = 'Load failed: $e';
      });
    }
  }

  Future<void> _loadExhibitorLabelsForCart(
    List<Map<String, dynamic>> items,
  ) async {
    _exhibitorLabelById.clear();
    _canadianExhibitorIds.clear();

    final ids = <String>{};
    for (final it in items) {
      final id = it['exhibitor_id']?.toString();
      if (id != null && id.isNotEmpty) ids.add(id);
    }

    if (ids.isEmpty) return;

    final rows = await supabase
        .from('exhibitors')
        .select('id,showing_name,display_name,first_name,last_name,state,zip')
        .inFilter('id', ids.toList());

    for (final r in (rows as List).cast<Map<String, dynamic>>()) {
      final id = r['id'].toString();
      final showingName = (r['showing_name'] ?? '').toString().trim();
      final displayName = (r['display_name'] ?? '').toString().trim();
      final fn = (r['first_name'] ?? '').toString().trim();
      final ln = (r['last_name'] ?? '').toString().trim();

      final label = showingName.isNotEmpty
          ? showingName
          : (displayName.isNotEmpty
                ? displayName
                : [fn, ln].where((x) => x.isNotEmpty).join(' ').trim());

      _exhibitorLabelById[id] = label.isEmpty ? 'Exhibitor' : label;
      if (isCanadianExhibitorAddress(
        stateOrProvince: r['state'],
        postalCode: r['zip'],
      )) {
        _canadianExhibitorIds.add(id);
      }
    }
  }

  DateTime? _parseTs(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }

  bool _deadlinePassed() {
    final closeAt = _parseTs(_show?['entry_close_at']);
    if (closeAt == null) return false;
    return DateTime.now().isAfter(closeAt.toLocal());
  }

  double _asDouble(dynamic v, {double fallback = 0.0}) {
    if (v == null) return fallback;
    if (v is num) return v.toDouble();
    final s = v.toString().trim();
    if (s.isEmpty) return fallback;
    return double.tryParse(s) ?? fallback;
  }

  String _currencySymbol(String? currency) {
    final c = (currency ?? 'USD').toUpperCase();
    if (c == 'USD') return r'$';
    if (c == 'CAD') return r'$';
    if (c == 'EUR') return '€';
    if (c == 'GBP') return '£';
    return r'$';
  }

  String _money(double v, {String? currency}) {
    final sym = _currencySymbol(currency);
    return '$sym${v.toStringAsFixed(2)}';
  }

  double _centsToDollars(int cents) {
    return cents <= 0 ? 0.0 : cents / 100.0;
  }

  String get _onlinePaymentFeeLabel {
    final label = (_show?['online_payment_fee_label'] ?? '').toString().trim();
    return label.isEmpty ? _defaultOnlinePaymentFeeLabel : label;
  }

  String get _onlinePaymentFeeDescription {
    final description = (_show?['online_payment_fee_description'] ?? '')
        .toString()
        .trim();
    return description.isEmpty
        ? _defaultOnlinePaymentFeeDescription
        : description;
  }

  String? _buildFurDisplay(Map<String, dynamic> it) {
    if (it['is_fur'] != true) return null;

    final furVariety = (it['fur_variety'] ?? '').toString().trim();
    if (furVariety.isNotEmpty) {
      return 'Fur/Wool add-on: $furVariety';
    }

    return 'Fur/Wool add-on: Yes';
  }

  String _buildClassDisplay(Map<String, dynamic> it) {
    final className = (it['class_name'] ?? '').toString().trim();

    if (className.isEmpty) {
      return 'Class: Needs Validation ⚠️';
    }

    return 'Projected Class: $className';
  }

  bool _providerReady(String provider) {
    for (final option
        in _paymentConfiguration?.providers ??
            const <ShowPaymentProviderOption>[]) {
      if (option.provider == provider) {
        return option.enabled && option.ready;
      }
    }
    return false;
  }

  Future<void> _selectPaymentTiming(String timing) async {
    if (_payingOnline || _confirming) return;
    setState(() {
      _selectedPaymentTiming = timing;
      _msg = null;
    });
    await _refreshQuotePreview();
  }

  Future<void> _selectOnlineProvider(String provider) async {
    if (_payingOnline || !_providerReady(provider)) return;
    setState(() {
      _selectedOnlineProvider = provider;
      _msg = null;
    });
    await _refreshQuotePreview();
  }

  Future<void> _refreshQuotePreview() async {
    final request = ++_quotePreviewRequest;
    final provider = _selectedOnlineProvider;
    if (AppSession.supportReadOnly ||
        _freeCart ||
        (_items.isEmpty &&
            _exhibitorFees.isEmpty &&
            _addons.isNotEmpty &&
            _addonsTotalCents == 0) ||
        _selectedPaymentTiming != 'online' ||
        provider == null) {
      if (!mounted) return;
      setState(() {
        _quotePreview = null;
        _quotePreviewLoading = false;
        _quotePreviewError = null;
      });
      return;
    }

    setState(() {
      _quotePreviewLoading = true;
      _quotePreviewError = null;
      _quotePreview = null;
    });
    try {
      final preview = await PaymentQuotePreview.load(
        cartId: widget.cartId,
        provider: provider,
      );
      if (!mounted ||
          request != _quotePreviewRequest ||
          provider != _selectedOnlineProvider ||
          _selectedPaymentTiming != 'online') {
        return;
      }
      setState(() => _quotePreview = preview);
    } catch (_) {
      if (!mounted || request != _quotePreviewRequest) return;
      setState(() {
        _quotePreviewError =
            'Unable to calculate the online total. Please retry.';
      });
    } finally {
      if (mounted &&
          request == _quotePreviewRequest &&
          provider == _selectedOnlineProvider) {
        setState(() => _quotePreviewLoading = false);
      }
    }
  }

  bool get _canPayOnline {
    return !_loading &&
        !_hasActiveSquareCheckout &&
        !_cartBusy &&
        _pricingReady &&
        !_quotePreviewLoading &&
        _quotePreview != null &&
        _quotePreviewError == null &&
        !_payingOnline &&
        !_confirming &&
        !_cartReviewBlocksCheckout &&
        !AppSession.supportReadOnly &&
        (_items.isEmpty || !_deadlinePassed()) &&
        _hasCheckoutItems &&
        _selectedPaymentTiming == 'online' &&
        _selectedOnlineProvider != null &&
        _providerReady(_selectedOnlineProvider!);
  }

  bool get _hasActiveSquareCheckout =>
      _activePaymentSessionId != null && _cartPaymentProvider == 'square';

  Map<String, dynamic> _calculateFeesForItems(
    List<Map<String, dynamic>> items,
  ) {
    final currency = (_feeSettings?['currency'] ?? 'USD').toString();
    final regularItems = items
        .where((item) => item['is_fur'] != true)
        .toList(growable: false);

    final discountEnabled =
        _feeSettings?['multi_show_discount_enabled'] == true;
    final discountType = (_feeSettings?['multi_show_discount_type'] ?? '')
        .toString()
        .toLowerCase()
        .trim();
    final discountValue = _asDouble(_feeSettings?['multi_show_discount_value']);
    final discountBasis =
        (_feeSettings?['multi_show_discount_basis'] ?? 'each_show')
            .toString()
            .toLowerCase()
            .trim();
    final discountScope = (_feeSettings?['multi_show_discount_scope'] ?? 'both')
        .toString()
        .toLowerCase()
        .trim();
    final minimumEntries =
        (_feeSettings?['multi_show_discount_min_entries'] as num?)?.toInt() ??
        0;
    final maximumEntries =
        (_feeSettings?['multi_show_discount_max_entries'] as num?)?.toInt();
    final minimumShows =
        (_feeSettings?['multi_show_discount_required_shows'] as num?)
            ?.toInt() ??
        0;
    final canadaSpecialEnabled =
        _feeSettings?['canada_special_discount_enabled'] == true;
    final canadaSpecialType =
        (_feeSettings?['canada_special_discount_type'] ?? 'amount')
            .toString()
            .toLowerCase()
            .trim();
    final canadaSpecialValue = _asDouble(
      _feeSettings?['canada_special_discount_value'],
    );
    final canadaSpecialScope =
        (_feeSettings?['canada_special_discount_scope'] ?? 'both')
            .toString()
            .toLowerCase()
            .trim();
    final canadaSpecialShowLetters = normalizeShowLetters(
      _feeSettings?['canada_special_show_letters'],
    );

    double entriesSubtotal = 0.0;
    double furSubtotal = 0.0;
    double showFeeSubtotal = 0.0;
    int furCount = 0;

    final Set<String> chargedShowFeeKeys = {};

    for (final item in regularItems) {
      final sectionId = (item['section_id'] ?? '').toString();
      final sectionFee = _sectionFeeBySectionId[sectionId];

      final feePerEntry = _asDouble(sectionFee?['fee_per_entry']);
      final feePerShow = _asDouble(sectionFee?['fee_per_show']);

      entriesSubtotal += feePerEntry;

      final exhibitorId = (item['exhibitor_id'] ?? '__unassigned__').toString();
      final showFeeKey = '$exhibitorId|$sectionId';
      if (sectionId.isNotEmpty &&
          !chargedShowFeeKeys.contains(showFeeKey) &&
          feePerShow > 0) {
        chargedShowFeeKeys.add(showFeeKey);
        showFeeSubtotal += feePerShow;
      }
    }

    for (final item in items.where((item) => item['is_fur'] == true)) {
      final sectionId = (item['section_id'] ?? '').toString();
      final sectionFee = _sectionFeeBySectionId[sectionId];
      final furFee = _asDouble(sectionFee?['fur_fee']);

      furSubtotal += furFee;
      furCount += 1;
    }

    final volumeDiscountByExhibitor = <String, double>{};
    final canadaDiscountByExhibitor = <String, double>{};
    int qualifyingEntryCount = 0;
    int qualifyingShowCount = 0;

    if (discountEnabled &&
        minimumEntries > 0 &&
        minimumShows > 0 &&
        regularItems.isNotEmpty) {
      final itemsByExhibitor = <String, List<Map<String, dynamic>>>{};

      for (final item in regularItems) {
        final sectionId = (item['section_id'] ?? '').toString();
        final section = _sectionById[sectionId];
        final sectionKind = (section?['kind'] ?? '')
            .toString()
            .trim()
            .toLowerCase();

        final isEligibleForScope =
            discountScope == 'both' || sectionKind == discountScope;
        if (!isEligibleForScope) continue;

        final exhibitorId = (item['exhibitor_id'] ?? '__unassigned__')
            .toString();
        itemsByExhibitor
            .putIfAbsent(exhibitorId, () => <Map<String, dynamic>>[])
            .add(item);
      }

      for (final exhibitorEntry in itemsByExhibitor.entries) {
        final exhibitorId = exhibitorEntry.key;
        final exhibitorItems = exhibitorEntry.value;
        final itemsBySection = <String, List<Map<String, dynamic>>>{};

        for (final item in exhibitorItems) {
          final sectionId = (item['section_id'] ?? '').toString();
          if (sectionId.isEmpty) continue;
          itemsBySection
              .putIfAbsent(sectionId, () => <Map<String, dynamic>>[])
              .add(item);
        }

        final qualifyingItems = <Map<String, dynamic>>[];

        if (discountBasis == 'cumulative') {
          final enteredSections =
              itemsBySection.entries
                  .where((entry) => entry.value.isNotEmpty)
                  .toList()
                ..sort((a, b) => b.value.length.compareTo(a.value.length));

          if (enteredSections.length >= minimumShows &&
              exhibitorItems.length >= minimumEntries) {
            qualifyingShowCount += enteredSections.length;

            final maxQualifying = maximumEntries == null
                ? exhibitorItems.length
                : maximumEntries.clamp(0, exhibitorItems.length);

            qualifyingItems.addAll(exhibitorItems.take(maxQualifying));
          }
        } else {
          final qualifyingSections =
              itemsBySection.entries
                  .where((entry) => entry.value.length >= minimumEntries)
                  .toList()
                ..sort((a, b) => b.value.length.compareTo(a.value.length));

          if (qualifyingSections.length >= minimumShows) {
            qualifyingShowCount += qualifyingSections.length;

            for (final section in qualifyingSections) {
              final maxForSection = maximumEntries == null
                  ? section.value.length
                  : maximumEntries.clamp(0, section.value.length);
              qualifyingItems.addAll(section.value.take(maxForSection));
            }
          }
        }

        qualifyingEntryCount += qualifyingItems.length;

        for (final item in qualifyingItems) {
          final sectionId = (item['section_id'] ?? '').toString();
          final sectionFee = _sectionFeeBySectionId[sectionId];
          final regularEntryFee = _asDouble(sectionFee?['fee_per_entry']);

          final itemDiscount = calculatePerEntryDiscount(
            entryFee: regularEntryFee,
            discountType: discountType,
            discountValue: discountValue,
          );
          volumeDiscountByExhibitor.update(
            exhibitorId,
            (current) => current + itemDiscount,
            ifAbsent: () => itemDiscount,
          );
        }
      }
    }

    if (canadaSpecialEnabled && regularItems.isNotEmpty) {
      for (final item in regularItems) {
        final exhibitorId = (item['exhibitor_id'] ?? '__unassigned__')
            .toString();
        if (!_canadianExhibitorIds.contains(exhibitorId)) continue;

        final sectionId = (item['section_id'] ?? '').toString();
        final sectionKind = (_sectionById[sectionId]?['kind'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final isEligibleForScope =
            canadaSpecialScope == 'both' || sectionKind == canadaSpecialScope;
        if (!isEligibleForScope) continue;
        if (!canadaSpecialAppliesToShowLetter(
          sectionLetter: _sectionById[sectionId]?['letter'],
          selectedShowLetters: canadaSpecialShowLetters,
        )) {
          continue;
        }

        final entryFee = _asDouble(
          _sectionFeeBySectionId[sectionId]?['fee_per_entry'],
        );
        final itemDiscount = calculatePerEntryDiscount(
          entryFee: entryFee,
          discountType: canadaSpecialType,
          discountValue: canadaSpecialValue,
        );
        canadaDiscountByExhibitor.update(
          exhibitorId,
          (current) => current + itemDiscount,
          ifAbsent: () => itemDiscount,
        );
      }
    }

    final discountedExhibitorIds = <String>{
      ...volumeDiscountByExhibitor.keys,
      ...canadaDiscountByExhibitor.keys,
    };
    double discountAmount = 0;
    var canadaSpecialApplied = false;
    for (final exhibitorId in discountedExhibitorIds) {
      final volumeDiscount = volumeDiscountByExhibitor[exhibitorId] ?? 0;
      final canadaDiscount = canadaDiscountByExhibitor[exhibitorId] ?? 0;
      discountAmount += selectBetterDiscount(volumeDiscount, canadaDiscount);
      if (canadaDiscount > volumeDiscount && canadaDiscount > 0) {
        canadaSpecialApplied = true;
      }
    }

    final includedExhibitors = items
        .map((i) => i['exhibitor_id']?.toString())
        .toSet();
    final exhibitorFee =
        _exhibitorFees
            .where(
              (fee) =>
                  includedExhibitors.contains(fee.exhibitorId) ||
                  identical(items, _items),
            )
            .fold<int>(0, (total, fee) => total + fee.amountCents) /
        100.0;
    final total =
        (entriesSubtotal +
            furSubtotal +
            showFeeSubtotal +
            exhibitorFee +
            (identical(items, _items) ? _addonsTotalCents / 100.0 : 0)) -
        discountAmount;

    return {
      'currency': currency,
      'entry_count': regularItems.length,
      'fur_count': furCount,
      'entries_subtotal': entriesSubtotal,
      'fur_subtotal': furSubtotal,
      'show_fee': showFeeSubtotal,
      'exhibitor_fee': exhibitorFee,
      'discount_enabled': discountEnabled,
      'discount_type': discountType,
      'discount_value': discountValue,
      'discount_basis': discountBasis,
      'discount_scope': discountScope,
      'discount_min_entries': minimumEntries,
      'discount_max_entries': maximumEntries,
      'discount_minimum_shows': minimumShows,
      'qualifying_entry_count': qualifyingEntryCount,
      'qualifying_show_count': qualifyingShowCount,
      'canada_special_applied': canadaSpecialApplied,
      'discount_amount': discountAmount,
      'total': total < 0 ? 0.0 : total,
      ..._serverFees(items),
    };
  }

  Map<String, List<Map<String, dynamic>>> _groupItemsByExhibitor() {
    final Map<String, List<Map<String, dynamic>>> grouped = {};

    for (final it in _items) {
      final exhibitorId = it['exhibitor_id']?.toString().trim();
      final key = (exhibitorId == null || exhibitorId.isEmpty)
          ? '__unassigned__'
          : exhibitorId;
      grouped.putIfAbsent(key, () => <Map<String, dynamic>>[]).add(it);
    }

    final keys = grouped.keys.toList();
    keys.sort((a, b) {
      if (a == '__unassigned__') return 1;
      if (b == '__unassigned__') return -1;
      final la = (_exhibitorLabelById[a] ?? a).toLowerCase();
      final lb = (_exhibitorLabelById[b] ?? b).toLowerCase();
      return la.compareTo(lb);
    });

    final ordered = <String, List<Map<String, dynamic>>>{};
    for (final k in keys) {
      ordered[k] = groupExhibitorEntries(
        grouped[k]!,
        _sectionById,
      ).expand((group) => group).toList();
    }
    return ordered;
  }

  bool _isCommercialEntry(Map<String, dynamic> item) {
    final breed = (item['breed'] ?? '').toString().trim().toLowerCase();
    return breed == 'commercial';
  }

  bool _isMeatPenEntry(Map<String, dynamic> item) {
    final className = (item['class_name'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final variety = (item['variety'] ?? '').toString().trim().toLowerCase();
    return className == 'meat pen' || variety == 'meat pen';
  }

  String _cartItemTitle(Map<String, dynamic> item, String sectionName) {
    final tattoo = (item['tattoo'] ?? '').toString().trim();
    final animalName = (item['animal_name'] ?? '').toString().trim();
    final animalId = (item['animal_id'] ?? '').toString().trim();
    final furVariety = (item['fur_variety'] ?? '').toString().trim();

    String animalLabel() {
      if (animalName.isNotEmpty && tattoo.isNotEmpty) {
        return '$animalName • $tattoo';
      }
      if (animalName.isNotEmpty) return animalName;
      if (tattoo.isNotEmpty) return tattoo;
      return animalId;
    }

    if (_isMeatPenEntry(item)) {
      return '$sectionName — Meat Pen${hasMeatPenId(item) ? ' • ${item['meat_pen_id']}' : ''}';
    }

    if (_isCommercialEntry(item)) {
      final label = (item['class_name'] ?? item['variety'] ?? 'Commercial')
          .toString()
          .trim();
      final idLabel = animalLabel();

      return idLabel.isNotEmpty
          ? '$sectionName — $label ($idLabel)'
          : '$sectionName — $label';
    }

    final baseTitle = '$sectionName — ${animalLabel()}';

    if (item['is_fur'] == true && furVariety.isNotEmpty) {
      return '$baseTitle ($furVariety)';
    }

    return baseTitle;
  }

  String _cartItemSubtitle(Map<String, dynamic> item) {
    if (_isMeatPenEntry(item)) {
      if (hasMeatPenId(item)) {
        return '${meatPenTattooSummary(item)}\nAfter checkout: My Entries → this show → Pen ID → Add/Update tattoos.';
      }
      final tattoo = (item['tattoo'] ?? '').toString().trim();
      return tattoo.isEmpty
          ? 'Commercial • Meat Pen'
          : 'Commercial • Meat Pen\nTattoos: $tattoo';
    }

    if (_isCommercialEntry(item)) {
      final label = (item['class_name'] ?? item['variety'] ?? 'Commercial')
          .toString()
          .trim();
      final sex = displaySexForSpecies(
        species: item['species'],
        sex: item['sex'],
        className: item['class_name'],
      );

      if (sex.isNotEmpty) {
        return 'Commercial • $label • $sex';
      }
      return 'Commercial • $label';
    }

    final sex = displaySexForSpecies(
      species: item['species'],
      sex: item['sex'],
      className: item['class_name'],
    );
    final animalLabel =
        '${(item['breed'] ?? '').toString()} • ${(item['variety'] ?? '').toString()} • $sex';

    final furDisplay = _buildFurDisplay(item);

    if (furDisplay != null) {
      return '$animalLabel\n${_buildClassDisplay(item)}\n$furDisplay';
    }

    return '$animalLabel\n${_buildClassDisplay(item)}';
  }

  bool _cartItemIsThreeLine(Map<String, dynamic> item) {
    if (_isMeatPenEntry(item)) return true;
    if (_isCommercialEntry(item)) return false;
    return true;
  }

  Future<void> _removeItem(String itemId) async {
    if (_cartLocked || _cancellingCheckout) return;
    try {
      await supabase.from('entry_cart_items').delete().eq('id', itemId);
      await _load();
    } catch (e) {
      setState(() => _msg = 'Remove failed: $e');
    }
  }

  Future<void> _cancelSquareCheckout() async {
    final sessionId = _activePaymentSessionId;
    if (sessionId == null || _cancellingCheckout) return;
    setState(() {
      _cancellingCheckout = true;
      _payingOnline = true;
    });
    try {
      await SquareCheckoutService.cancelUnpaidCheckout(
        cartId: widget.cartId,
        paymentSessionId: sessionId,
      );
      _squareClientAttemptKey = null;
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unpaid checkout canceled. You can now remove items or change your cart.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) {
        setState(() {
          _cancellingCheckout = false;
          _payingOnline = false;
        });
      }
    }
  }

  void _checkSquareCheckout() {
    final sessionId = _activePaymentSessionId;
    if (sessionId == null || !mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => SquarePaymentReturnScreen(
          uri: Uri(
            path: '/square-payment-return',
            queryParameters: {
              'cart_id': widget.cartId,
              'payment_session_id': sessionId,
            },
          ),
        ),
      ),
    );
  }

  void _handleStripeReturnIfPresent() {
    if (_handledStripeReturn) return;
    _handledStripeReturn = true;

    final uri = Uri.base;
    final returnCartId = (uri.queryParameters['cart_id'] ?? '').trim();
    final stripeStatus = (uri.queryParameters['stripe'] ?? '')
        .trim()
        .toLowerCase();

    if (returnCartId.isEmpty || returnCartId != widget.cartId) {
      return;
    }

    if (stripeStatus == 'success') {
      setState(() {
        _msg = null;
      });

      Future.delayed(const Duration(milliseconds: 800), () async {
        if (!mounted) return;

        await _load();
        if (!mounted) return;

        final confirmed = await showStripePaymentConfirmation(
          context,
          cartId: widget.cartId,
        );
        if (!mounted) return;
        await _load();
        if (confirmed && mounted) {
          await Navigator.of(context).push(
            MaterialPageRoute(
              settings: const RefreshLocation(RefreshPage.entries).settings(),
              builder: (_) => const MyEntriesScreen(),
            ),
          );
        }
      });
    } else if (stripeStatus == 'cancel') {
      setState(() {
        _msg = 'Stripe Checkout was canceled. Your cart is still available.';
      });
    }
  }

  Future<void> _payOnline() async {
    if (_hasActiveSquareCheckout) {
      _checkSquareCheckout();
      return;
    }
    if (_editing || _cartReviewBlocksCheckout) return;
    if (_breedScopeErrors.isNotEmpty) {
      setState(() => _msg = _breedScopeErrors.first);
      return;
    }
    if (AppSession.supportReadOnly) {
      setState(() {
        _msg = 'Online payment is disabled while viewing in support mode.';
      });
      return;
    }
    if (!_hasCheckoutItems) {
      setState(
        () => _msg =
            'Your cart is empty. If you are looking for completed entries please return to the upcoming shows tab and select Entries.',
      );
      return;
    }

    if (_items.isNotEmpty && _deadlinePassed()) {
      setState(
        () => _msg = 'Entry deadline has passed. You can’t pay for this cart.',
      );
      return;
    }

    final hasUnassigned = _items.any((it) {
      final ex = it['exhibitor_id']?.toString().trim();
      return ex == null || ex.isEmpty;
    });

    if (hasUnassigned) {
      setState(() {
        _msg =
            'One or more cart items are missing an exhibitor. Please fix before paying online.';
      });
      return;
    }

    if (_selectedOnlineProvider == null ||
        !_providerReady(_selectedOnlineProvider!)) {
      setState(() {
        _msg = 'The selected online payment processor is not available.';
      });
      return;
    }

    setState(() {
      _payingOnline = true;
      _msg = null;
      _checkoutUrl = null;
    });

    try {
      if (!await completeCartRegistrationRequirements(context, widget.cartId) ||
          !mounted) {
        return;
      }
      if (_selectedOnlineProvider == 'square') {
        await _payWithSquare();
        return;
      }
      final checkoutUrl = await StripeConnectService.createCheckoutSession(
        widget.cartId,
      );

      final uri = Uri.parse(checkoutUrl);
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.platformDefault,
        webOnlyWindowName: '_self',
      );

      if (!launched) {
        if (!mounted) return;
        setState(() {
          _checkoutUrl = checkoutUrl;
          _msg =
              'Stripe Checkout could not open automatically. Tap Open Payment Page below to continue.';
        });
        return;
      }
    } catch (e) {
      if (!mounted) return;
      final errorText = e.toString();
      final friendlyMessage =
          errorText.contains('not yet ready to accept charges') ||
              errorText.contains('Stripe account is not yet ready')
          ? 'Online payment is not available yet. The club’s Stripe setup is incomplete.'
          : 'Online payment failed: $e';

      setState(() {
        _checkoutUrl = null;
        _msg = friendlyMessage;
      });
    } finally {
      if (mounted) {
        setState(() => _payingOnline = false);
      }
    }
  }

  Future<void> _payWithSquare() async {
    _squareClientAttemptKey ??= const Uuid().v4();
    final checkout = await SquareCheckoutService.createHostedCheckout(
      cartId: widget.cartId,
      clientAttemptKey: _squareClientAttemptKey!,
    );
    final launched = await launchUrl(
      Uri.parse(checkout.checkoutUrl),
      mode: LaunchMode.platformDefault,
      webOnlyWindowName: '_self',
    );
    if (!launched && mounted) {
      setState(() {
        _checkoutUrl = checkout.checkoutUrl;
        _msg =
            'Square Checkout could not open automatically. Tap Open Payment Page below to continue.';
      });
    }
  }

  Future<void> _confirmDayOf() async {
    if (_editing ||
        AppSession.supportReadOnly ||
        !_pricingReady ||
        _cartReviewBlocksCheckout) {
      return;
    }
    if (_breedScopeErrors.isNotEmpty) {
      setState(() => _msg = _breedScopeErrors.first);
      return;
    }
    if (!_hasCheckoutItems) {
      setState(() => _msg = 'Your cart is empty.');
      return;
    }
    if (_items.isNotEmpty && _deadlinePassed()) {
      setState(
        () => _msg = 'Entry deadline has passed. You can’t submit this cart.',
      );
      return;
    }

    final hasUnassigned = _items.any((it) {
      final ex = it['exhibitor_id']?.toString().trim();
      return ex == null || ex.isEmpty;
    });
    if (hasUnassigned) {
      setState(() {
        _msg =
            'One or more cart items are missing an exhibitor. Please fix before confirming.';
      });
      return;
    }

    setState(() {
      _confirming = true;
      _msg = null;
    });

    try {
      final freeAddons =
          _items.isEmpty &&
          _exhibitorFees.isEmpty &&
          _addons.isNotEmpty &&
          _addonsTotalCents == 0;
      if (!await completeCartRegistrationRequirements(context, widget.cartId) ||
          !mounted) {
        return;
      }
      final res = _freeCart
          ? await supabase.rpc(
              'commit_free_entry_cart',
              params: {'p_cart_id': widget.cartId},
            )
          : freeAddons
          ? await supabase.rpc(
              'commit_free_addon_cart',
              params: {'p_cart_id': widget.cartId},
            )
          : await supabase.rpc(
              'commit_entry_cart_day_of',
              params: {'p_cart_id': widget.cartId},
            );

      final insertedCount = (res as num?)?.toInt() ?? 0;

      if (!mounted) return;
      final addOnsLocation = ShowLayoutScope.isUpdated(context)
          ? 'My Entries → ${widget.showName} → Contests & Add-Ons'
          : 'My Entries → Contests & Add-Ons';

      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: const Text('Registration Received'),
          content: Text(
            _addons.isNotEmpty
                ? 'Your ${insertedCount > 0 ? '$insertedCount animal entries and ' : ''}contests and add-ons have been received. View them under $addOnsLocation.${freeAddons || _freeCart ? '' : ' Your balance can be paid at the show.'}'
                : _items.isEmpty
                ? 'Your exhibitor fee is recorded and can be paid at the show.'
                : insertedCount == 1
                ? 'We have received your 1 entry. To review it, please view the Entries tab.'
                : 'We have received your $insertedCount entries. To review them, please view the Entries tab.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      setState(() => _msg = 'Confirm failed: $e');
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  String _buildExhibitorFeeLine({
    required List<Map<String, dynamic>> exhibitorItems,
    required String currency,
  }) {
    final f = _calculateFeesForItems(exhibitorItems);

    final entriesSubtotal = f['entries_subtotal'] as double;
    final furSubtotal = f['fur_subtotal'] as double;
    final showFee = f['show_fee'] as double;
    final exhibitorFee = f['exhibitor_fee'] as double;
    final discountAmount = f['discount_amount'] as double;
    final total =
        (entriesSubtotal +
        furSubtotal +
        showFee +
        exhibitorFee -
        discountAmount);
    final count = f['entry_count'] as int;
    final furCount = f['fur_count'] as int;

    final parts = <String>[
      '$count entries: ${_money(entriesSubtotal, currency: currency)}',
    ];

    if (furCount > 0) {
      parts.add(
        '$furCount Fur/Wool: ${_money(furSubtotal, currency: currency)}',
      );
    }

    if (showFee > 0) {
      parts.add('Show fees: ${_money(showFee, currency: currency)}');
    }
    for (final fee in _exhibitorFees.where(
      (fee) =>
          exhibitorItems.any((item) => item['exhibitor_id'] == fee.exhibitorId),
    )) {
      parts.add(
        '${fee.label} (once): ${_money(fee.amountCents / 100, currency: currency)}',
      );
    }

    if (discountAmount > 0) {
      parts.add('Discount: -${_money(discountAmount, currency: currency)}');
    }

    parts.add('= ${_money(total, currency: currency)}');

    return parts.join(' • ');
  }

  Widget _buildPaymentChoices() {
    final config = _paymentConfiguration;
    if (config == null) return const SizedBox.shrink();
    final readyProviders = config.providers
        .where((provider) => provider.enabled && provider.ready)
        .toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Payment', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              SegmentedButton<String>(
                segments: [
                  if (config.allowOnline)
                    const ButtonSegment(
                      value: 'online',
                      label: Text('Pay online'),
                      icon: Icon(Icons.credit_card),
                    ),
                  if (config.allowAtShow)
                    const ButtonSegment(
                      value: 'at_show',
                      label: Text('Pay at Show'),
                      icon: Icon(Icons.storefront),
                    ),
                ],
                selected: {_selectedPaymentTiming},
                onSelectionChanged: _payingOnline
                    ? null
                    : (values) => _selectPaymentTiming(values.first),
              ),
              if (_selectedPaymentTiming == 'online') ...[
                Text(
                  'Payment processor',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final provider in readyProviders)
                      ChoiceChip(
                        label: Text(
                          provider.provider == 'square'
                              ? 'Square'
                              : provider.provider == 'stripe'
                              ? 'Stripe'
                              : provider.provider,
                        ),
                        selected: _selectedOnlineProvider == provider.provider,
                        onSelected: _payingOnline
                            ? null
                            : (_) => _selectOnlineProvider(provider.provider),
                      ),
                  ],
                ),
                if (readyProviders.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'No online payment processor is currently ready.',
                    ),
                  ),
                if (_selectedOnlineProvider == 'square') ...[
                  const SizedBox(height: 10),
                  Text(
                    'You’ll be redirected to Square to securely enter your payment information.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: const Color(0xFF162C48),
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addAnotherExhibitor() async {
    if (widget.returnToEntry && Navigator.canPop(context)) {
      Navigator.pop(context, EntryCartResult.addAnotherExhibitor);
      return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        settings: RefreshLocation(
          RefreshPage.enterShow,
          showId: widget.showId,
          detail: 'additional-exhibitor',
        ).settings(),
        builder: (_) => EnterShowScreen(
          showId: widget.showId,
          showName: widget.showName,
          addingFamilyMembers: true,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _confirmDistinctMatch(Map<String, dynamic> match) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: const Text('Confirm two different animals'),
          content: Text(
            '${match['tattoo']} has matching entry details in '
            '${_sectionLabelForCart(match['section_id'])}. '
            'Only continue if these are two different animals.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Confirm Different Animals'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _reviewingMatch = true);
    try {
      await supabase.rpc(
        'confirm_distinct_cart_entry',
        params: {'p_cart_id': widget.cartId, 'p_match_key': match['match_key']},
      );
      if (mounted) await _load();
    } catch (e) {
      if (mounted) setState(() => _msg = 'Could not confirm the match. $e');
    } finally {
      if (mounted) setState(() => _reviewingMatch = false);
    }
  }

  String _sectionLabelForCart(Object? sectionId) {
    final section = _sectionById[sectionId?.toString()];
    return (section?['display_name'] ?? section?['letter'] ?? 'Section')
        .toString();
  }

  Widget _cartReviewCard({required String currency, required double? cartDue}) {
    final currencyKey = currency.toLowerCase();
    final previousDue = _submittedBalances
        .where((row) => row['currency'] == currencyKey)
        .fold<int>(0, (sum, row) => sum + (row['due_cents'] as num).toInt());
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final entry in _submittedEntries) {
      (groups[entry['exhibitor_name']?.toString() ?? 'Exhibitor'] ??= []).add(
        entry,
      );
    }
    return AppTheme.surfaceTextScope(
      context,
      child: RMCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Already submitted · ${_money(previousDue / 100, currency: currency)} due',
            ),
            for (final row in _submittedBalances)
              if (row['currency'] != currencyKey && row['due_cents'] != 0)
                Text(
                  'Already submitted · ${_money((row['due_cents'] as num) / 100, currency: row['currency'].toString())} due',
                ),
            Text(
              cartDue == null
                  ? 'This cart · calculating total'
                  : 'This cart · ${_money(cartDue, currency: currency)}',
            ),
            if (cartDue != null)
              Text(
                'Total outstanding with this cart · '
                '${_money(previousDue / 100 + cartDue, currency: currency)}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            if (_submittedEntries.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                initiallyExpanded: _submittedEntries.length <= 6,
                title: Text('Already Submitted (${_submittedEntries.length})'),
                children: [
                  for (final group in groups.entries) ...[
                    ListTile(
                      dense: true,
                      title: Text(
                        group.key,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    for (final entry in groupExhibitorEntries(
                      group.value,
                      _sectionById,
                    ).expand((rows) => rows))
                      ListTile(
                        dense: true,
                        title: Text(
                          _cartItemTitle(
                            entry,
                            _sectionLabelForCart(entry['section_id']),
                          ),
                        ),
                        subtitle: Text(_cartItemSubtitle(entry)),
                      ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _duplicateReviewCard() => AppTheme.surfaceTextScope(
    context,
    child: RMCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const RMSectionHeader(
            title: 'Review Possible Duplicates',
            subtitle: 'Remove any extra entries before submitting your cart.',
          ),
          for (final match in _duplicateMatches)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${match['tattoo']} · ${_sectionLabelForCart(match['section_id'])}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${match['exhibitor_name']} in this cart matches '
                    '${match['other_exhibitor_name']} '
                    '${match['already_submitted'] == true ? 'in an existing entry' : 'in this cart'}.',
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _cartBusy
                            ? null
                            : () => _removeItem(match['item_id'].toString()),
                        child: const Text('Remove From Cart'),
                      ),
                      if (match['already_same_animal'] != true)
                        TextButton(
                          onPressed: _cartBusy
                              ? null
                              : () => _confirmDistinctMatch(match),
                          child: const Text('These Are Different Animals'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final updated = ShowLayoutScope.isUpdated(context);
    final overallFee = _calculateFeesForItems(_items);
    final currency = overallFee['currency'] as String;
    final onlinePaymentFee = _selectedPaymentTiming == 'online'
        ? _centsToDollars(_quotePreview?.onlineFeeCents ?? 0)
        : 0.0;
    final totalDue = _selectedPaymentTiming == 'online' && _quotePreview != null
        ? _centsToDollars(_quotePreview!.amountDueCents)
        : overallFee['total'] as double;
    final grouped = _groupItemsByExhibitor();
    final hasFeeConfig =
        _feeSettings != null && _sectionFeeBySectionId.isNotEmpty;
    final freeAddons =
        _items.isEmpty &&
        _exhibitorFees.isEmpty &&
        _addons.isNotEmpty &&
        _addonsTotalCents == 0;

    return RingMasterPageShell(
      showId: widget.showId,
      title: updated ? 'Entry Cart' : widget.showName,
      subtitle: updated ? widget.showName : 'Entry Cart',
      showBackButton: true,
      actions: [
        IconButton(
          tooltip: 'Print Entry Review',
          icon: const Icon(Icons.print_outlined),
          onPressed: (_loading || _cartBusy || _loadFailed || !_pricingReady)
              ? null
              : _printEntryReview,
        ),

        if (_addonsAvailable || _addons.isNotEmpty)
          IconButton(
            tooltip: 'Contests & Add-Ons',
            icon: const Icon(Icons.confirmation_number_outlined),
            onPressed:
                (_confirming ||
                    _payingOnline ||
                    _cartLocked ||
                    _cancellingCheckout ||
                    AppSession.supportReadOnly)
                ? null
                : () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        settings: RefreshLocation(
                          RefreshPage.showAddons,
                          showId: widget.showId,
                          detail: widget.cartId,
                        ).settings(),
                        builder: (_) => ShowAddonsScreen(
                          cartId: widget.cartId,
                          showId: widget.showId,
                          showName: widget.showName,
                          openCart: false,
                        ),
                      ),
                    );
                    if (mounted) await _load();
                  },
          ),
        IconButton(
          tooltip: 'Reload',
          icon: const Icon(Icons.refresh),
          onPressed: (_confirming || _payingOnline) ? null : _load,
        ),
        IconButton(
          tooltip: 'My Entries',
          icon: const Icon(Icons.list_alt),
          onPressed: (_confirming || _payingOnline)
              ? null
              : () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      settings: const RefreshLocation(
                        RefreshPage.entries,
                      ).settings(),
                      builder: (_) => const MyEntriesScreen(),
                    ),
                  );
                },
        ),
      ],
      bottomNavigationBar:
          !_loading && !_hasActiveSquareCheckout && _hasCheckoutItems
          ? Material(
              color: AppColors.surface,
              child: AppTheme.surfaceTextScope(
                context,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: freeAddons || _freeCart
                          ? FilledButton(
                              onPressed:
                                  _confirming ||
                                      !_pricingReady ||
                                      _cartReviewBlocksCheckout ||
                                      AppSession.supportReadOnly
                                  ? null
                                  : _confirmDayOf,
                              child: Text(
                                _confirming
                                    ? 'Confirming…'
                                    : 'Confirm Free Registration',
                              ),
                            )
                          : _selectedPaymentTiming == 'online'
                          ? FilledButton.icon(
                              onPressed: _canPayOnline ? _payOnline : null,
                              icon: const Icon(Icons.credit_card),
                              label: Text(
                                _payingOnline
                                    ? 'Processing…'
                                    : _quotePreview == null
                                    ? 'Awaiting online total'
                                    : _selectedOnlineProvider == 'square'
                                    ? 'Continue to Secure Square Checkout'
                                    : 'Pay ${_money(totalDue, currency: currency)} Online',
                              ),
                            )
                          : FilledButton(
                              onPressed:
                                  (_confirming ||
                                      !_pricingReady ||
                                      _cartReviewBlocksCheckout ||
                                      AppSession.supportReadOnly ||
                                      (_items.isNotEmpty &&
                                          _deadlinePassed()) ||
                                      !_hasCheckoutItems)
                                  ? null
                                  : _confirmDayOf,
                              child: Text(
                                _confirming
                                    ? 'Confirming…'
                                    : _addons.isNotEmpty
                                    ? 'Confirm Registration (Pay at Show)'
                                    : _items.isEmpty
                                    ? 'Confirm Fee (Pay at Show)'
                                    : 'Confirm Entries (Pay at Show)',
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                if (updated && !_cartLocked && _hasCheckoutItems)
                  const Padding(
                    padding: EdgeInsets.all(AppSpacing.lg),
                    child: RMCard(
                      child: RMSectionHeader(
                        title: 'Review & Submit',
                        subtitle:
                            'Your cart is a draft until you confirm registration or complete online payment.',
                      ),
                    ),
                  ),
                if (_cartLocked)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: AppTheme.surfaceTextScope(
                      context,
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _activePaymentSessionId != null
                                  ? 'Checkout in progress'
                                  : 'Cart is no longer editable',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _hasActiveSquareCheckout
                                  ? 'Check your Square payment status before paying again. You can cancel an unpaid checkout to edit your cart.'
                                  : _activePaymentSessionId != null
                                  ? 'An unfinished checkout is holding these items. Cancel the unpaid checkout before removing entries, contests, or add-ons.'
                                  : 'Submitted or paid entries cannot be removed from this cart.',
                            ),
                            if (_hasActiveSquareCheckout) ...[
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed:
                                    _cancellingCheckout ||
                                        AppSession.supportReadOnly
                                    ? null
                                    : _checkSquareCheckout,
                                child: const Text(
                                  'Check Square Payment Status',
                                ),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed:
                                    _cancellingCheckout ||
                                        AppSession.supportReadOnly
                                    ? null
                                    : _cancelSquareCheckout,
                                icon: const Icon(Icons.edit_outlined),
                                label: Text(
                                  _cancellingCheckout
                                      ? 'Checking Square…'
                                      : 'Cancel Unpaid Checkout & Edit Cart',
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                if (AppSession.supportReadOnly)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade100,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: const Text(
                        'Support Mode — You are managing this cart while viewing as another user. Online payment remains disabled.',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                if (_msg != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.dangerBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.danger.withValues(alpha: .35),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _msg!,
                              style: const TextStyle(
                                color: AppColors.danger,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (_checkoutUrl != null) ...[
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                // Always validate/reprice, including a retry after
                                // the browser blocked opening the payment page.
                                onPressed: _payingOnline ? null : _payOnline,
                                icon: const Icon(Icons.open_in_new),
                                label: const Text('Open Payment Page'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_canAddExhibitors)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: AppTheme.surfaceTextScope(
                      context,
                      child: RMCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Choose another family member on the entry screen. '
                              'Your current entries stay in this cart.',
                            ),
                            const SizedBox(height: 8),
                            FilledButton.tonalIcon(
                              onPressed: _cartBusy
                                  ? null
                                  : _addAnotherExhibitor,
                              icon: const Icon(Icons.person_add_outlined),
                              label: const Text('Add Another Exhibitor'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (!_cartLocked && _cartReviewUnavailable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: AppTheme.surfaceTextScope(
                      context,
                      child: RMCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Could not check existing entries. Reload the cart before submitting.',
                            ),
                            TextButton(
                              onPressed: _load,
                              child: const Text('Reload Cart'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (!_cartLocked && _duplicateMatches.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: _duplicateReviewCard(),
                  ),
                if (_submittedEntries.isNotEmpty ||
                    _submittedBalances.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: _cartReviewCard(
                      currency: currency,
                      cartDue: _cartLocked
                          ? 0
                          : !_pricingReady ||
                                (_selectedPaymentTiming == 'online' &&
                                    !freeAddons &&
                                    !_freeCart &&
                                    _hasCheckoutItems &&
                                    _quotePreview == null)
                          ? null
                          : totalDue,
                    ),
                  ),
                _buildPaymentChoices(),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .05),
                          blurRadius: 10,
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.print_outlined),
                          label: const Text('Print Entry Review'),
                          onPressed:
                              (_loading ||
                                  _cartBusy ||
                                  _loadFailed ||
                                  !_pricingReady)
                              ? null
                              : _printEntryReview,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Check each entry before submitting. Use the pencil beside an animal to correct that cart line.',
                        ),
                        const SizedBox(height: 12),
                        if (_items.isEmpty && _addons.isNotEmpty)
                          const Text(
                            'Contest registrations and add-on orders follow their registration deadlines.',
                          )
                        else
                          Text(
                            _deadlinePassed()
                                ? 'Entry deadline: PASSED'
                                : 'Entry deadline: ${formatLocalDateTime(_show?['entry_close_at']?.toString())}',
                            style: TextStyle(
                              color: _deadlinePassed()
                                  ? AppColors.danger
                                  : Colors.black87,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (_items.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          CartDiscountCodes(
                            exhibitors: {
                              for (final id
                                  in _items
                                      .map((i) => i['exhibitor_id']?.toString())
                                      .whereType<String>()
                                      .toSet())
                                id: _exhibitorLabelById[id] ?? 'Exhibitor',
                            },
                            codes: _acceptedCodes,
                            disabled:
                                _loading ||
                                _payingOnline ||
                                _confirming ||
                                AppSession.supportReadOnly,
                            apply: _applyDiscountCode,
                          ),
                        ],
                        const SizedBox(height: 14),
                        Text(
                          'Overall Fees',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        !hasFeeConfig
                            ? Text(
                                'Fee settings are incomplete for this show.',
                                style: Theme.of(context).textTheme.bodySmall,
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${overallFee['entry_count']} entries = ${_money(overallFee['entries_subtotal'] as double, currency: currency)}',
                                  ),
                                  if ((overallFee['fur_count'] as int) > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '${overallFee['fur_count']} Fur/Wool add-ons = ${_money(overallFee['fur_subtotal'] as double, currency: currency)}',
                                      ),
                                    ),
                                  if ((overallFee['show_fee'] as double) > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        'Per-show fees: ${_money(overallFee['show_fee'] as double, currency: currency)}',
                                      ),
                                    ),
                                  if ((overallFee['discount_amount']
                                          as double) >
                                      0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        'Discount: '
                                        '-${_money(overallFee['discount_amount'] as double, currency: currency)}',
                                      ),
                                    ),
                                  for (final fee in _exhibitorFees)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '${fee.label} — ${_exhibitorLabelById[fee.exhibitorId] ?? 'Exhibitor'} (once per exhibitor number): ${_money(fee.amountCents / 100, currency: currency)}',
                                      ),
                                    ),
                                  if (_addons.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        'Contests & Add-Ons: ${addonMoney(_addonsTotalCents, currency)}',
                                      ),
                                    ),
                                  if (onlinePaymentFee > 0) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      '$_onlinePaymentFeeLabel: ${_money(onlinePaymentFee, currency: currency)}',
                                    ),
                                  ],
                                  if (_quotePreviewLoading) ...[
                                    const SizedBox(height: 8),
                                    const LinearProgressIndicator(),
                                    const SizedBox(height: 6),
                                    Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        'Calculating online payment total…',
                                      ),
                                    ),
                                  ],
                                  if (_quotePreviewError != null) ...[
                                    const SizedBox(height: 8),
                                    Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        _quotePreviewError!,
                                        style: const TextStyle(
                                          color: AppColors.danger,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: _quotePreviewLoading
                                          ? null
                                          : _refreshQuotePreview,
                                      child: const Text('Retry payment total'),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Text(
                                    _selectedPaymentTiming == 'online'
                                        ? (_quotePreview == null && !freeAddons
                                              ? 'Total due online: awaiting calculation'
                                              : 'Total due online: ${_money(totalDue, currency: currency)}')
                                        : 'Total due at show: ${_money(totalDue, currency: currency)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  if (onlinePaymentFee > 0) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: AppColors.navy.withValues(
                                          alpha: .05,
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: AppColors.navy.withValues(
                                            alpha: .10,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        _onlinePaymentFeeDescription,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                        const SizedBox(height: 14),
                        Text(
                          _selectedPaymentTiming == 'online' &&
                                  _selectedOnlineProvider != null &&
                                  _providerReady(_selectedOnlineProvider!)
                              ? 'Online payment available'
                              : 'Pay-at-show checkout selected',
                          style: TextStyle(
                            color:
                                _selectedPaymentTiming == 'online' &&
                                    _selectedOnlineProvider != null &&
                                    _providerReady(_selectedOnlineProvider!)
                                ? Colors.green
                                : Colors.orange.shade800,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                for (final addon in _addons)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AppTheme.surfaceTextScope(
                      context,
                      child: Card(
                        child: ListTile(
                          title: Text(
                            '${addon['name']} × ${addon['quantity']}',
                          ),
                          subtitle: Text(
                            '${_exhibitorLabelById[addon['exhibitor_id']] ?? 'Exhibitor'} • ${addonMoney((addon['quantity'] as num).toInt() * (addon['unit_price_cents'] as num).toInt(), currency)}'
                            '${addon['division'] == null ? '' : '\nDivision: ${addon['division']}'}'
                            '${addon['registration_data']?['team']?['name'] == null ? '' : '\nTeam: ${addon['registration_data']['team']['name']}'}'
                            '${addon['registration_data']?['project_title'] == null ? '' : '\nProject: ${addon['registration_data']['project_title']}'}'
                            '${addon['registration_data']?['category'] == null ? '' : '\nCategory: ${addon['registration_data']['category']}'}'
                            '${addon['registration_data']?['session_name'] == null ? '' : '\nSession: ${addon['registration_data']['session_name']}'}'
                            '${addon['animal_snapshot'] == null ? '' : '\nAnimal: ${addon['animal_snapshot']['label']}'}',
                          ),
                          trailing: IconButton(
                            tooltip: 'Remove ${addon['name']}',
                            icon: const Icon(Icons.delete_outline),
                            onPressed:
                                (_confirming ||
                                    _payingOnline ||
                                    _cartLocked ||
                                    _cancellingCheckout ||
                                    AppSession.supportReadOnly)
                                ? null
                                : () async {
                                    try {
                                      await ShowAddonService().remove(
                                        addon['id'].toString(),
                                      );
                                      if (mounted) await _load();
                                    } catch (e) {
                                      if (mounted) {
                                        setState(() => _msg = e.toString());
                                        ScaffoldMessenger.of(
                                          this.context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Unable to remove item: $e',
                                            ),
                                          ),
                                        );
                                      }
                                    }
                                  },
                          ),
                        ),
                      ),
                    ),
                  ),
                if (!_hasCheckoutItems)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(
                      child: Text(
                        'Your cart is empty.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.headerForeground),
                      ),
                    ),
                  )
                else
                  for (final entry in grouped.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: AppTheme.surfaceTextScope(
                        context,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: .04),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                          child: Column(
                            children: [
                              _ExhibitorGroupHeader(
                                exhibitorName: entry.key == '__unassigned__'
                                    ? 'Unassigned Exhibitor'
                                    : (_exhibitorLabelById[entry.key] ??
                                          'Exhibitor'),
                                feeSettingsExists: hasFeeConfig,
                                feeLine: hasFeeConfig
                                    ? _buildExhibitorFeeLine(
                                        exhibitorItems: entry.value,
                                        currency: currency,
                                      )
                                    : null,
                              ),
                              const Divider(height: 1),
                              ...entry.value.map((it) {
                                final sectionId =
                                    it['section_id']?.toString() ?? '';
                                final sec = _sectionById[sectionId];
                                final secName =
                                    (sec?['display_name'] ?? 'Section')
                                        .toString();

                                return ListTile(
                                  title: Text(
                                    _cartItemTitle(it, secName),
                                    style: const TextStyle(
                                      color: AppColors.text,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    _cartItemSubtitle(it),
                                    style: const TextStyle(
                                      color: AppColors.muted,
                                    ),
                                  ),
                                  isThreeLine: _cartItemIsThreeLine(it),
                                  trailing: Wrap(
                                    spacing: 4,
                                    children: [
                                      IconButton(
                                        tooltip: 'Edit Entry',
                                        icon: const Icon(Icons.edit_outlined),
                                        onPressed:
                                            !_canAddExhibitors || _cartBusy
                                            ? null
                                            : () => _editCartEntry(it),
                                      ),
                                      IconButton(
                                        tooltip: 'Remove',
                                        icon: const Icon(Icons.delete_outline),
                                        onPressed:
                                            !_canAddExhibitors || _cartBusy
                                            ? null
                                            : () => _removeItem(
                                                it['id'].toString(),
                                              ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                    ),
              ],
            ),
    );
  }
}

class _ExhibitorGroupHeader extends StatelessWidget {
  final String exhibitorName;
  final bool feeSettingsExists;
  final String? feeLine;

  const _ExhibitorGroupHeader({
    required this.exhibitorName,
    required this.feeSettingsExists,
    required this.feeLine,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.navy.withValues(alpha: .06),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            exhibitorName,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: AppColors.text,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (feeSettingsExists && feeLine != null) ...[
            const SizedBox(height: 4),
            Text(
              feeLine!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
