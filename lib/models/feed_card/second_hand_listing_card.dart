import 'base.dart';
import '../second_hand.dart';

class SecondHandListingCard extends FeedCard {
  final SecondHandListing listing;
  const SecondHandListingCard({required String id, required this.listing}) : super(id);
}