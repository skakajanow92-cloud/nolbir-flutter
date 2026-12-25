import '../../../core/cart/card_view_registry.dart';
import '../../../core/cart/profile_module_order.dart';
import '../../../models/feed_card/feed_card.dart';
import 'institution_formation_card_view.dart';
import 'partnership_application_card_view.dart';
import 'employment_application_card_view.dart';

void registerInstitutionCardViews() {
  CardViewRegistry.register<InstitutionFormationCard>(
    (context, card, isActive) => const InstitutionFormationCardView(),
  );
  CardViewRegistry.register<PartnershipApplicationCard>(
    (context, card, isActive) => const PartnershipApplicationCardView(),
  );
  CardViewRegistry.register<EmploymentApplicationCard>(
    (context, card, isActive) => const EmploymentApplicationCardView(),
  );
  ProfileModuleOrder.register<InstitutionFormationCard>();
  ProfileModuleOrder.register<PartnershipApplicationCard>();
  ProfileModuleOrder.register<EmploymentApplicationCard>();
}