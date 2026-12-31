import 'base.dart';
import '../second_hand.dart';

class SecondHandProfileCard extends FeedCard implements Collectible {
  final List<SecondHandListing> listings;

  const SecondHandProfileCard({required String id, this.listings = const []})
      : super(id);

  @override
  (String, String) toCollectionPreview() => ("İkinci El İlanlarım", "");
}