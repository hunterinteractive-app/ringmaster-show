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

class ShowFeesSetup {
  const ShowFeesSetup(this.status, [this.details = const []]);

  final ShowFeesSetupStatus status;
  final List<String> details;
}

class ShowFeesSetupService {
  ShowFeesSetupService._();

  static Future<ShowFeesSetup> load(String showId) async {
    final client = ringMasterClient;
    final sections = await client
        .from('show_sections')
        .select('id,created_at')
        .eq('show_id', showId)
        .eq('is_enabled', true);
    if (sections.isEmpty) {
      return const ShowFeesSetup(ShowFeesSetupStatus.pricesNeeded);
    }

    final fees = await client
        .from('show_section_fee_settings')
        .select('section_id,fee_per_entry,fee_per_show,fur_fee,updated_at')
        .inFilter('section_id', sections.map((row) => row['id']).toList());
    final bySection = {for (final row in fees) row['section_id']: row};
    if (!sections.every(
      (section) => _hasPrice(section, bySection[section['id']]),
    )) {
      return const ShowFeesSetup(ShowFeesSetupStatus.pricesNeeded);
    }

    final configuration = await ShowPaymentConfigurationService.load(showId);
    final savedPayment = await client
        .from('show_payment_settings')
        .select('payment_mode,updated_by')
        .eq('show_id', showId)
        .maybeSingle();
    final (
      savedMode,
      allowsOnline,
      timing,
    ) = switch (configuration.paymentTimingMode) {
      'pay_at_show_only' => ('pay_day_of_show', false, 'Pay at Show'),
      'online_only' => ('pay_online', true, 'Pay Online'),
      _ => ('online_or_day_of_show', true, 'Both (Pay at Show or Pay Online)'),
    };
    if (savedPayment?['payment_mode'] != savedMode ||
        (!allowsOnline && savedPayment?['updated_by'] == null)) {
      return const ShowFeesSetup(ShowFeesSetupStatus.timingNeeded);
    }

    if (allowsOnline &&
        !configuration.providers.any(
          (provider) =>
              provider.provider == configuration.defaultOnlineProvider &&
              provider.enabled &&
              provider.ready,
        )) {
      return const ShowFeesSetup(ShowFeesSetupStatus.processorNeeded);
    }

    final show = await client
        .from('shows')
        .select('online_payment_fee_mode')
        .eq('id', showId)
        .single();
    final feeHandling = show['online_payment_fee_mode'] == 'pass_to_exhibitor'
        ? 'Passed to exhibitors'
        : 'Club absorbs';

    final readyProviders = configuration.providers
        .where((provider) => provider.ready)
        .map((provider) => provider.provider)
        .toList();
    final processors = readyProviders.map((provider) {
      final label = showPaymentProviderLabel(provider);
      return allowsOnline &&
              readyProviders.length > 1 &&
              provider == configuration.defaultOnlineProvider
          ? '$label (default)'
          : label;
    });

    return ShowFeesSetup(ShowFeesSetupStatus.complete, [
      'Payment timing: $timing',
      'Online fee: $feeHandling',
      'Linked processor: ${processors.isEmpty ? 'None ready' : processors.join(', ')}',
    ]);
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
