import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../models/form_card/partnership_application_form_card.dart';
import '../application/institution_providers.dart';

/// Ortaklık başvurusu formu — seçili kurum için.
class PartnershipApplicationWizardView extends ConsumerStatefulWidget {
  final PartnershipApplicationFormCard form;
  const PartnershipApplicationWizardView({super.key, required this.form});

  @override
  ConsumerState<PartnershipApplicationWizardView> createState() =>
      _PartnershipApplicationWizardViewState();
}

class _PartnershipApplicationWizardViewState
    extends ConsumerState<PartnershipApplicationWizardView> {
  static const _accent = Color(0xFF8A5A2E);
  static const _bg = Color(0xFF120E09);

  int _applicationKind = 0; // 0=yeni ortak, 1=sermaye artırımı
  int _positionType = 2; // 2=EQUITY_PARTNER, 3=MANAGING_PARTNER
  final int _currencyCode = 4; // TMT varsayılan
  final _companyValue = TextEditingController();
  final _cashAmount = TextEditingController();
  final _motivation = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _companyValue.dispose();
    _cashAmount.dispose();
    _motivation.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final companyValue = double.tryParse(_companyValue.text.trim()) ?? 0;
    final cashAmount = double.tryParse(_cashAmount.text.trim()) ?? 0;
    if (companyValue <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Şirket değeri zorunlu")),
      );
      return;
    }
    if (cashAmount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Nakit katkı zorunlu")),
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      await ref.read(institutionRepositoryProvider).submitPartnerApplication(
            institutionId: widget.form.institutionId!,
            applicationKind: _applicationKind,
            positionType: _applicationKind == 0 ? _positionType : null,
            currencyCode: _currencyCode,
            companyValue: companyValue,
            contributions: [
              {
                'type': 0, // nakit
                'cash_amount': cashAmount,
              }
            ],
            motivation: _motivation.text.trim().isEmpty
                ? null
                : _motivation.text.trim(),
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Ortaklık başvurun alındı")),
      );
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: Text("Ortaklık Başvurusu · ${widget.form.institutionName ?? ''}"),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text("Başvuru Türü",
                style: TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text("Yeni Ortak")),
                ButtonSegment(value: 1, label: Text("Sermaye Artırımı")),
              ],
              selected: {_applicationKind},
              onSelectionChanged: (s) =>
                  setState(() => _applicationKind = s.first),
            ),
            const SizedBox(height: 16),
            if (_applicationKind == 0) ...[
              const Text("Pozisyon Türü",
                  style: TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text("Ortak"),
                    selected: _positionType == 2,
                    onSelected: (_) => setState(() => _positionType = 2),
                  ),
                  ChoiceChip(
                    label: const Text("Yönetici Ortak"),
                    selected: _positionType == 3,
                    onSelected: (_) => setState(() => _positionType = 3),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            _field(_companyValue, "Şirket Değeri (mevcut) *",
                keyboardType: TextInputType.number),
            const SizedBox(height: 12),
            _field(_cashAmount, "Nakit Katkı *",
                keyboardType: TextInputType.number),
            const SizedBox(height: 12),
            _field(_motivation, "Motivasyon (opsiyonel)", maxLines: 3),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _accent,
                padding: const EdgeInsets.symmetric(vertical: 16),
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
                  : const Text("Başvuruyu Gönder"),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String label,
      {TextInputType? keyboardType, int maxLines = 1}) {
    return TextField(
      controller: c,
      keyboardType: keyboardType,
      maxLines: maxLines,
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
          borderSide: const BorderSide(color: _accent),
        ),
      ),
    );
  }
}