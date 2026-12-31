import '../../../core/cart/card_view_registry.dart';
import '../../../models/feed_card/feed_card.dart';
import '../../../models/product_card/product_card.dart';
import 'business_menu_card_view.dart';
import 'clinic_profile_card_view.dart';
import 'course_enrollment_card_view.dart';
import 'course_search_card_view.dart';
import 'custom_gift_order_card_view.dart';
import 'custom_jewelry_order_card_view.dart';
import 'dating_swipe_card_view.dart';
import 'doctor_appointment_card_view.dart';
import 'education_series_card_view.dart';
import 'food_item_card_view.dart';
import 'food_place_search_card_view.dart';
import 'gift_catalog_card_view.dart';
import 'gift_item_card_view.dart';
import 'health_video_call_card_view.dart';
import 'hotel_search_card_view.dart';
import 'jewelry_catalog_card_view.dart';
import 'jewelry_item_card_view.dart';
import 'messages_list_card_view.dart';
import 'netflix_feed_card_view.dart';
import 'pharmacy_grid_card_view.dart';
import 'pharmacy_item_card_view.dart';
import 'pharmacy_search_card_view.dart';
import 'popular_hotels_card_view.dart';
import 'second_hand_city_card_view.dart';
import 'second_hand_feed_card_view.dart';
import 'second_hand_listing_card_view.dart';
import 'social_feed_card_view.dart';
import 'spreadsheet_tool_card_view.dart';
import 'video_card_view.dart';
import 'product_card_view.dart';
import 'subscription_card_view.dart';
import 'bank_product_card_view.dart';
import 'insurance_product_card_view.dart';
import 'ecommerce_product_card_view.dart';
import 'product_grid_card_view.dart';
import 'ticket_search_card_view.dart';
import 'popular_routes_card_view.dart';
import 'video_feed_card_view.dart';
import 'writing_tool_card_view.dart';
import 'youtube_feed_card_view.dart';

void registerDiscoveryCardViews() {
  CardViewRegistry.register<VideoCard>(
    (context, card, isActive) =>
        VideoCardView(card: card as VideoCard, isActive: isActive),
  );
  CardViewRegistry.register<ProductCard>(
    (context, card, isActive) => ProductCardView(card: card as ProductCard),
  );
  CardViewRegistry.register<SubscriptionCard>(
    (context, card, isActive) =>
        SubscriptionCardView(card: card as SubscriptionCard),
  );
  CardViewRegistry.register<BankProductCard>(
    (context, card, isActive) =>
        BankProductCardView(card: card as BankProductCard),
  );
  CardViewRegistry.register<InsuranceProductCard>(
    (context, card, isActive) =>
        InsuranceProductCardView(card: card as InsuranceProductCard),
  );
  CardViewRegistry.register<EcommerceProductCard>(
    (context, card, isActive) =>
        EcommerceProductCardView(card: card as EcommerceProductCard),
  );
  CardViewRegistry.register<ProductGridCard>(
    (context, card, isActive) =>
        ProductGridCardView(card: card as ProductGridCard),
  );
  CardViewRegistry.register<TicketSearchCard>(
    (context, card, isActive) =>
        TicketSearchCardView(card: card as TicketSearchCard),
  );
  CardViewRegistry.register<PopularRoutesCard>(
    (context, card, isActive) =>
        PopularRoutesCardView(card: card as PopularRoutesCard),
  );
  CardViewRegistry.register<HotelSearchCard>(
    (context, card, isActive) =>
        HotelSearchCardView(card: card as HotelSearchCard),
  );
  CardViewRegistry.register<PopularHotelsCard>(
    (context, card, isActive) =>
        PopularHotelsCardView(card: card as PopularHotelsCard),
  );
  CardViewRegistry.register<FoodItemCard>(
    (context, card, isActive) => FoodItemCardView(card: card as FoodItemCard),
  );
  CardViewRegistry.register<BusinessMenuCard>(
    (context, card, isActive) =>
        BusinessMenuCardView(card: card as BusinessMenuCard),
  );
  CardViewRegistry.register<FoodPlaceSearchCard>(
    (context, card, isActive) =>
        FoodPlaceSearchCardView(card: card as FoodPlaceSearchCard),
  );
  CardViewRegistry.register<JewelryItemCard>(
    (context, card, isActive) =>
        JewelryItemCardView(card: card as JewelryItemCard),
  );
  CardViewRegistry.register<JewelryCatalogCard>(
    (context, card, isActive) =>
        JewelryCatalogCardView(card: card as JewelryCatalogCard),
  );
  CardViewRegistry.register<CustomJewelryOrderCard>(
    (context, card, isActive) =>
        CustomJewelryOrderCardView(card: card as CustomJewelryOrderCard),
  );
  CardViewRegistry.register<GiftItemCard>(
    (context, card, isActive) => GiftItemCardView(card: card as GiftItemCard),
  );
  CardViewRegistry.register<GiftCatalogCard>(
    (context, card, isActive) =>
        GiftCatalogCardView(card: card as GiftCatalogCard),
  );
  CardViewRegistry.register<CustomGiftOrderCard>(
    (context, card, isActive) =>
        CustomGiftOrderCardView(card: card as CustomGiftOrderCard),
  );
  CardViewRegistry.register<MessagesListCard>(
    (context, card, isActive) =>
        MessagesListCardView(card: card as MessagesListCard),
  );
  CardViewRegistry.register<SocialFeedCard>(
    (context, card, isActive) =>
        SocialFeedCardView(card: card as SocialFeedCard),
  );
  CardViewRegistry.register<DatingSwipeCard>(
    (context, card, isActive) =>
        DatingSwipeCardView(card: card as DatingSwipeCard),
  );
  CardViewRegistry.register<VideoFeedCard>(
    (context, card, isActive) =>
        VideoFeedCardView(card: card as VideoFeedCard, isActive: isActive),
  );
  CardViewRegistry.register<YoutubeFeedCard>(
    (context, card, isActive) =>
        YoutubeFeedCardView(card: card as YoutubeFeedCard),
  );
  CardViewRegistry.register<NetflixFeedCard>(
    (context, card, isActive) =>
        NetflixFeedCardView(card: card as NetflixFeedCard),
  );
  CardViewRegistry.register<WritingToolCard>(
    (context, card, isActive) =>
        WritingToolCardView(card: card as WritingToolCard),
  );
  CardViewRegistry.register<SpreadsheetToolCard>(
    (context, card, isActive) =>
        SpreadsheetToolCardView(card: card as SpreadsheetToolCard),
  );

  CardViewRegistry.register<CourseEnrollmentCard>(
    (context, card, isActive) =>
        CourseEnrollmentCardView(card: card as CourseEnrollmentCard),
  );
  CardViewRegistry.register<EducationSeriesCard>(
    (context, card, isActive) =>
        EducationSeriesCardView(card: card as EducationSeriesCard),
  );
  CardViewRegistry.register<CourseSearchCard>(
    (context, card, isActive) =>
        CourseSearchCardView(card: card as CourseSearchCard),
  );

  CardViewRegistry.register<DoctorAppointmentCard>(
    (context, card, isActive) =>
        DoctorAppointmentCardView(card: card as DoctorAppointmentCard),
  );
  CardViewRegistry.register<HealthVideoCallCard>(
    (context, card, isActive) =>
        HealthVideoCallCardView(card: card as HealthVideoCallCard),
  );
  CardViewRegistry.register<ClinicProfileCard>(
    (context, card, isActive) =>
        ClinicProfileCardView(card: card as ClinicProfileCard),
  );

  CardViewRegistry.register<PharmacyItemCard>(
    (context, card, isActive) =>
        PharmacyItemCardView(card: card as PharmacyItemCard),
  );
  CardViewRegistry.register<PharmacyGridCard>(
    (context, card, isActive) =>
        PharmacyGridCardView(card: card as PharmacyGridCard),
  );
  CardViewRegistry.register<PharmacySearchCard>(
    (context, card, isActive) =>
        PharmacySearchCardView(card: card as PharmacySearchCard),
  );
  CardViewRegistry.register<SecondHandListingCard>(
    (context, card, isActive) =>
        SecondHandListingCardView(card: card as SecondHandListingCard),
  );
  CardViewRegistry.register<SecondHandFeedCard>(
    (context, card, isActive) =>
        SecondHandFeedCardView(card: card as SecondHandFeedCard),
  );
  CardViewRegistry.register<SecondHandCityCard>(
    (context, card, isActive) =>
        SecondHandCityCardView(card: card as SecondHandCityCard),
  );
}
