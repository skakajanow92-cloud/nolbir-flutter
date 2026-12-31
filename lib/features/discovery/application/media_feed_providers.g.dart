// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'media_feed_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(mediaFeedRepository)
final mediaFeedRepositoryProvider = MediaFeedRepositoryProvider._();

final class MediaFeedRepositoryProvider
    extends
        $FunctionalProvider<
          MediaFeedRepository,
          MediaFeedRepository,
          MediaFeedRepository
        >
    with $Provider<MediaFeedRepository> {
  MediaFeedRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mediaFeedRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mediaFeedRepositoryHash();

  @$internal
  @override
  $ProviderElement<MediaFeedRepository> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  MediaFeedRepository create(Ref ref) {
    return mediaFeedRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MediaFeedRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MediaFeedRepository>(value),
    );
  }
}

String _$mediaFeedRepositoryHash() =>
    r'fccb94c6c927d53f14e2f145da2c14678ad77e40';

/// Post feed — sayfalama ile.

@ProviderFor(PostFeed)
final postFeedProvider = PostFeedProvider._();

/// Post feed — sayfalama ile.
final class PostFeedProvider
    extends $AsyncNotifierProvider<PostFeed, List<SocialPost>> {
  /// Post feed — sayfalama ile.
  PostFeedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'postFeedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$postFeedHash();

  @$internal
  @override
  PostFeed create() => PostFeed();
}

String _$postFeedHash() => r'994af7a624369d2e11ec2b80e06295d82f4ecc6b';

/// Post feed — sayfalama ile.

abstract class _$PostFeed extends $AsyncNotifier<List<SocialPost>> {
  FutureOr<List<SocialPost>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<List<SocialPost>>, List<SocialPost>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<SocialPost>>, List<SocialPost>>,
              AsyncValue<List<SocialPost>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Reel feed — sayfalama ile.

@ProviderFor(ReelFeed)
final reelFeedProvider = ReelFeedProvider._();

/// Reel feed — sayfalama ile.
final class ReelFeedProvider
    extends $AsyncNotifierProvider<ReelFeed, List<FeedVideoItem>> {
  /// Reel feed — sayfalama ile.
  ReelFeedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'reelFeedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$reelFeedHash();

  @$internal
  @override
  ReelFeed create() => ReelFeed();
}

String _$reelFeedHash() => r'c130c28e15e0ef25e5960e57546ad08cb7e40301';

/// Reel feed — sayfalama ile.

abstract class _$ReelFeed extends $AsyncNotifier<List<FeedVideoItem>> {
  FutureOr<List<FeedVideoItem>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<List<FeedVideoItem>>, List<FeedVideoItem>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<FeedVideoItem>>, List<FeedVideoItem>>,
              AsyncValue<List<FeedVideoItem>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Story feed.

@ProviderFor(storyFeed)
final storyFeedProvider = StoryFeedProvider._();

/// Story feed.

final class StoryFeedProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<StoryItem>>,
          List<StoryItem>,
          FutureOr<List<StoryItem>>
        >
    with $FutureModifier<List<StoryItem>>, $FutureProvider<List<StoryItem>> {
  /// Story feed.
  StoryFeedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'storyFeedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$storyFeedHash();

  @$internal
  @override
  $FutureProviderElement<List<StoryItem>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<StoryItem>> create(Ref ref) {
    return storyFeed(ref);
  }
}

String _$storyFeedHash() => r'caaaf8503faf77c26cf9e5576de8163733399ccb';
