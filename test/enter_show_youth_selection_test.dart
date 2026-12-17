@TestOn('browser')
library;

import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;
import 'package:flutter/rendering.dart';
import 'package:ringmaster_show/widgets/exhibitor_builder_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ringmaster_show/screens/cart_screen.dart';
import 'package:ringmaster_show/screens/enter_show_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

void main() {
  final captureKey = GlobalKey();
  const owner = 'aaaaaaaa-0000-4000-8000-000000000001';
  var youthAvailable = true;
  var groupYouth = false;
  var meatPenOnly = false;
  var commercialClasses = false;
  var unknownCommercialDob = false;
  String? secondMeatPenExhibitorType;
  final savedPens = <Map<String, dynamic>>[];
  final savedAnimalEntries = <Map<String, dynamic>>[];
  final cartItemDeletes = <Uri>[];
  final writes = <String>[];
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://youth-fixture.invalid',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((req) async {
        final path = req.url.path.split('/').last;
        if (req.method != 'GET' &&
            !req.url.path.contains('/rpc/') &&
            path != 'animal-sync') {
          writes.add(path);
        }
        Object? data = [];
        if (path == 'shows') {
          data = {
            'id': 'show',
            'start_date': '2099-12-01',
            'owner_user_id': 'secretary',
            'entry_open_at': '2020-01-01',
            'entry_close_at': '2099-11-30',
          };
        }
        if (path == 'get_show_addons') data = {'items': []};
        if (path == 'show_payment_settings' || path == 'entry_carts') {
          data = null;
        }
        if (meatPenOnly && path == 'entry_carts') {
          data = {'id': 'meat-cart'};
        }
        if (meatPenOnly && path == 'entry_cart_items' && req.method == 'POST') {
          final rows = (jsonDecode(req.body) as List)
              .cast<Map<String, dynamic>>();
          savedPens.addAll(rows);
          data = rows;
        }
        if (commercialClasses && path == 'entry_carts') {
          data = {'id': 'mixed-cart'};
        }
        if (commercialClasses && path == 'entry_cart_items') {
          if (req.method == 'POST') {
            final rows = (jsonDecode(req.body) as List)
                .cast<Map<String, dynamic>>();
            savedAnimalEntries.addAll(rows);
            data = rows;
          } else if (req.method == 'DELETE') {
            cartItemDeletes.add(req.url);
          } else {
            data = savedAnimalEntries;
          }
        }
        if (commercialClasses && path == 'show_commercial_classes') {
          data = [
            {
              'class_code': 'roaster',
              'display_name': 'Roasters',
              'is_enabled': true,
            },
            {
              'class_code': 'stewer',
              'display_name': 'Stewers',
              'is_enabled': true,
            },
            if (unknownCommercialDob)
              {
                'class_code': 'single_fryer',
                'display_name': 'Single Fryers',
                'is_enabled': true,
              },
          ];
        }
        if (meatPenOnly && path == 'show_commercial_classes') {
          data = [
            {
              'class_code': 'meat_pen',
              'display_name': 'Meat Pens',
              'is_enabled': true,
            },
          ];
        }
        if (path == 'meat_pen_registration_enabled') data = meatPenOnly;
        if (path == 'meat_pen_breeds') {
          data = [
            {'id': 'cal', 'name': 'Californian'},
          ];
        }
        if (meatPenOnly && path == 'varieties') {
          data = [
            {'id': 'standard', 'name': 'Standard'},
          ];
        }
        if (path == 'breeds') {
          data = [
            {
              'id': 'rex',
              'name': 'Rex',
              'species': 'rabbit',
              'class_system': 'four',
              'is_active': true,
            },
          ];
        }
        if (path == 'exhibitors') {
          data = [
            {'id': 'adult', 'showing_name': 'Adult Exhibitor', 'type': 'adult'},
            if (youthAvailable) ...[
              {
                'id': 'youth-1',
                'showing_name': 'Youth One',
                'type': groupYouth ? 'group' : 'youth',
                'group_shows_as_youth': groupYouth,
              },
              if (!meatPenOnly || secondMeatPenExhibitorType != null)
                {
                  'id': 'youth-2',
                  'showing_name': 'Youth Two',
                  'type': secondMeatPenExhibitorType ?? 'youth',
                },
            ],
          ];
        }
        if (path == 'show_sections') {
          data = [
            for (final kind in meatPenOnly ? ['youth'] : ['open', 'youth'])
              for (final letter in meatPenOnly ? ['A'] : ['A', 'B'])
                {
                  'id': '$kind-$letter',
                  'kind': kind,
                  'letter': letter,
                  'is_enabled': true,
                  'breed_scope':
                      meatPenOnly ||
                          (commercialClasses && kind == 'open' && letter == 'A')
                      ? 'meat_only'
                      : 'all',
                  'allow_meat_classes': commercialClasses,
                  'sort_order': 0,
                },
          ];
        }
        if (path == 'animals') {
          data = [
            {
              'id': 'rabbit',
              'species': 'rabbit',
              'name': 'Sample Rabbit',
              'tattoo': 'T1',
              'breed': 'Rex',
              'variety': 'Black',
              'sex': 'Buck',
              'birth_date': unknownCommercialDob
                  ? null
                  : commercialClasses
                  ? '2099-08-01'
                  : '2098-01-01',
              'is_dob_unknown': unknownCommercialDob,
            },
          ];
        }
        return http.Response(
          jsonEncode(data),
          200,
          request: req,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    String encode(Object o) =>
        base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
    final exp =
        DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/
        1000;
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token':
            '${encode({'alg': 'HS256'})}.${encode({'sub': owner, 'exp': exp, 'role': 'authenticated'})}.fixture',
        'refresh_token': 'fixture',
        'token_type': 'bearer',
        'expires_at': exp,
        'expires_in': 7200,
        'user': {
          'id': owner,
          'aud': 'authenticated',
          'created_at': '2026-01-01T00:00:00Z',
          'app_metadata': {},
          'user_metadata': {},
        },
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  Future<void> mount(WidgetTester tester, double width) async {
    writes.clear();
    await tester.runAsync(() async {
      const font = String.fromEnvironment('YOUTH_FONT_BASE64');
      if (font.isNotEmpty) {
        final previous = ui_web.TestEnvironment.instance;
        ui_web.TestEnvironment.setUp(
          ui_web.TestEnvironment(
            ignorePlatformMessages: previous.ignorePlatformMessages,
            disableFontFallbacks: previous.disableFontFallbacks,
            keepSemanticsDisabledOnUpdate:
                previous.keepSemanticsDisabledOnUpdate,
            defaultToTestUrlStrategy: previous.defaultToTestUrlStrategy,
          ),
        );
        addTearDown(() => ui_web.TestEnvironment.setUp(previous));
        const icons = String.fromEnvironment('YOUTH_ICONS_BASE64');
        if (icons.isNotEmpty) {
          await ui.loadFontFromList(
            base64Decode(icons),
            fontFamily: 'MaterialIcons',
          );
        }
        await ui.loadFontFromList(base64Decode(font), fontFamily: 'Roboto');
      }
    });
    tester.view.physicalSize = Size(width, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const EnterShowScreen(
            showId: 'show',
            showName: 'Youth Selection Fixture',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (!const bool.fromEnvironment('YOUTH_SCREENSHOT')) return;
    await tester.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      // Synthetic fixture only; optional local visual QA, never customer data.
      // ignore: avoid_print
      print('YOUTH_PNG_$name:${base64Encode(bytes!.buffer.asUint8List())}');
      image.dispose();
    });
  }

  Finder exhibitorField() => find.byWidgetPredicate(
    (w) =>
        w is DropdownButtonFormField<String> &&
        (w.key?.toString().contains('entry-exhibitor') ?? false),
  );
  Future<void> section(WidgetTester tester, String label) async {
    final chip = find.widgetWithText(FilterChip, label);
    if (chip.evaluate().isEmpty) {
      final list = find
          .descendant(
            of: find.byType(EnterShowScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(chip, -250, scrollable: list);
    }
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder target) async {
    expect(target, findsOneWidget);
    await Scrollable.ensureVisible(tester.element(target), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> chooseCommercialRabbit(WidgetTester tester, String label) async {
    await tapVisible(tester, find.text('Add $label Using Rabbit'));
    await tapVisible(
      tester,
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.text('Sample Rabbit (T1)'),
      ),
    );
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'Youth A/B keeps eligible exhibitor and reaches review at $width',
      (tester) async {
        youthAvailable = true;
        groupYouth = false;
        await mount(tester, width);
        expect(
          tester.state<FormFieldState<String>>(exhibitorField()).value,
          'adult',
        );
        await section(tester, 'Youth A');
        expect(
          tester.state<FormFieldState<String>>(exhibitorField()).value,
          'youth-1',
        );
        expect(
          find.text(
            'Youth sections selected. Only youth exhibitors may be used.',
          ),
          findsNothing,
        );
        expect(
          find.text(
            'Youth sections selected. Please choose a youth exhibitor.',
          ),
          findsNothing,
        );
        final notice = find.text(
          'Youth exhibitor selected. Choose your animals below.',
        );
        expect(notice, findsOneWidget);
        await Scrollable.ensureVisible(
          tester.element(exhibitorField()),
          alignment: .5,
        );
        await tester.pumpAndSettle();
        if (width == 390) await capture(tester, 'valid');
        final text = tester.widget<Text>(notice);
        final color = text.style!.color!;
        final luminance = color.computeLuminance();
        expect(
          (AppColors.surface.computeLuminance() + .05) / (luminance + .05),
          greaterThanOrEqualTo(4.5),
        );
        await Scrollable.ensureVisible(
          tester.element(exhibitorField()),
          alignment: .5,
        );
        await tester.pumpAndSettle();
        await tester.tap(exhibitorField());
        await tester.pumpAndSettle();
        expect(find.text('Adult Exhibitor'), findsNothing);
        await tester.tap(find.text('Youth Two').last);
        await tester.pumpAndSettle();
        await section(tester, 'Youth B');
        expect(
          tester.state<FormFieldState<String>>(exhibitorField()).value,
          'youth-2',
        );
        final animal = find.byType(Checkbox).first;
        await tester.ensureVisible(animal);
        await tester.tap(animal);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add Selected to Cart'));
        await tester.pumpAndSettle();
        expect(find.text('Review Entry Summary'), findsOneWidget);
        expect(find.text('Exhibitor: Youth Two'), findsOneWidget);
        expect(find.text('Sections selected: 2'), findsOneWidget);
        if (width == 390) await capture(tester, 'review');
        expect(writes, isEmpty);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('adult-only household cannot use youth and recovers on Open', (
    tester,
  ) async {
    youthAvailable = false;
    groupYouth = false;
    await mount(tester, 390);
    await section(tester, 'Youth A');
    expect(
      tester.state<FormFieldState<String>>(exhibitorField()).value,
      isNull,
    );
    expect(
      find.text('Add a youth exhibitor to enter Youth sections.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Add Selected to Cart'));
    await tester.pumpAndSettle();
    expect(find.text('Select an exhibitor.'), findsOneWidget);
    await capture(tester, 'validation');
    expect(find.text('Review Entry Summary'), findsNothing);
    expect(writes, isEmpty);
    await section(tester, 'Youth A');
    await section(tester, 'Open A');
    expect(
      tester.state<FormFieldState<String>>(exhibitorField()).value,
      'adult',
    );
    expect(
      find.text('Add a youth exhibitor to enter Youth sections.'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('new youth exhibitor stays selected after refresh and rebuild', (
    tester,
  ) async {
    youthAvailable = false;
    groupYouth = false;
    await mount(
      tester,
      const bool.fromEnvironment('YOUTH_SCREENSHOT') ? 390 : 1200,
    );
    await section(tester, 'Youth A');
    final add = find.widgetWithText(OutlinedButton, 'Add Exhibitor');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byType(ExhibitorBuilderDialog), findsOneWidget);
    await capture(tester, 'add_exhibitor');
    final scroll = find.descendant(
      of: find.byType(ExhibitorBuilderDialog),
      matching: find.byType(SingleChildScrollView),
    );
    await tester.drag(scroll, const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Simulate the dialog returning a saved record; no live records are written.
    youthAvailable = true;
    Navigator.of(
      tester.element(find.byType(ExhibitorBuilderDialog)),
    ).pop({'id': 'youth-2'});
    await tester.pumpAndSettle();
    expect(
      tester.state<FormFieldState<String>>(exhibitorField()).value,
      'youth-2',
    );
    await section(tester, 'Youth B');
    expect(
      tester.state<FormFieldState<String>>(exhibitorField()).value,
      'youth-2',
    );
    expect(writes, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets('youth group remains eligible', (tester) async {
    youthAvailable = true;
    groupYouth = true;
    await mount(tester, 390);
    await section(tester, 'Youth A');
    expect(
      tester.state<FormFieldState<String>>(exhibitorField()).value,
      'youth-1',
    );
    expect(
      find.text('Youth exhibitor selected. Choose your animals below.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a Roaster in Open A can enter a breed class in Open B', (
    tester,
  ) async {
    commercialClasses = true;
    youthAvailable = true;
    groupYouth = false;
    addTearDown(() {
      commercialClasses = false;
      savedAnimalEntries.clear();
      cartItemDeletes.clear();
    });
    await mount(tester, 390);

    void expectReadable(Finder dialog, Finder text) {
      final surface = Theme.of(
        tester.element(dialog),
      ).dialogTheme.backgroundColor!;
      final context = tester.element(text);
      final foreground =
          tester.widget<Text>(text).style?.color ??
          DefaultTextStyle.of(context).style.color!;
      expect(surface, AppColors.surface);
      expect(
        (surface.computeLuminance() + .05) /
            (foreground.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
    }

    await section(tester, 'Open A');
    await tapVisible(tester, exhibitorField());
    await tapVisible(tester, find.text('Youth One').last);
    await chooseCommercialRabbit(tester, 'Roasters');
    final roaster = find.widgetWithText(AlertDialog, 'Add Roasters');
    final roasterSections = find.text('Sections: Open A');
    expectReadable(roaster, roasterSections);
    expectReadable(roaster, find.text('Cancel'));
    await capture(tester, 'roaster_sections');
    await tapVisible(tester, find.widgetWithText(FilledButton, 'Add'));
    expect(savedAnimalEntries.single['section_id'], 'open-A');
    expect(savedAnimalEntries.single['class_name'], 'Roasters');

    await chooseCommercialRabbit(tester, 'Roasters');
    expect(roaster, findsNothing);
    expect(find.text('Already in the cart for Open A.'), findsOneWidget);

    await section(tester, 'Open A');
    await section(tester, 'Youth A');
    await chooseCommercialRabbit(tester, 'Roasters');
    expect(roaster, findsNothing);
    expect(find.textContaining('Conflicts with Open A.'), findsWidgets);

    await section(tester, 'Youth A');
    await section(tester, 'Open B');
    await chooseCommercialRabbit(tester, 'Stewers');
    final stewer = find.widgetWithText(AlertDialog, 'Add Stewers');
    expect(find.text('Sections: Open B'), findsOneWidget);
    await tapVisible(tester, find.widgetWithText(FilledButton, 'Add'));
    expectReadable(stewer, find.textContaining('Stewer failed age check.'));
    await capture(tester, 'stewer_validation');
    await tapVisible(tester, find.widgetWithText(TextButton, 'Cancel'));

    await section(tester, 'Open A');
    final animal = find.byType(Checkbox).first;
    expect(tester.widget<Checkbox>(animal).onChanged, isNotNull);
    await tapVisible(tester, animal);
    await tapVisible(tester, find.text('Add Selected to Cart'));
    expect(find.text('Review Entry Summary'), findsOneWidget);
    expect(find.text('Sections selected: 1'), findsOneWidget);
    expect(find.text('• Open B'), findsOneWidget);
    expectReadable(
      find.widgetWithText(AlertDialog, 'Review Entry Summary'),
      find.text('• Open B'),
    );
    await capture(tester, 'mixed_breed_review');
    await tapVisible(tester, find.widgetWithText(FilledButton, 'Add to Cart'));

    expect(cartItemDeletes, isEmpty);
    expect(savedAnimalEntries.map((row) => row['animal_id']), [
      'rabbit',
      'rabbit',
    ]);
    expect(savedAnimalEntries.map((row) => row['exhibitor_id']), [
      'youth-1',
      'youth-1',
    ]);
    expect(savedAnimalEntries.map((row) => row['section_id']), [
      'open-A',
      'open-B',
    ]);
    expect(savedAnimalEntries.map((row) => row['class_name']), [
      'Roasters',
      'Junior',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one rabbit can enter three commercial classes in Open B', (
    tester,
  ) async {
    commercialClasses = true;
    unknownCommercialDob = true;
    addTearDown(() {
      commercialClasses = false;
      unknownCommercialDob = false;
      savedAnimalEntries.clear();
      cartItemDeletes.clear();
    });
    await mount(tester, 390);
    await section(tester, 'Open B');

    const labels = ['Roasters', 'Stewers', 'Single Fryers'];
    for (final label in labels) {
      await chooseCommercialRabbit(tester, label);
      expect(find.widgetWithText(AlertDialog, 'Add $label'), findsOneWidget);
      expect(find.text('Sections: Open B'), findsOneWidget);
      await tapVisible(tester, find.widgetWithText(FilledButton, 'Add'));
    }

    await chooseCommercialRabbit(tester, 'Single Fryers');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Already in the cart for Open B.'), findsOneWidget);
    expect(
      tester.widget<Checkbox>(find.byType(Checkbox).first).onChanged,
      isNotNull,
    );
    expect(savedAnimalEntries.map((row) => row['class_name']), [
      for (final label in labels) '$label • DOB verify',
    ]);
    for (final entry in savedAnimalEntries) {
      expect(entry['animal_id'], 'rabbit');
      expect(entry['exhibitor_id'], 'adult');
      expect(entry['section_id'], 'open-B');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('meat pen dialog saves two exhibitors in the same cart on mobile', (
    tester,
  ) async {
    meatPenOnly = true;
    youthAvailable = true;
    groupYouth = false;
    savedPens.clear();
    addTearDown(() {
      meatPenOnly = false;
      secondMeatPenExhibitorType = null;
      savedPens.clear();
    });
    await mount(tester, 390);
    await section(tester, 'Youth A');

    final penDialog = find.widgetWithText(AlertDialog, 'Add Meat Pen');
    Finder inPen(Finder finder) =>
        find.descendant(of: penDialog, matching: finder);
    final penExhibitor = inPen(find.byType(DropdownButtonFormField<String>));
    Future<void> tapVisible(Finder finder) async {
      expect(finder, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> fillPen() async {
      final fields = inPen(find.byType(TextField));
      await tester.enterText(fields.at(0), 'Calif');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Californian').last);
      await tester.pumpAndSettle();
      await tester.enterText(fields.at(1), 'Standard');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Standard').last);
      await tester.pumpAndSettle();
      await tapVisible(inPen(find.text('Tattoos not yet assigned')));
    }

    Future<void> savePen() async {
      await tester.tap(inPen(find.text('Save')));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpAndSettle();
    }

    final addMeatPen = find.text('Add Meat Pens');
    await tapVisible(addMeatPen);
    expect(tester.state<FormFieldState<String>>(penExhibitor).value, 'youth-1');
    final background = Theme.of(
      tester.element(penDialog),
    ).dialogTheme.backgroundColor!;
    void expectReadable(Color foreground) {
      expect(
        (background.computeLuminance() + .05) /
            (foreground.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
    }

    expectReadable(
      DefaultTextStyle.of(
        tester.element(inPen(find.text('Youth One')).last),
      ).style.color!,
    );
    await fillPen();
    await savePen();
    expect(savedPens.single['exhibitor_id'], 'youth-1');
    expect(find.text('Meat Pen added to cart for Youth One.'), findsOneWidget);

    await tapVisible(find.byTooltip('View Cart'));
    Navigator.of(
      tester.element(find.byType(CartScreen)),
    ).pop(EntryCartResult.addAnotherExhibitor);
    await tester.pumpAndSettle();
    expect(
      tester.state<FormFieldState<String>>(exhibitorField()).value,
      isNull,
    );

    await tester.scrollUntilVisible(
      addMeatPen,
      150,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapVisible(addMeatPen);
    expect(tester.state<FormFieldState<String>>(penExhibitor).value, isNull);
    await tapVisible(inPen(find.text('Add Exhibitor')));
    final builder = find.byType(ExhibitorBuilderDialog);
    final type = find
        .descendant(
          of: builder,
          matching: find.byType(DropdownButtonFormField<String>),
        )
        .first;
    expect(tester.state<FormFieldState<String>>(type).value, 'youth');
    await capture(tester, 'meat_pen_add_exhibitor');

    // Use the saved response to exercise the nested dialog's reload and selection.
    secondMeatPenExhibitorType = 'adult';
    Navigator.of(tester.element(builder)).pop({'id': 'youth-2'});
    await tester.pumpAndSettle();
    expect(tester.state<FormFieldState<String>>(penExhibitor).value, isNull);
    expect(
      inPen(
        find.text(
          'The new exhibitor must be active and set up as Youth for these sections.',
        ),
      ),
      findsOneWidget,
    );
    await savePen();
    final validation = inPen(
      find.text('Choose an exhibitor for this meat pen.'),
    );
    expect(validation, findsOneWidget);
    expectReadable(tester.widget<Text>(validation).style!.color!);
    await tester.ensureVisible(validation);
    await tester.pumpAndSettle();
    await capture(tester, 'meat_pen_validation');
    expect(savedPens, hasLength(1));

    await tapVisible(inPen(find.text('Add Exhibitor')));
    secondMeatPenExhibitorType = 'youth';
    Navigator.of(tester.element(builder)).pop({'id': 'youth-2'});
    await tester.pumpAndSettle();
    expect(tester.state<FormFieldState<String>>(penExhibitor).value, 'youth-2');
    await tapVisible(penExhibitor);
    expect(find.text('Adult Exhibitor'), findsNothing);
    await tester.tap(find.text('Youth Two').last);
    await tester.pumpAndSettle();
    await capture(tester, 'meat_pen_exhibitor');
    await fillPen();
    await savePen();

    expect(savedPens.map((pen) => pen['exhibitor_id']), ['youth-1', 'youth-2']);
    expect(savedPens.map((pen) => pen['cart_id']).toSet(), {'meat-cart'});
    expect(savedPens.map((pen) => pen['section_id']).toSet(), {'youth-A'});
    expect(
      savedPens.every((pen) => (pen['meat_pen_tattoos'] as List).isEmpty),
      isTrue,
    );
    expect(find.text('Meat Pen added to cart for Youth Two.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
