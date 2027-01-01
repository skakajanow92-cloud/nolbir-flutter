// ignore_for_file: deprecated_member_use

import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/camera/camera_models.dart';
import '../../capture/widgets/capture_screen.dart';
import '../../../models/second_hand.dart';
import '../../profile/application/second_hand_providers.dart';
import '../../../core/network/enum_providers.dart';

// ============================================================
// İLAN DETAY + DÜZENLE/SİL
// ============================================================
Future<void> openListingDetailDialog(
  BuildContext context,
  WidgetRef ref,
  String listingId,
) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _ListingDetailDialog(listingId: listingId),
  );
}

class _ListingDetailDialog extends ConsumerStatefulWidget {
  final String listingId;
  const _ListingDetailDialog({required this.listingId});

  @override
  ConsumerState<_ListingDetailDialog> createState() =>
      _ListingDetailDialogState();
}

class _ListingDetailDialogState extends ConsumerState<_ListingDetailDialog> {
  SecondHandListingDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(secondHandRepositoryProvider);
      final out = await repo.getListing(widget.listingId);
      if (!mounted) return;
      setState(() {
        _detail = SecondHandListingDetail.fromJson(out);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _delete() async {
    setState(() => _deleting = true);
    try {
      final repo = ref.read(secondHandRepositoryProvider);
      await repo.deleteListing(widget.listingId);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('İlan silindi')));
      ref.invalidate(mySecondHandListingsProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Silinemedi: $e')));
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 600, maxWidth: 480),
        child: _loading
            ? const SizedBox(
                height: 200,
                child: Center(child: CircularProgressIndicator()),
              )
            : _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Yüklenemedi: $_error',
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              )
            : _buildContent(),
      ),
    );
  }

  Widget _buildContent() {
    final d = _detail!;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                d.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white54),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          "${d.price} ${d.currency}",
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          "@${d.sellerUsername} · ${d.sellerFullName}",
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        if (d.description != null && d.description!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            d.description!,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (d.media.isNotEmpty)
          SizedBox(
            height: 200,
            child: PageView.builder(
              itemCount: d.media.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: d.media[i].url != null && d.media[i].url!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: d.media[i].url!,
                          fit: BoxFit.cover,
                          memCacheWidth: 1080,
                          placeholder: (_, _) =>
                              const Center(child: CircularProgressIndicator()),
                          errorWidget: (_, _, _) =>
                              const Icon(Icons.broken_image),
                        )
                      : Container(
                          color: Colors.white10,
                          child: const Icon(
                            Icons.image_outlined,
                            color: Colors.white24,
                            size: 48,
                          ),
                        ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: const BorderSide(color: Colors.white24),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text("Düzenle"),
                onPressed: () => _openEditDialog(d),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.redAccent,
                  side: BorderSide(
                    color: Colors.redAccent.withValues(alpha: 0.5),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: _deleting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.delete_outline, size: 16),
                label: const Text("Sil"),
                onPressed: _deleting ? null : _delete,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _openEditDialog(SecondHandListingDetail d) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _EditListingDialog(detail: d),
    );
    if (mounted) _load();
  }
}

// ============================================================
// İLAN DÜZENLE
// ============================================================
class _EditListingDialog extends ConsumerStatefulWidget {
  final SecondHandListingDetail detail;
  const _EditListingDialog({required this.detail});

  @override
  ConsumerState<_EditListingDialog> createState() => _EditListingDialogState();
}

class _EditListingDialogState extends ConsumerState<_EditListingDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _descController;
  late final TextEditingController _priceController;
  late final TextEditingController _cityController;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.detail.title);
    _descController = TextEditingController(
      text: widget.detail.description ?? '',
    );
    _priceController = TextEditingController(text: widget.detail.price);
    _cityController = TextEditingController(
      text: widget.detail.locationCity ?? '',
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _priceController.dispose();
    _cityController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    try {
      final repo = ref.read(secondHandRepositoryProvider);
      await repo.updateListing(widget.detail.id, {
        'title': _titleController.text.trim(),
        'description': _descController.text.trim().isEmpty
            ? null
            : _descController.text.trim(),
        'price': _priceController.text.trim(),
        'location_city': _cityController.text.trim().isEmpty
            ? null
            : _cityController.text.trim(),
      });
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('İlan güncellendi')));
      ref.invalidate(mySecondHandListingsProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Güncellenemedi: $e')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.edit_outlined,
                    color: Color(0xFF3A6B4A),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "İlanı Düzenle",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _titleController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Başlık",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descController,
                style: const TextStyle(color: Colors.white),
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: "Açıklama",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _priceController,
                style: const TextStyle(color: Colors.white),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: "Fiyat",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _cityController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Şehir",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF3A6B4A),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text("Kaydet"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> openCreateListingDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _CreateListingDialog(),
  );
}

class _CreateListingDialog extends ConsumerStatefulWidget {
  const _CreateListingDialog();

  @override
  ConsumerState<_CreateListingDialog> createState() =>
      _CreateListingDialogState();
}

class _CreateListingDialogState extends ConsumerState<_CreateListingDialog> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _priceController = TextEditingController();
  final _cityController = TextEditingController();
  int? _categoryCode;
  int _currency = 0;
  int _itemCondition = 1;
  final List<Uint8List> _imageBytes = [];
  final List<String> _imageNames = [];
  bool _submitting = false;

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _priceController.dispose();
    _cityController.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    final result = await openCaptureScreen(context, mode: CaptureMode.photo);
    if (result == null) return;
    final bytes = await result.file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _imageBytes.add(bytes);
      _imageNames.add(result.file.name);
    });
  }

  Future<void> _pickImages() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
      allowMultiple: true,
    );
    for (final f in files) {
      final bytes = await f.readAsBytes();
      _imageBytes.add(bytes);
      _imageNames.add(f.name);
    }
    setState(() {});
  }

  Future<void> _submit() async {
    if (_titleController.text.trim().isEmpty ||
        _categoryCode == null ||
        _priceController.text.trim().isEmpty ||
        _imageBytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Başlık, kategori, fiyat ve en az 1 fotoğraf zorunlu'),
        ),
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      final repo = ref.read(secondHandRepositoryProvider);
      await repo.createListing(
        title: _titleController.text.trim(),
        categoryCode: _categoryCode!,
        countryCode: 0,
        price: _priceController.text.trim(),
        currency: _currency,
        itemCondition: _itemCondition,
        description: _descController.text.trim().isEmpty
            ? null
            : _descController.text.trim(),
        city: _cityController.text.trim().isEmpty
            ? null
            : _cityController.text.trim(),
        imageBytes: _imageBytes,
        imageNames: _imageNames,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('İlan oluşturuldu')));
      ref.invalidate(mySecondHandListingsProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Oluşturulamadı: $e')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enumsAsync = ref.watch(
      enumsProvider('business_category,currency_code'),
    );
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 620, maxWidth: 480),
        child: enumsAsync.when(
          loading: () => const SizedBox(
            height: 200,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Enum yüklenemedi: $e',
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
          data: (enums) {
            final categories =
                enums['business_category'] ?? const <int, String>{};
            final currencies = enums['currency_code'] ?? const <int, String>{};
            final groups =
                categories.entries.where((e) => e.key % 100 == 0).toList()
                  ..sort((a, b) => a.key.compareTo(b.key));
            final leaves = categories.entries
                .where((e) => e.key % 100 != 0)
                .toList();

            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  children: [
                    const Icon(Icons.add, color: Color(0xFF3A6B4A), size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        "Yeni İlan",
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white54),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _titleController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: "Başlık",
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _descController,
                  style: const TextStyle(color: Colors.white),
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: "Açıklama",
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(height: 10),
                // Kategori: grup + yaprak dropdown
                DropdownButtonFormField<int>(
                  value: _categoryCode,
                  dropdownColor: const Color(0xFF151C1E),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: "Kategori",
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                  items: [
                    for (final g in groups)
                      DropdownMenuItem(
                        value: g.key,
                        enabled: false,
                        child: Text(
                          "── ${g.value} ──",
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    for (final leaf in leaves)
                      DropdownMenuItem(
                        value: leaf.key,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Text(
                            leaf.value,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => _categoryCode = v),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _priceController,
                  style: const TextStyle(color: Colors.white),
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: "Fiyat",
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  value: _currency,
                  dropdownColor: const Color(0xFF151C1E),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: "Para birimi",
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                  items: currencies.entries
                      .map(
                        (e) => DropdownMenuItem(
                          value: e.key,
                          child: Text(
                            e.value,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _currency = v ?? 0),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  value: _itemCondition,
                  dropdownColor: const Color(0xFF151C1E),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: "Durum",
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 1,
                      child: Text(
                        "Yeni",
                        style: TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 2,
                      child: Text(
                        "Az kullanılmış",
                        style: TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 3,
                      child: Text(
                        "Kullanılmış",
                        style: TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                  ],
                  onChanged: (v) => setState(() => _itemCondition = v ?? 1),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _cityController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: "Şehir",
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF3A6B4A),
                    side: BorderSide(
                      color: const Color(0xFF3A6B4A).withValues(alpha: 0.5),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: Text(
                    _imageBytes.isEmpty
                        ? "Fotoğraf Seç"
                        : "${_imageBytes.length} fotoğraf seçildi",
                  ),
                  onPressed: _pickImages,
                ),
                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                  TextButton.icon(
                    icon: const Icon(Icons.photo_camera, size: 18),
                    label: const Text('Kamera'),
                    onPressed: _submitting ? null : _capture,
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF3A6B4A),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _submitting ? null : _submit,
                  child: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text("İlanı Yayınla"),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
