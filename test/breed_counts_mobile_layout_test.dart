import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ringmaster_show/screens/admin/entries_by_breed_section_table.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

void main() {
  final sections = [
    for (final kind in ['open', 'youth'])
      for (final letter in ['A', 'B', 'C', 'D'])
        {'id': '$kind-$letter', 'kind': kind, 'letter': letter},
  ];
  final furRows = [
    for (final className in ['Senior', 'Fur / Wool'])
      {
        'section_id': 'open-A',
        'exhibitor_id': 'fur-exhibitor',
        'species': 'rabbit',
        'breed': 'American Chinchilla',
        'variety': 'Black',
        'class_name': className,
        'sex': 'Doe',
        'is_fur': true,
      },
  ];
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final loader = FontLoader('Roboto')
      ..addFont(
        File(
          'assets/fonts/NotoSans-Regular.ttf',
        ).readAsBytes().then(ByteData.sublistView),
      );
    await loader.load();
    if (const bool.fromEnvironment('BREED_COUNTS_SCREENSHOTS')) {
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(
          File(
            '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ).readAsBytes().then(ByteData.sublistView),
        );
      await iconLoader.load();
    }
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode({
            'sections': sections,
            'rows': [
              if (jsonDecode(request.body)['p_show_id'] != 'fur-only')
                for (final breed in [
                  'American Chinchilla',
                  'Mini Rex',
                  'Netherland Dwarf',
                  'Rex',
                ])
                  for (final section in sections)
                    for (var i = 0; i < 3; i++)
                      {
                        'entry_id': '$breed-${section['id']}-$i',
                        'section_id': section['id'],
                        'exhibitor_id': 'ex$i',
                        'species': 'rabbit',
                        'breed': breed,
                        'variety': 'Black',
                        'class_name': 'Senior',
                        'sex': i == 0 ? 'Doe' : 'Buck',
                        'is_fur': false,
                      },
              ...furRows,
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  for (final config in [
    (320.0, 568.0, 1.0, false),
    (390.0, 844.0, 1.0, false),
    (430.0, 932.0, 1.0, false),
    (320.0, 568.0, 1.5, true),
    (1280.0, 900.0, 1.0, true),
  ]) {
    testWidgets(
      'breed counts scroll at ${config.$1}px scale ${config.$3} exports ${config.$4}',
      (tester) async {
        tester.view.physicalSize = Size(config.$1, config.$2);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final captureKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              debugShowCheckedModeBanner: false,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(config.$3)),
                child: Column(
                  children: [
                    Expanded(child: child!),
                    const Material(
                      color: AppColors.surface,
                      child: SizedBox(
                        height: 24,
                        child: Center(
                          child: Text(
                            'Version 1.00.44',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => Scaffold(
                          appBar: AppBar(
                            title: const Text(
                              'Breed Counts - Southern Adirondack',
                            ),
                          ),
                          body: EntriesByBreedSectionTable(
                            showId: 'fixture',
                            showName: 'Southern Adirondack',
                            title: 'Breed Counts',
                            showExportButton: config.$4,
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Open counts'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open counts'));
        await tester.runAsync(() async {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 150));
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Entry Totals'), findsOneWidget);
        expect(find.text('98 entries · 4 exhibitors'), findsOneWidget);
        if (config.$1 == 390) {
          expect(find.text('Open A: 5/4'), findsOneWidget);
        }
        final furFilter = find.widgetWithText(
          SwitchListTile,
          'Exclude Fur/Wool',
        );
        expect(tester.widget<SwitchListTile>(furFilter).value, isFalse);
        final labelContext = tester.element(find.text('Exclude Fur/Wool'));
        expect(DefaultTextStyle.of(labelContext).style.color, AppColors.text);
        final filterSurface = find
            .ancestor(of: furFilter, matching: find.byType(Material))
            .first;
        expect(tester.widget<Material>(filterSurface).color, AppColors.surface);
        await tester.tap(furFilter);
        await tester.pumpAndSettle();
        expect(find.text('96 entries · 3 exhibitors'), findsOneWidget);
        if (config.$1 == 390) {
          expect(find.text('Open A: 5/4'), findsNothing);
          expect(find.text('Open A: 3/3'), findsWidgets);
        }
        final activeFilter = tester.widget<SwitchListTile>(furFilter);
        expect(activeFilter.value, isTrue);
        expect(activeFilter.activeTrackColor, AppColors.secondaryButton);
        expect(activeFilter.activeThumbColor, AppColors.surface);
        await tester.tap(furFilter);
        await tester.pumpAndSettle();
        expect(find.text('98 entries · 4 exhibitors'), findsOneWidget);
        if (config.$1 >= 600) {
          tester.view.physicalSize = Size(config.$1, 480);
          await tester.pumpAndSettle();
          final scrollbar = tester.widget<RawScrollbar>(
            find.byType(RawScrollbar),
          );
          expect(scrollbar.thumbVisibility, isTrue);
          expect(scrollbar.interactive, isTrue);
          final scroll = tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position;
          expect(scroll.maxScrollExtent, greaterThan(0));
          await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
          await tester.pumpAndSettle();
          final pageOffset = scroll.pixels;
          expect(pageOffset, greaterThan(0));
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
          final lineOffset = scroll.pixels;
          expect(lineOffset, lessThan(pageOffset));
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          expect(scroll.pixels, closeTo(pageOffset, 1));
          await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
          await tester.pumpAndSettle();
          expect(scroll.pixels, 0);
          final viewport = tester.getRect(find.byType(CustomScrollView));
          await tester.dragFrom(
            viewport.topRight + const Offset(-4, 20),
            const Offset(0, 110),
          );
          await tester.pumpAndSettle();
          expect(scroll.pixels, greaterThan(0));
          scroll.jumpTo(0);
          tester.view.physicalSize = Size(config.$1, config.$2);
          await tester.pumpAndSettle();
        }
        if (config.$1 < 600) {
          final totals = tester.widget<ExpansionTile>(
            find
                .ancestor(
                  of: find.text('Entry Totals'),
                  matching: find.byType(ExpansionTile),
                )
                .first,
          );
          expect(totals.initiallyExpanded, isFalse);
        }
        Future<void> capture(String suffix) async {
          if (!const bool.fromEnvironment('BREED_COUNTS_SCREENSHOTS')) return;
          await tester.runAsync(() async {
            final image =
                await (captureKey.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: 2);
            final bytes = await image.toByteData(format: ImageByteFormat.png);
            final dir = Directory(
              Platform.environment['BREED_COUNTS_SCREENSHOT_DIR'] ??
                  '/tmp/ringmaster-jennifer-review',
            )..createSync(recursive: true);
            await File(
              '${dir.path}/phone-${config.$1.toInt()}-${config.$3}-$suffix.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        await capture('initial');
        if (const bool.fromEnvironment('BREED_COUNTS_SCREENSHOTS')) {
          await tester.tap(furFilter);
          await tester.pumpAndSettle();
          await capture('fur-excluded');
          await tester.tap(furFilter);
          await tester.pumpAndSettle();
        }
        await tester.scrollUntilVisible(
          find.text('American Chinchilla').hitTestable(),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('American Chinchilla'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Black').first,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Black').first);
        await tester.pumpAndSettle();
        final table = find.byType(DataTable).first;
        await tester.ensureVisible(table);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // Header and summary must scroll away, leaving the viewport for details.
        if (config.$1 < 600) {
          expect(find.text('Entry Totals').hitTestable(), findsNothing);
        }
        expect(find.text('Age / Sex Class'), findsWidgets);
        await capture('expanded');
        expect(tester.takeException(), isNull);
      },
      variant: config.$1 >= 600
          ? TargetPlatformVariant({TargetPlatform.windows})
          : const DefaultTestVariant(),
    );
  }

  testWidgets('export view can restore counts after excluding all Fur/Wool', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(
          body: EntriesByBreedSectionTable(
            showId: 'fur-only',
            showName: 'Fixture',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final furFilter = find.widgetWithText(SwitchListTile, 'Exclude Fur/Wool');
    expect(find.text('2 entries · 1 exhibitors'), findsOneWidget);
    await tester.tap(furFilter);
    await tester.pumpAndSettle();
    expect(find.text('0 entries · 0 exhibitors'), findsOneWidget);
    expect(find.text('No entries match this filter.'), findsOneWidget);
    for (final label in ['CSV', 'PDF']) {
      final button = find.ancestor(
        of: find.text(label),
        matching: find.bySubtype<TextButton>(),
      );
      expect(tester.widget<TextButton>(button).onPressed, isNull);
    }

    await tester.tap(furFilter);
    await tester.pumpAndSettle();
    expect(find.text('2 entries · 1 exhibitors'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
