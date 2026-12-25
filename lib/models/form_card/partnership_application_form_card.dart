import 'form_card.dart';

class PartnershipApplicationFormCard extends FormCard {
  /// Wizard'da hangi kurum için başvuru yapılacağını taşır.
  final int? institutionId;
  final String? institutionName;

  const PartnershipApplicationFormCard({
    required String id,
    this.institutionId,
    this.institutionName,
  }) : super(id);
}
