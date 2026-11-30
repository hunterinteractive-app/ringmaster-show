import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/utils/entry_change_deadlines.dart';
import 'package:ringmaster_show/widgets/entry_change_deadline_fields.dart';

void main() {
  testWidgets('date and time cascade from the selected field at phone width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final preview = Platform.environment['ENTRY_DEADLINES_PREVIEW'];
    if (preview != null) {
      final font = FontLoader('Roboto')
        ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
      await font.load();
    }
    var deadlines = <EntryChangeField, EntryChangeDeadline>{
      EntryChangeField.earNumber: (date: DateTime(2026, 12, 31), time: null),
    };
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('deadline-preview'),
        child: MaterialApp(
          theme: AppTheme.onGradientTheme(AppTheme.lightTheme),
          home: Scaffold(
            backgroundColor: AppColors.pageBackground,
            body: Builder(
              builder: (context) => Padding(
                padding: const EdgeInsets.all(16),
                child: Material(
                  color: AppColors.surface,
                  child: AppTheme.surfaceTextScope(
                    context,
                    child: StatefulBuilder(
                      builder: (_, setState) => EntryChangeDeadlineFields(
                        deadlines: deadlines,
                        initialDate: DateTime(2027, 1, 1),
                        onChanged: (value) => setState(() => deadlines = value),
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

    final labels = EntryChangeField.values
        .map((field) => tester.getTopLeft(find.text(field.label)).dy)
        .toList();
    expect(labels, orderedEquals([...labels]..sort()));
    expect(labels.toSet(), hasLength(5));
    expect(find.textContaining('End of day'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey(EntryChangeField.breed)));
    await tester.pumpAndSettle();
    final pickerContext = tester.element(find.byType(DatePickerDialog));
    await tester.tap(
      find.byTooltip(
        MaterialLocalizations.of(pickerContext).inputDateModeButtonLabel,
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byType(TextFormField);
    await tester.enterText(field, '13/99/2027');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Invalid format.'), findsOneWidget);
    final theme = Theme.of(tester.element(field));
    double contrast(Color a, Color b) {
      final l1 = a.computeLuminance();
      final l2 = b.computeLuminance();
      return l1 > l2 ? (l1 + .05) / (l2 + .05) : (l2 + .05) / (l1 + .05);
    }

    final background = theme.datePickerTheme.backgroundColor!;
    expect(
      contrast(theme.datePickerTheme.headerForegroundColor!, background),
      greaterThan(4.5),
    );
    expect(
      contrast(theme.inputDecorationTheme.errorStyle!.color!, background),
      greaterThan(4.5),
    );
    expect(contrast(AppColors.secondaryButton, background), greaterThan(4.5));
    expect(contrast(theme.colorScheme.primary, background), greaterThan(4.5));
    expect(
      contrast(theme.colorScheme.onPrimary, theme.colorScheme.primary),
      greaterThan(4.5),
    );

    await tester.enterText(field, '01/01/2027');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(deadlines, hasLength(1));

    Future<Finder> openTimeInput() async {
      final dialog = find.byType(TimePickerDialog);
      final context = tester.element(dialog);
      await tester.tap(
        find.byTooltip(
          MaterialLocalizations.of(context).inputTimeModeButtonLabel,
        ),
      );
      await tester.pumpAndSettle();
      return find.descendant(of: dialog, matching: find.byType(TextFormField));
    }

    var timeFields = await openTimeInput();
    await tester.enterText(timeFields.last, '99');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final timeTheme = Theme.of(tester.element(timeFields.first));
    final timeBackground = timeTheme.timePickerTheme.backgroundColor!;
    expect(
      contrast(timeTheme.textTheme.bodySmall!.color!, timeBackground),
      greaterThan(4.5),
    );
    final timeError = MaterialLocalizations.of(
      tester.element(timeFields.first),
    ).invalidTimeLabel;
    expect(find.text(timeError), findsOneWidget);
    expect(
      contrast(timeTheme.colorScheme.error, timeBackground),
      greaterThan(4.5),
    );
    expect(
      contrast(AppColors.secondaryButton, timeBackground),
      greaterThan(4.5),
    );

    if (preview != null) {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('deadline-preview')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        File(preview).writeAsBytesSync(png.buffer.asUint8List());
        image.dispose();
      });
    }
    await tester.enterText(timeFields.first, '9');
    await tester.enterText(timeFields.last, '15');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final first = (
      date: DateTime(2027, 1, 1),
      time: const TimeOfDay(hour: 21, minute: 15),
    );
    expect(deadlines.values, everyElement(first));
    expect(deadlines, hasLength(5));

    await tester.tap(find.byKey(const ValueKey(EntryChangeField.sex)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('23'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    timeFields = await openTimeInput();
    await tester.enterText(timeFields.first, '10');
    await tester.enterText(timeFields.last, '30');
    await tester.tap(find.text('AM'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final later = (
      date: DateTime(2027, 1, 23),
      time: const TimeOfDay(hour: 10, minute: 30),
    );
    expect(deadlines[EntryChangeField.breed], first);
    expect(deadlines[EntryChangeField.variety], first);
    expect(deadlines[EntryChangeField.entryClass], first);
    expect(deadlines[EntryChangeField.sex], later);
    expect(deadlines[EntryChangeField.earNumber], later);

    await tester.tap(find.byKey(const ValueKey(EntryChangeField.breed)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('12'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deadlines[EntryChangeField.breed], first);
    expect(deadlines[EntryChangeField.earNumber], later);

    await tester.tap(find.byTooltip('Clear Ear Number deadline'));
    expect(deadlines[EntryChangeField.earNumber], isNull);
    expect(deadlines[EntryChangeField.sex], later);
    expect(tester.takeException(), isNull);
  });
}
