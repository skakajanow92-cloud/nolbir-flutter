import '../../../core/forms/form_view_registry.dart';
import '../../../models/form_card/form_card.dart';
import 'institution_formation_wizard_view.dart';
import 'partnership_application_wizard_view.dart';
import 'employment_application_wizard_view.dart';

void registerInstitutionFormViews() {
  FormViewRegistry.register<InstitutionFormationFormCard>(
    (context, form) => const InstitutionFormationWizardView(),
  );
  FormViewRegistry.register<PartnershipApplicationFormCard>(
    (context, form) => PartnershipApplicationWizardView(
      form: form as PartnershipApplicationFormCard,
    ),
  );
  FormViewRegistry.register<EmploymentApplicationFormCard>(
    (context, form) => EmploymentApplicationWizardView(
      form: form as EmploymentApplicationFormCard,
    ),
  );
}