import 'ringmaster_backend.dart';
import 'show_payment_configuration_service.dart';

enum ShowFeesSetupStatus {
  pricesNeeded('Save entry prices for each enabled section.'),
  timingNeeded('Save how exhibitors will pay.'),
  processorNeeded('Set up the default online payment processor.'),
  complete('Setup complete');

  const ShowFeesSetupStatus(this.label);

  final String label;
}

class ShowFeesSetupService {
  ShowFeesSetupService._();

  static Future<ShowFeesSetupStatus> load(String showId) async {
    final client = ringMasterClient;
    final sections = await client
        .from('show_sections')
        .select('id,created_at')
        .eq('show_id', showId)
        .eq('is_enabled', true);
    if (sections.isEmpty) return ShowFeesSetupStatus.pricesNeeded;

    final fees = await client
        .from('show_section_fee_settings')
        .select('section_id,fee_per_entry,fee_per_show,fur_fee,updated_at')
        .inFilter('section_id', sections.map((row) => row['id']).toList());
    final bySection = {for (final row in fees) row['section_id']: row};
    if (!sections.every(
      (section) => _hasPrice(section, bySection[section['id']]),
    )) {
      return ShowFeesSetupStatus.pricesNeeded;
    }

    final configuration = await ShowPaymentConfigurationService.load(showId);
    final savedPayment = await client
        .from('show_payment_settings')
        .select('payment_mode,updated_by')
        .eq('show_id', showId)
        .maybeSingle();
    final (savedMode, allowsOnline) = switch (configuration.paymentTimingMode) {
      'pay_at_show_only' => ('pay_day_of_show', false),
      'online_only' => ('pay_online', true),
      _ => ('online_or_day_of_show', true),
    };
    if (savedPayment?['payment_mode'] != savedMode ||
        (!allowsOnline && savedPayment?['updated_by'] == null)) {
      return ShowFeesSetupStatus.timingNeeded;
    }

    if (allowsOnline &&
        !configuration.providers.any(
          (provider) =>
              provider.provider == configuration.defaultOnlineProvider &&
              provider.enabled &&
              provider.ready,
        )) {
      return ShowFeesSetupStatus.processorNeeded;
    }

    return ShowFeesSetupStatus.complete;
  }

  static bool _hasPrice(
    Map<String, dynamic> section,
    Map<String, dynamic>? fee,
  ) {
    if (fee == null) return false;
    final prices = [
      num.tryParse('${fee['fee_per_entry']}'),
      num.tryParse('${fee['fee_per_show'] ?? 0}'),
      num.tryParse('${fee['fur_fee']}'),
    ];
    if (prices.any((price) => price == null || !price.isFinite || price < 0)) {
      return false;
    }
    if (prices.any((price) => price! > 0)) return true;

    // The new-section trigger gives unsaved zero fees the section's creation
    // timestamp. A later fee save also confirms an intentionally free section.
    final createdAt = DateTime.tryParse('${section['created_at']}');
    final updatedAt = DateTime.tryParse('${fee['updated_at']}');
    return createdAt != null &&
        updatedAt != null &&
        !updatedAt.isAtSameMomentAs(createdAt);
  }
}
