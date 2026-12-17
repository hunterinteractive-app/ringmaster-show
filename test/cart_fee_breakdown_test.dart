import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ringmaster_show/screens/cart_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

Future<void> initializeFeeCart({
  int officeFeeCents = 1000,
  int perShowFeeCents = 0,
  int exhibitors = 1,
  bool pendingCheckout = false,
  bool cancellationFails = false,
  bool includeExistingEntries = false,
  bool includeSkeinEntry = false,
  void Function(Map<String, dynamic>)? onCartEdit,
}) async {
  var checkoutPending = pendingCheckout;
  final edits = <String, dynamic>{};
  var confirmedDistinct = false;
  final addonItems = <Map<String, dynamic>>[
    {
      'id': 'contest',
      'exhibitor_id': 'exhibitor0',
      'name': 'Rabbit/Cavy Showmanship',
      'quantity': 1,
      'unit_price_cents': 500,
    },
    {
      'id': 'pass',
      'exhibitor_id': 'exhibitor0',
      'name': 'Livestock Season Pass',
      'quantity': 1,
      'unit_price_cents': 5000,
    },
    if (includeSkeinEntry)
      {
        'id': 'skein',
        'exhibitor_id': 'exhibitor0',
        'name': 'Wool, Skein & Garment',
        'quantity': 1,
        'unit_price_cents': 500,
        'config_snapshot': {'report_format': 'narbc_wsg'},
        'registration_data': {
          'category': 'Skein A1 · Fine',
          'project_title': 'Lace shawl',
        },
        'answers': {'wsg_fiber_content': 'English Angora, white'},
      },
  ];
  int addonsTotal() => addonItems.fold(
    0,
    (sum, item) => sum + (item['unit_price_cents'] as int),
  );
  int total() =>
      (800 + officeFeeCents + perShowFeeCents) * exhibitors + addonsTotal();
  SharedPreferences.setMockInitialValues({});
  await Supabase.initialize(
    url: 'https://cart-fixture.invalid',
    publishableKey: 'test',
    authOptions: const FlutterAuthClientOptions(
      autoRefreshToken: false,
      detectSessionInUri: false,
      localStorage: EmptyLocalStorage(),
    ),
    httpClient: MockClient((req) async {
      final path = req.url.path;
      Object? data = [];
      if (path.endsWith('/entry_carts')) {
        data = {
          'status': 'active',
          'payment_status': checkoutPending ? 'pending' : 'unpaid',
          'payment_provider': 'square',
          'active_payment_session_id': checkoutPending ? 'attempt' : null,
        };
      } else if (path.endsWith('/square-cancel-checkout')) {
        if (cancellationFails) {
          return http.Response(
            jsonEncode({'error': 'Square has a payment in progress.'}),
            400,
            headers: {'content-type': 'application/json'},
          );
        }
        checkoutPending = false;
        data = {'cancelled': true};
      } else if (path.endsWith('/remove_cart_addon')) {
        if (checkoutPending) throw StateError('Cannot edit a locked cart');
        final id = jsonDecode(req.body)['p_selection_id'];
        addonItems.removeWhere((item) => item['id'] == id);
      } else if (path.endsWith('/shows')) {
        data = {
          'id': 'show',
          'name': 'Fee Breakdown Preview',
          'start_date': '2099-11-12',
          'entry_close_at': '2099-11-11T23:30:00Z',
          'online_payment_fee_mode': 'absorb',
        };
      } else if (path.endsWith('/show_fee_settings')) {
        data = {'currency': 'USD', 'fee_per_entry': 8};
      } else if (path.endsWith('/show_sections')) {
        data = [
          {
            'id': 'section',
            'kind': 'youth',
            'letter': 'A',
            'display_name': 'Youth Cavy',
          },
        ];
      } else if (path.endsWith('/show_section_fee_settings')) {
        data = [
          {
            'section_id': 'section',
            'fee_per_entry': 8,
            'fee_per_show': perShowFeeCents / 100,
            'fur_fee': 0,
          },
        ];
      } else if (path.endsWith('/breeds')) {
        data = [
          {
            'id': 'peruvian',
            'name': 'Peruvian',
            'species': 'cavy',
            'class_system': 'four',
          },
        ];
      } else if (path.endsWith('/edit_entry_cart_item')) {
        final payload = Map<String, dynamic>.from(jsonDecode(req.body));
        onCartEdit?.call(payload);
        edits.addAll(Map<String, dynamic>.from(payload['p_changes']));
        data = null;
      } else if (path.endsWith('/entry_cart_items')) {
        data = List.generate(
          exhibitors,
          (i) => {
            'id': 'item$i',
            'exhibitor_id': 'exhibitor$i',
            'section_id': 'section',
            'animal_id': 'animal$i',
            'species': 'cavy',
            'breed': 'Peruvian',
            'variety': 'Black',
            'sex': 'boar',
            'tattoo': 'A$i',
            'class_name': 'Senior',
            'is_fur': false,
            if (i == 0) ...edits,
          },
        );
      } else if (path.endsWith('/exhibitors')) {
        data = List.generate(
          exhibitors,
          (i) => {'id': 'exhibitor$i', 'showing_name': 'Exhibitor ${i + 1}'},
        );
      } else if (path.endsWith('/get_show_checkout_options')) {
        data = {
          'payment_timing_mode': 'online_only',
          'allow_online': true,
          'allow_at_show': false,
          'require_online_payment': true,
          'default_online_provider': 'square',
          'providers': [
            {'provider': 'square', 'enabled': true, 'ready': true},
          ],
        };
      } else if (path.endsWith('/get_show_addons')) {
        data = {'items': []};
      } else if (path.endsWith('/get_cart_addons')) {
        data = addonItems;
      } else if (path.endsWith('/get_entry_cart_review')) {
        data = {
          'entries': includeExistingEntries
              ? [
                  {
                    'id': 'prior-entry',
                    'exhibitor_id': 'prior-exhibitor',
                    'exhibitor_name': 'Previously Submitted Family Member',
                    'section_id': 'section',
                    'tattoo': 'A0',
                    'breed': 'Peruvian',
                    'variety': 'Black',
                    'sex': 'boar',
                    'class_name': 'Senior',
                    'is_fur': false,
                  },
                ]
              : [],
          'balances': includeExistingEntries
              ? [
                  {'currency': 'usd', 'due_cents': 500},
                ]
              : [],
          'matches': includeExistingEntries
              ? [
                  {
                    'match_key': 'match-1',
                    'item_id': 'item0',
                    'section_id': 'section',
                    'tattoo': 'A0',
                    'exhibitor_name': 'Exhibitor 1',
                    'other_exhibitor_name':
                        'Previously Submitted Family Member',
                    'already_submitted': true,
                    'already_same_animal': false,
                    'confirmed': confirmedDistinct,
                  },
                ]
              : [],
        };
      } else if (path.endsWith('/confirm_distinct_cart_entry')) {
        expect(jsonDecode(req.body)['p_match_key'], 'match-1');
        confirmedDistinct = true;
        data = {};
      } else if (path.endsWith('/get_cart_exhibitor_fees')) {
        data = officeFeeCents == 0
            ? []
            : List.generate(
                exhibitors,
                (i) => {
                  'exhibitor_id': 'exhibitor$i',
                  'label': 'Office Fee',
                  'amount_cents': officeFeeCents,
                },
              );
      } else if (path.endsWith('/entry_cart_discounts')) {
        data = {
          'codes': [],
          'balances': List.generate(
            exhibitors,
            (i) => {
              'exhibitor_id': 'exhibitor$i',
              'entries_subtotal_cents': 800,
              // The backend combines both fees in this subtotal.
              'show_fee_subtotal_cents': officeFeeCents + perShowFeeCents,
              'fee_snapshot': officeFeeCents == 0
                  ? {}
                  : {'exhibitor_fee_cents': officeFeeCents},
              'discount_cents': 0,
              'balance_due_cents':
                  800 +
                  officeFeeCents +
                  perShowFeeCents +
                  (i == 0 ? addonsTotal() : 0),
            },
          ),
        };
      } else if (path.endsWith('/payment-quote-preview')) {
        data = {
          'provider': 'square',
          'currency': 'usd',
          'base_total_cents': total(),
          'online_processing_fee_cents': 0,
          'amount_due_cents': total(),
        };
      }
      return http.Response(
        jsonEncode(data),
        200,
        headers: {'content-type': 'application/json'},
        request: req,
      );
    }),
  );
  if (pendingCheckout) {
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token': 'cart-fixture',
        'token_type': 'bearer',
        'user': {
          'id': 'fixture-owner',
          'aud': 'authenticated',
          'created_at': '2026-01-01T00:00:00Z',
          'app_metadata': {},
          'user_metadata': {},
        },
      }),
    );
  }
}

void main() {
  Future<void> openCart(
    WidgetTester tester, {
    int officeFeeCents = 1000,
    int perShowFeeCents = 0,
    int exhibitors = 1,
    bool pendingCheckout = false,
    bool cancellationFails = false,
    bool includeExistingEntries = false,
    bool launchedFromEntry = false,
    bool includeSkeinEntry = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(
      () => initializeFeeCart(
        officeFeeCents: officeFeeCents,
        perShowFeeCents: perShowFeeCents,
        exhibitors: exhibitors,
        pendingCheckout: pendingCheckout,
        cancellationFails: cancellationFails,
        includeExistingEntries: includeExistingEntries,
        includeSkeinEntry: includeSkeinEntry,
      ),
    );
    addTearDown(() => Supabase.instance.dispose());
    final cart = CartScreen(
      cartId: 'cart',
      showId: 'show',
      showName: 'Fee Breakdown Preview',
      returnToEntry: launchedFromEntry,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: launchedFromEntry
            ? Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      final result = await Navigator.push<Object?>(
                        context,
                        MaterialPageRoute(builder: (_) => cart),
                      );
                      expect(result, EntryCartResult.addAnotherExhibitor);
                    },
                    child: const Text('Review Cart'),
                  ),
                ),
              )
            : cart,
      ),
    );
    if (launchedFromEntry) await tester.tap(find.text('Review Cart'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('the cart identifies a Skein entry by class and fiber', (
    tester,
  ) async {
    await openCart(tester, includeSkeinEntry: true);
    final skein = find.widgetWithText(ListTile, 'Wool, Skein & Garment × 1');
    await tester.scrollUntilVisible(
      skein,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.textContaining('Skein A1 · Fine\nEnglish Angora, white'),
      findsOneWidget,
    );
    expect(find.textContaining('Lace shawl'), findsNothing);
  });

  testWidgets(
    'cart edit saves one snapshot and refreshes review without submitting or paying',
    (tester) async {
      Map<String, dynamic>? request;
      await tester.runAsync(
        () => initializeFeeCart(onCartEdit: (v) => request = v),
      );
      addTearDown(() => Supabase.instance.dispose());
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const CartScreen(
            cartId: 'cart',
            showId: 'show',
            showName: 'Show',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Print Entry Review'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byTooltip('Edit Entry'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit Entry'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Tattoo / ear number'),
        'FIXED',
      );
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      expect(request?['p_cart_id'], 'cart');
      expect(request?['p_item_id'], 'item0');
      expect(request?['p_changes'], {'tattoo': 'FIXED'});
      expect(request?['p_expected']['tattoo'], 'A0');
      expect(find.textContaining('FIXED'), findsWidgets);
      expect(find.text('Edit Cart Entry'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone cart reviews a family match and separates the totals', (
    tester,
  ) async {
    await openCart(tester, includeExistingEntries: true);
    expect(find.text('Review Possible Duplicates'), findsOneWidget);
    expect(find.text('Add Another Exhibitor'), findsOneWidget);
    final differentAnimals = find.text('These Are Different Animals');
    await tester.ensureVisible(differentAnimals);
    await tester.pumpAndSettle();
    await tester.tap(differentAnimals.hitTestable());
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    final theme = Theme.of(tester.element(dialog));
    final foreground = theme.colorScheme.onSurface.computeLuminance();
    final background = AppColors.surface.computeLuminance();
    expect((background + .05) / (foreground + .05), greaterThanOrEqualTo(4.5));
    await tester.tap(find.text('Confirm Different Animals'));
    await tester.pumpAndSettle();
    expect(find.text('Review Possible Duplicates'), findsNothing);
    expect(find.text('Already Submitted (1)'), findsOneWidget);
    expect(find.text('Previously Submitted Family Member'), findsOneWidget);
    expect(find.text(r'This cart · $73.00'), findsOneWidget);
    expect(
      find.text(r'Total outstanding with this cart · $78.00'),
      findsOneWidget,
    );
    final checkout = find.text('Continue to Secure Square Checkout');
    expect(checkout.hitTestable(), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.ancestor(
              of: checkout,
              matching: find.byWidgetPredicate(
                (widget) => widget is FilledButton,
              ),
            ),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'add another exhibitor returns to entry selection with the cart intact',
    (tester) async {
      await openCart(tester, launchedFromEntry: true);
      await tester.tap(find.text('Add Another Exhibitor'));
      await tester.pumpAndSettle();
      expect(find.text('Review Cart'), findsOneWidget);
    },
  );

  testWidgets('cancel unpaid checkout then remove both add-ons and reprice', (
    tester,
  ) async {
    await openCart(tester, pendingCheckout: true);
    expect(find.text('Checkout in progress'), findsOneWidget);
    expect(find.text('Check Square Payment Status'), findsOneWidget);
    expect(find.text('Continue to Secure Square Checkout'), findsNothing);
    await tester.tap(find.text('Cancel Unpaid Checkout & Edit Cart'));
    await tester.pumpAndSettle();
    expect(find.text('Checkout in progress'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    for (final name in ['Rabbit/Cavy Showmanship', 'Livestock Season Pass']) {
      await tester.scrollUntilVisible(
        find.byTooltip('Remove $name'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byTooltip('Remove $name'));
      await tester.pumpAndSettle();
      expect(find.text('$name × 1'), findsNothing);
    }
    await tester.scrollUntilVisible(
      find.text(r'Total due online: $18.00'),
      -250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(r'Total due online: $18.00'), findsOneWidget);
    expect(find.textContaining('Contests & Add-Ons:'), findsNothing);
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('failed cancellation keeps items protected and shows feedback', (
    tester,
  ) async {
    await openCart(tester, pendingCheckout: true, cancellationFails: true);
    await tester.tap(find.text('Cancel Unpaid Checkout & Edit Cart'));
    await tester.pumpAndSettle();
    expect(find.text('Checkout in progress'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byTooltip('Remove Livestock Season Pass'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) =>
                  w is IconButton &&
                  w.tooltip == 'Remove Livestock Season Pass',
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets(
    'office fee is listed once and the quoted total stays 73 dollars',
    (tester) async {
      await openCart(tester);
      expect(find.textContaining('Per-show fees:'), findsNothing);
      expect(
        find.text(
          r'Office Fee — Exhibitor 1 (once per exhibitor number): $10.00',
        ),
        findsOneWidget,
      );
      expect(find.text('Contests & Add-Ons: USD 55.00'), findsOneWidget);
      expect(find.text(r'Total due online: $73.00'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining(r'1 entries: $8.00'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text(r'1 entries: $8.00 • Office Fee (once): $10.00 • = $18.00'),
        findsOneWidget,
      );
      // Display-only verification: never invoke checkout or a real payment.
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets('genuine per-show fee remains separate from the office fee', (
    tester,
  ) async {
    await openCart(tester, perShowFeeCents: 500);
    expect(find.text(r'Per-show fees: $5.00'), findsOneWidget);
    expect(find.text(r'Total due online: $78.00'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining(r'1 entries: $8.00'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text(
        r'1 entries: $8.00 • Show fees: $5.00 • Office Fee (once): $10.00 • = $23.00',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('shows without an office fee retain their per-show fee', (
    tester,
  ) async {
    await openCart(tester, officeFeeCents: 0, perShowFeeCents: 500);
    expect(find.text(r'Per-show fees: $5.00'), findsOneWidget);
    expect(find.textContaining('Office Fee'), findsNothing);
    expect(find.text(r'Total due online: $68.00'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining(r'1 entries: $8.00'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text(r'1 entries: $8.00 • Show fees: $5.00 • = $13.00'),
      findsOneWidget,
    );
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('each exhibitor gets only their own one-time office fee', (
    tester,
  ) async {
    await openCart(tester, exhibitors: 2);
    expect(find.textContaining('Per-show fees:'), findsNothing);
    expect(
      find.text(
        r'Office Fee — Exhibitor 1 (once per exhibitor number): $10.00',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        r'Office Fee — Exhibitor 2 (once per exhibitor number): $10.00',
      ),
      findsOneWidget,
    );
    expect(find.text(r'Total due online: $91.00'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Exhibitor 2'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text(r'1 entries: $8.00 • Office Fee (once): $10.00 • = $18.00'),
      findsNWidgets(2),
    );
    await tester.pump(const Duration(minutes: 5));
  });
}
