// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'moderation_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(moderationRepository)
final moderationRepositoryProvider = ModerationRepositoryProvider._();

final class ModerationRepositoryProvider
    extends
        $FunctionalProvider<
          ModerationRepository,
          ModerationRepository,
          ModerationRepository
        >
    with $Provider<ModerationRepository> {
  ModerationRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'moderationRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$moderationRepositoryHash();

  @$internal
  @override
  $ProviderElement<ModerationRepository> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ModerationRepository create(Ref ref) {
    return moderationRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ModerationRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ModerationRepository>(value),
    );
  }
}

String _$moderationRepositoryHash() =>
    r'50f40a9e2ed2e6bab5fb7eb95c8a0254f4d2d934';

/// Bekleyen doğrulama başvuruları — moderatör panelinin ana veri kaynağı.
/// `ModerationPanelCardView` bunu izleyip bekleyen sayıyı gösterir;
/// `PendingVerificationsView` listeyi gösterir.

@ProviderFor(PendingVerifications)
final pendingVerificationsProvider = PendingVerificationsProvider._();

/// Bekleyen doğrulama başvuruları — moderatör panelinin ana veri kaynağı.
/// `ModerationPanelCardView` bunu izleyip bekleyen sayıyı gösterir;
/// `PendingVerificationsView` listeyi gösterir.
final class PendingVerificationsProvider
    extends
        $AsyncNotifierProvider<
          PendingVerifications,
          List<PendingVerification>
        > {
  /// Bekleyen doğrulama başvuruları — moderatör panelinin ana veri kaynağı.
  /// `ModerationPanelCardView` bunu izleyip bekleyen sayıyı gösterir;
  /// `PendingVerificationsView` listeyi gösterir.
  PendingVerificationsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pendingVerificationsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pendingVerificationsHash();

  @$internal
  @override
  PendingVerifications create() => PendingVerifications();
}

String _$pendingVerificationsHash() =>
    r'4397bd30f83d0b9cb6d2d88e801e2556dc315d7e';

/// Bekleyen doğrulama başvuruları — moderatör panelinin ana veri kaynağı.
/// `ModerationPanelCardView` bunu izleyip bekleyen sayıyı gösterir;
/// `PendingVerificationsView` listeyi gösterir.

abstract class _$PendingVerifications
    extends $AsyncNotifier<List<PendingVerification>> {
  FutureOr<List<PendingVerification>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<List<PendingVerification>>,
              List<PendingVerification>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<List<PendingVerification>>,
                List<PendingVerification>
              >,
              AsyncValue<List<PendingVerification>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
