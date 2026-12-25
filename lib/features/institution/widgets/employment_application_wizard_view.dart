import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../models/form_card/employment_application_form_card.dart';
import '../application/institution_providers.dart';

/// Çalışma başvurusu formu — seçili kurum için.
class EmploymentApplicationWizardView extends ConsumerStatefulWidget {
  final EmploymentApplicationFormCard form;
  const EmploymentApplicationWizardView({super.key, required this.form});

  @override
  ConsumerState<EmploymentApplicationWizardView> createState() =>
      _EmploymentApplicationWizardViewState();
}

class _EmploymentApplicationWizardViewState
    extends ConsumerState<EmploymentApplicationWizardView> {
  static const _accent = Color(0xFF4A7A5C);
  static const _bg = Color(0xFF0E1511);

  int _positionType = 0; // 0=SALARIED_EMPLOYEE, 1=COMMISSION_WORKER
  final _salary = TextEditingController();
  final _commission = TextEditingController();
  final _coverNote = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _salary.dispose();
    _commission.dispose();
    _coverNote.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    try {
      await ref.read(institutionRepositoryProvider).submitEmploymentApplication(
            institutionId: widget.form.institutionId!,
            positionType: _positionType,
            proposedMonthlySalary: _positionType == 0
                ? double.tryParse(_salary.text.trim())
                : null,
            proposedCommissionRate: _positionType == 1
                ? double.tryParse(_commission.text.trim())
                : null,
            currencyCode: 4,
            coverNote: _coverNote.text.trim().isEmpty
                ? null
                : _coverNote.text.trim(),
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("İş başvurun alındı")),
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
        title: Text("İş Başvurusu · ${widget.form.institutionName ?? ''}"),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text("Pozisyon Türü",
                style: TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text("Maaşlı Çalışan")),
                ButtonSegment(value: 1, label: Text("Komisyonlu Çalışan")),
              ],
              selected: {_positionType},
              onSelectionChanged: (s) =>
                  setState(() => _positionType = s.first),
            ),
            const SizedBox(height: 16),
            if (_positionType == 0)
              _field(_salary, "Beklenen Aylık Maaş (TMT)",
                  keyboardType: TextInputType.number)
            else
              _field(_commission, "Komisyon Oranı (0-1 arası)",
                  keyboardType: TextInputType.number),
            const SizedBox(height: 12),
            _field(_coverNote, "Ön Yazı (opsiyonel)", maxLines: 4),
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