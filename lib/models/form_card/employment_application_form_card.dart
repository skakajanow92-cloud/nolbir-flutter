import 'form_card.dart';

class EmploymentApplicationFormCard extends FormCard {
  final int? institutionId;
  final String? institutionName;

  const EmploymentApplicationFormCard({
    required String id,
    this.institutionId,
    this.institutionName,
  }) : super(id);
}
