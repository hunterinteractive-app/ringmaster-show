// Run with flutter test --platform chrome test/admin_audit_log_contrast_test.dart.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/admin_audit_log_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://audit-fixture.invalid',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final rows = switch (request.url.path.split('/').last) {
          'get_show_qr_correction_audit_log' => [
            {
              'animal_name': 'Juniper',
              'tattoo': 'J5',
              'field_name': 'tattoo',
              'old_value': 'J4',
              'new_value': 'J5',
              'reason': 'Confirmed ear number',
              'approved_by_role': 'secretary',
              'created_at': '2026-12-04T16:00:00Z',
            },
          ],
          'get_show_qr_writer_activity' => [
            {
              'result_entered_by_name': 'Jordan Writer',
              'result_entered_at': '2026-12-04T16:00:00Z',
              'breed': 'Mini Rex',
              'tattoo': 'J5',
            },
          ],
          final path => throw StateError(
            'Unexpected audit fixture route $path',
          ),
        };
        return http.Response(
          jsonEncode(rows),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  void expectContrast(Color foreground, Color background) {
    final lightness = Color.alphaBlend(
      foreground,
      background,
    ).computeLuminance();
    final surface = background.computeLuminance();
    final ratio = lightness > surface
        ? (lightness + .05) / (surface + .05)
        : (surface + .05) / (lightness + .05);
    expect(ratio, greaterThanOrEqualTo(4.5));
  }

  Color textColor(WidgetTester tester, String label) {
    final richText = find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText() == label,
      description: 'rendered text "$label"',
    );
    expect(richText, findsOneWidget);
    return tester.widget<RichText>(richText).text.style!.color!;
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets('Audit Log maintains readable contrast at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const AdminAuditLogScreen(
            showId: 'fixture',
            showName: 'Example Specialty Show',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final header = tester.widget<AppBar>(find.byType(AppBar));
      final tabs = tester.widget<TabBar>(find.byType(TabBar));
      expectContrast(tabs.labelColor!, header.backgroundColor!);
      expectContrast(tabs.unselectedLabelColor!, header.backgroundColor!);
      expectContrast(textColor(tester, '1 override'), AppColors.bg);
      expectContrast(
        textColor(tester, 'Scroll horizontally to view all table columns.'),
        AppColors.bg,
      );
      expectContrast(textColor(tester, 'Download CSV'), AppColors.bg);
      expectContrast(textColor(tester, 'Clear filters'), AppColors.surface);

      final table = find.byType(DataTable);
      final tableSurface = tester.widget<Card>(
        find.ancestor(of: table, matching: find.byType(Card)),
      );
      expectContrast(textColor(tester, 'When'), tableSurface.color!);
      final rowColor = tester
          .widget<DataTable>(table)
          .rows
          .single
          .color!
          .resolve({})!;
      expectContrast(textColor(tester, 'Juniper'), rowColor);

      await tester.tap(find.text('Start date'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      final dateContext = tester.element(find.byType(DatePickerDialog));
      final dateTheme = Theme.of(dateContext);
      final cancelLabel = MaterialLocalizations.of(
        dateContext,
      ).cancelButtonLabel;
      expectContrast(
        textColor(tester, cancelLabel),
        dateTheme.colorScheme.surface,
      );
      await tester.tap(find.text(cancelLabel));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'no matching log');
      await tester.pumpAndSettle();
      expectContrast(
        textColor(
          tester,
          'No QR correction overrides match the current filters.',
        ),
        AppColors.surface,
      );
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(find.byType(DataTable), findsOneWidget);

      await tester.tap(find.text('Writers'));
      await tester.pumpAndSettle();
      expectContrast(textColor(tester, 'Jordan Writer'), AppColors.surface);
      await tester.tap(find.text('Jordan Writer'));
      await tester.pumpAndSettle();
      expectContrast(textColor(tester, 'Ear numbers'), AppColors.surface);
      expect(tester.takeException(), isNull);
    });
  }
}
