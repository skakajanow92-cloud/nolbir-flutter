import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/media/media_pick_result.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/enum_providers.dart';
import '../../../data/repositories/verification_repository.dart';
import '../../../models/form_card/verification_level.dart';
import '../application/verification_providers.dart';
import 'verification_status_banners.dart';

/// B1 doğrulama: kimlik/yerli evrak — multipart yükleme.
///
/// Backend `files.id_document` + `fields.{document_type, country_code,
/// document_number, valid_from, valid_until}` bekliyor.
///
/// `document_type`: 0=PASSPORT, 2=RESIDENCE_PERMIT
/// `country_code`: backend enum'ına göre int (0=Türkiye varsayılan)
class NationalDocumentCardView extends ConsumerStatefulWidget {
  const NationalDocumentCardView({super.key});

  @override
  ConsumerState<NationalDocumentCardView> createState() =>
      _NationalDocumentCardViewState();
}

class _NationalDocumentCardViewState
    extends ConsumerState<NationalDocumentCardView> {
  static const accent = Color(0xFF1F7A8C);
  static const _docTypes = <(int, String)>[(0, "Pasaport"), (2, "İkamet İzni")];

  MediaPickResult? _document;
  int _documentType = 0;
  final int _countryCode = 0;
  final _documentNumberController = TextEditingController();
  DateTime? _validFrom;
  DateTime? _validUntil;
  DateTime? _birthDate;
  int? _nationalityCountryCode;
  bool _isSubmitting = false;
  String? _error;

  @override
  void dispose() {
    _documentNumberController.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final media = await ref.read(mediaServiceProvider).pickAnyFileAndPersist();
    if (media == null || !mounted) return;
    setState(() => _document = media);
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final now = DateTime.now();
    final initial = isFrom
        ? (_validFrom ?? now)
        : (_validUntil ?? now.add(const Duration(days: 365 * 5)));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now.subtract(const Duration(days: 365 * 20)),
      lastDate: now.add(const Duration(days: 365 * 30)),
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        _validFrom = picked;
      } else {
        _validUntil = picked;
      }
    });
  }

  Future<void> _pickBirthDate() async {
    final now = DateTime.now();
    // En az 18 yaşında olmalı — firstDate 18 yıl öncesi, lastDate bugün
    final lastDate = DateTime(now.year - 18, now.month, now.day);
    final firstDate = DateTime(now.year - 100, now.month, now.day);
    final initial = _birthDate ?? lastDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked == null) return;
    setState(() => _birthDate = picked);
  }

  Future<void> _submit() async {
    if (_document == null) {
      setState(() => _error = "Belge fotoğrafı zorunlu");
      return;
    }
    if (_documentNumberController.text.trim().isEmpty) {
      setState(() => _error = "Belge numarası zorunlu");
      return;
    }
    if (_birthDate == null) {
      setState(() => _error = "Doğum tarihi zorunlu");
      return;
    }
    if (_nationalityCountryCode == null) {
      setState(() => _error = "Uyruk/ülke seçimi zorunlu");
      return;
    }
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      final payload = DocumentUploadPayload(
        bytes: _document!.bytes,
        fileName: _document!.fileName,
        mimeType: _document!.kind == MediaKind.image
            ? 'image/${_document!.fileName.split('.').last.toLowerCase()}'
            : 'application/pdf',
        documentType: _documentType,
        countryCode: _countryCode,
        documentNumber: _documentNumberController.text.trim(),
        validFrom: _validFrom,
        validUntil: _validUntil,
        birthDate: _birthDate,
        nationalityCountryCode: _nationalityCountryCode,
      );
      await ref
          .read(verificationStatusProvider.notifier)
          .submitNationalDocument(payload);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Belge gönderildi — moderator incelemesi bekleniyor (B1)",
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusAsync = ref.watch(verificationStatusProvider);

    return statusAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: CircularProgressIndicator(color: accent),
        ),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          "Durum alınamadı: $e",
          style: const TextStyle(color: Colors.redAccent),
        ),
      ),
      data: (status) {
        final stepStatus = status.statusFor(
          VerificationLevel.nationalDocumentVerified,
        );
        if (stepStatus == StepStatus.pending) {
          return const PendingNotice(
            title: "Yerli Evrak İnceleniyor (B1)",
            message:
                "Belgen moderator tarafından inceleniyor. Onaylanınca bu seviyenin "
                "izinleri otomatik açılacak.",
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.badge_outlined, color: accent, size: 40),
              const SizedBox(height: 12),
              const Text(
                "Kimlik Doğrulama (B1)",
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                "Pasaport veya ikamet izni belgenizi yükleyin. Belge moderator "
                "incelemesinden geçirilecek.",
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              if (stepStatus == StepStatus.rejected &&
                  status.rejectionReason != null) ...[
                const SizedBox(height: 14),
                RejectionBanner(reason: status.rejectionReason!),
              ],
              const SizedBox(height: 20),
              const Text(
                "Belge Türü",
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: _docTypes
                    .map(
                      (t) => ChoiceChip(
                        label: Text(t.$2),
                        selected: _documentType == t.$1,
                        onSelected: (_) => setState(() => _documentType = t.$1),
                        selectedColor: accent.withValues(alpha: 0.3),
                        backgroundColor: Colors.white10,
                        labelStyle: TextStyle(
                          color: _documentType == t.$1
                              ? Colors.white
                              : Colors.white70,
                        ),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 14),
              _DateField(
                label: "Doğum Tarihi *",
                date: _birthDate,
                onTap: _pickBirthDate,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _documentNumberController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Belge Numarası *",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _DateField(
                      label: "Geçerlilik Başlangıcı",
                      date: _validFrom,
                      onTap: () => _pickDate(isFrom: true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DateField(
                      label: "Geçerlilik Bitişi",
                      date: _validUntil,
                      onTap: () => _pickDate(isFrom: false),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _CountryDropdown(
                label: "Uyruk / Ülke *",
                selectedCode: _nationalityCountryCode,
                onChanged: (code) =>
                    setState(() => _nationalityCountryCode = code),
              ),
              const SizedBox(height: 14),
              _DocumentTile(
                media: _document,
                onPick: _pick,
                onRemove: () => setState(() => _document = null),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: accent),
                onPressed: _isSubmitting ? null : _submit,
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text("İncelemeye Gönder"),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CountryDropdown extends ConsumerWidget {
  final String label;
  final int? selectedCode;
  final ValueChanged<int?> onChanged;

  const _CountryDropdown({
    required this.label,
    required this.selectedCode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enumsAsync = ref.watch(enumsProvider('country_code'));

    return enumsAsync.when(
      loading: () => const LinearProgressIndicator(color: Color(0xFF1F7A8C)),
      error: (e, _) => Text(
        "Ülke listesi alınamadı: $e",
        style: const TextStyle(color: Colors.redAccent, fontSize: 12),
      ),
      data: (enums) {
        final countryMap = enums['country_code'] ?? const <int, String>{};
        final entries = countryMap.entries.toList()
          ..sort((a, b) => a.value.compareTo(b.value));

        return DropdownButtonFormField<int>(
          initialValue: selectedCode,
          dropdownColor: const Color(0xFF121B1C),
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: const TextStyle(color: Colors.white54),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFF1F7A8C)),
            ),
          ),
          items: entries
              .map(
                (e) =>
                    DropdownMenuItem<int>(value: e.key, child: Text(e.value)),
              )
              .toList(),
          onChanged: onChanged,
        );
      },
    );
  }
}

class _DateField extends StatelessWidget {
  final String label;
  final DateTime? date;
  final VoidCallback onTap;
  const _DateField({
    required this.label,
    required this.date,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            const SizedBox(height: 2),
            Text(
              date == null
                  ? "Tarih seç"
                  : "${date!.day.toString().padLeft(2, '0')}.${date!.month.toString().padLeft(2, '0')}.${date!.year}",
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

class _DocumentTile extends StatelessWidget {
  final MediaPickResult? media;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  const _DocumentTile({
    required this.media,
    required this.onPick,
    required this.onRemove,
  });

  static const _accent = Color(0xFF1F7A8C);

  @override
  Widget build(BuildContext context) {
    final uploaded = media != null;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: (uploaded ? _accent : Colors.white).withValues(
          alpha: uploaded ? 0.14 : 0.04,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: uploaded ? _accent.withValues(alpha: 0.5) : Colors.white12,
        ),
      ),
      child: Row(
        children: [
          if (uploaded && media!.kind == MediaKind.image)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(
                media!.bytes,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
              ),
            )
          else
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                uploaded
                    ? Icons.description_outlined
                    : Icons.upload_file_outlined,
                color: uploaded ? Colors.white54 : Colors.white24,
                size: 20,
              ),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Belge Dosyası *",
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  uploaded ? media!.fileName : "Dosya seçilmedi",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: uploaded ? Colors.white70 : Colors.white38,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(
              uploaded ? Icons.close : Icons.add_photo_alternate_outlined,
              color: uploaded ? Colors.white54 : _accent,
            ),
            onPressed: uploaded ? onRemove : onPick,
          ),
        ],
      ),
    );
  }
}
