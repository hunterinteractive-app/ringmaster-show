enum IsrbaMembershipPlan {
  adult('Single Adult', 1000, 1),
  couple('Married Couple', 1500, 2),
  youth('Youth', 800, 0),
  family('Family', 1500, 2),
  lifetime('Lifetime', 15000, 1);

  const IsrbaMembershipPlan(this.label, this.baseCents, this.adults);

  static const _renewalIncreaseCents = 100;

  final String label;
  final int baseCents, adults;

  int annualCents(int youths) =>
      baseCents + (this == family ? 500 * youths : 0);

  int totalCents(int years, int youths) =>
      (this == lifetime ? baseCents : annualCents(youths) * years) +
      _renewalIncreaseCents;

  int get initialYouths => this == youth || this == family ? 1 : 0;

  String get priceLabel => switch (this) {
    family =>
      '\$${totalCents(1, 0) ~/ 100} for two adults in year one, plus '
          '\$5 per youth per year. Additional years are \$${baseCents ~/ 100} for two adults.',
    lifetime => '\$${totalCents(1, 0) ~/ 100} one time',
    _ =>
      '\$${totalCents(1, 0) ~/ 100} for one year, '
          '\$${baseCents ~/ 100} per additional year',
  };
}

class IsrbaRenewal {
  const IsrbaRenewal(this.data);

  static IsrbaRenewal? fromOrder(Map<String, dynamic> order) {
    if (order['kind'] != 'extra') return null;
    final data = order['registration_data'];
    if (data is! Map<String, dynamic> || data['program'] != 'isrba') {
      return null;
    }
    return IsrbaRenewal(data);
  }

  final Map<String, dynamic> data;

  IsrbaMembershipPlan get plan =>
      IsrbaMembershipPlan.values.byName(data['plan'] as String);
  int get years => data['years'] as int;
  List<Map<String, dynamic>> get members =>
      (data['members'] as List).cast<Map<String, dynamic>>();
  String? get expiresOn => data['expires_on'] as String?;
  String get memberNames => members.map((member) => member['name']).join(', ');

  static bool isPaid(Map<String, dynamic> order) =>
      ['paid', 'overpaid'].contains(order['payment_status']);
}
