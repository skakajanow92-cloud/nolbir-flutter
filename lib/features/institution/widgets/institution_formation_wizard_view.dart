import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../application/institution_providers.dart';

/// Kurum oluşturma sihirbazı — 5 adım:
/// 1) Kurum bilgileri (ad, vergi no, ülke, adres)
/// 2) Lisanslar + cüzdan para birimleri + ana para birimi
/// 3) Ortaklar (email + hisse + pozisyon türü)
/// 4) Banka hesapları + partner bankalar
/// 5) Belgeler (kuruluş sözleşmesi, ticaret sicil gazetesi) + gözden geçir & gönder
class InstitutionFormationWizardView extends ConsumerStatefulWidget {
  const InstitutionFormationWizardView({super.key});

  @override
  ConsumerState<InstitutionFormationWizardView> createState() =>
      _InstitutionFormationWizardViewState();
}

class _InstitutionFormationWizardViewState
    extends ConsumerState<InstitutionFormationWizardView> {
  static const _accent = Color(0xFF4A6B8A);
  static const _bg = Color(0xFF0E1216);

  int _currentStep = 0;
  bool _submitting = false;

  final _name = TextEditingController();
  final _taxNumber = TextEditingController();
  final _taxOffice = TextEditingController();
  final _regNumber = TextEditingController();
  final _address = TextEditingController();
  final _partnerEmail = TextEditingController();
  final _partnerPct = TextEditingController();

  @override
  void initState() {
    super.initState();
    final d = ref.read(institutionFormationDraftProvider);
    _name.text = d.institutionName;
    _taxNumber.text = d.taxNumber;
    _taxOffice.text = d.taxOffice;
    _regNumber.text = d.registrationNumber;
    _address.text = d.officeAddress;
  }

  @override
  void dispose() {
    _name.dispose();
    _taxNumber.dispose();
    _taxOffice.dispose();
    _regNumber.dispose();
    _address.dispose();
    _partnerEmail.dispose();
    _partnerPct.dispose();
    super.dispose();
  }

  void _saveBasics() {
    ref.read(institutionFormationDraftProvider.notifier).updateBasics(
          institutionName: _name.text.trim(),
          taxNumber: _taxNumber.text.trim(),
          taxOffice: _taxOffice.text.trim(),
          registrationNumber: _regNumber.text.trim(),
          officeAddress: _address.text.trim(),
        );
  }

  Future<void> _pickDocument({required bool isContract}) async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
    );
    if (file == null) return;
    final Uint8List bytes = await file.readAsBytes();
    if (!mounted) return;
    final notifier = ref.read(institutionFormationDraftProvider.notifier);
    if (isContract) {
      notifier.setIncorporationContract(bytes, file.name);
    } else {
      notifier.setTradeRegistryGazette(bytes, file.name);
    }
  }

  Future<void> _submit() async {
    _saveBasics();
    final draft = ref.read(institutionFormationDraftProvider);
    if (!draft.isComplete) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Eksik: ${draft.missingItems.join(', ')}")),
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      final repo = ref.read(institutionRepositoryProvider);
      final result = await repo.submitFormationApplication(
        institutionName: draft.institutionName,
        taxNumber: draft.taxNumber,
        taxOffice: draft.taxOffice.isEmpty ? null : draft.taxOffice,
        countryCode: draft.countryCode!,
        registrationNumber:
            draft.registrationNumber.isEmpty ? null : draft.registrationNumber,
        legalForm: draft.legalForm,
        boardApprovalThreshold: draft.boardApprovalThreshold,
        officeAddress: draft.officeAddress,
        officeLat: draft.officeLat,
        officeLng: draft.officeLng,
        incorporationContractBytes: draft.incorporationContractBytes!,
        incorporationContractFileName: draft.incorporationContractFileName!,
        tradeRegistryGazetteBytes: draft.tradeRegistryGazetteBytes!,
        tradeRegistryGazetteFileName: draft.tradeRegistryGazetteFileName!,
        currencyCode: draft.currencyCode,
        licenses: draft.licenses,
        partners: draft.partners.map((p) => p.toJson()).toList(),
        bankAccounts: draft.bankAccounts.map((b) => b.toJson()).toList(),
        walletCurrencies: draft.walletCurrencies,
        partnerBanks: draft.partnerBanks.map((b) => b.toJson()).toList(),
      );
      ref.read(institutionFormationDraftProvider.notifier).reset();
      ref.invalidate(myFormationApplicationsProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Başvuru alındı: ${result.applicationId}")),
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
    final draft = ref.watch(institutionFormationDraftProvider);

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: const Text("Kurum Oluşturma Başvurusu"),
      ),
      body: Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(primary: _accent),
        ),
        child: Stepper(
          type: StepperType.vertical,
          currentStep: _currentStep,
          onStepContinue: () {
            if (_currentStep == 0) _saveBasics();
            if (_currentStep < 4) {
              setState(() => _currentStep++);
            } else {
              _submit();
            }
          },
          onStepCancel: () {
            if (_currentStep > 0) setState(() => _currentStep--);
          },
          onStepTapped: (i) {
            if (i == 0) _saveBasics();
            setState(() => _currentStep = i);
          },
          controlsBuilder: (context, details) => Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Row(
              children: [
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _accent),
                  onPressed: _submitting ? null : details.onStepContinue,
                  child: Text(_currentStep == 4 ? "Başvuruyu Gönder" : "Devam"),
                ),
                const SizedBox(width: 12),
                if (_currentStep > 0)
                  TextButton(
                    onPressed: details.onStepCancel,
                    child: const Text("Geri"),
                  ),
              ],
            ),
          ),
          steps: [
            Step(
              title: const Text("Kurum Bilgileri"),
              isActive: _currentStep >= 0,
              state: _currentStep > 0 ? StepState.complete : StepState.indexed,
              content: _basicsStep(),
            ),
            Step(
              title: const Text("Lisanslar & Para Birimleri"),
              isActive: _currentStep >= 1,
              state: _currentStep > 1 ? StepState.complete : StepState.indexed,
              content: _licensesStep(draft),
            ),
            Step(
              title: const Text("Ortaklar"),
              isActive: _currentStep >= 2,
              state: _currentStep > 2 ? StepState.complete : StepState.indexed,
              content: _partnersStep(draft),
            ),
            Step(
              title: const Text("Banka Hesapları"),
              isActive: _currentStep >= 3,
              state: _currentStep > 3 ? StepState.complete : StepState.indexed,
              content: _banksStep(draft),
            ),
            Step(
              title: const Text("Belgeler & Gönder"),
              isActive: _currentStep >= 4,
              content: _documentsStep(draft),
            ),
          ],
        ),
      ),
    );
  }

  Widget _basicsStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(_name, "Kurum Adı *"),
        const SizedBox(height: 12),
        _field(_taxNumber, "Vergi No *"),
        const SizedBox(height: 12),
        _field(_taxOffice, "Vergi Dairesi"),
        const SizedBox(height: 12),
        _field(_regNumber, "Ticaret Sicil No"),
        const SizedBox(height: 12),
        _field(_address, "Adres *", maxLines: 2),
        const SizedBox(height: 12),
        _dropdown<int>(
          label: "Ülke *",
          value: ref.watch(institutionFormationDraftProvider).countryCode,
          items: const [(0, "Türkmenistan"), (1, "Türkiye"), (2, "İran"), (3, "Rusya")],
          onChanged: (v) => ref
              .read(institutionFormationDraftProvider.notifier)
              .updateBasics(countryCode: v),
        ),
      ],
    );
  }

  Widget _licensesStep(InstitutionFormationDraftState draft) {
    // Enum'dan license_type listesi — "01_institution_admin" gibi tüm lisanslar
    // Şimdilik sabit popüler lisanslar — ileride enum'dan
    const licenses = <(int, String)>[
      (20, "Genel Perakende"),
      (21, "Market/Bakkal"),
      (30, "Restoran/Kafe"),
      (40, "Seyahat Acentesi"),
      (50, "Haber/Yayıncılık"),
      (60, "Hastane"),
      (110, "Yazılım/SaaS"),
      (120, "Danışmanlık"),
      (143, "Diğer"),
    ];
    const currencies = <(int, String)>[
      (0, "SAP"),
      (1, "USD"),
      (2, "EUR"),
      (3, "TRY"),
      (4, "TMT"),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text("Lisanslar *",
            style: TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: licenses
              .map((l) => FilterChip(
                    label: Text(l.$2),
                    selected: draft.licenses.contains(l.$1),
                    onSelected: (s) {
                      final list = [...draft.licenses];
                      if (s) {
                        list.add(l.$1);
                      } else {
                        list.remove(l.$1);
                      }
                      ref
                          .read(institutionFormationDraftProvider.notifier)
                          .updateLicenses(list);
                    },
                  ))
              .toList(),
        ),
        const SizedBox(height: 20),
        const Text("Ana Para Birimi *",
            style: TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        _dropdown<int>(
          label: "Ana Para Birimi",
          value: draft.currencyCode,
          items: currencies,
          onChanged: (v) => ref
              .read(institutionFormationDraftProvider.notifier)
              .updateBasics(currencyCode: v),
        ),
        const SizedBox(height: 20),
        const Text("Cüzdan Para Birimleri *",
            style: TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: currencies
              .map((c) => FilterChip(
                    label: Text(c.$2),
                    selected: draft.walletCurrencies.contains(c.$1),
                    onSelected: (s) {
                      final list = [...draft.walletCurrencies];
                      if (s) {
                        list.add(c.$1);
                      } else {
                        list.remove(c.$1);
                      }
                      ref
                          .read(institutionFormationDraftProvider.notifier)
                          .updateWalletCurrencies(list);
                    },
                  ))
              .toList(),
        ),
      ],
    );
  }

  Widget _partnersStep(InstitutionFormationDraftState draft) {
    final total = draft.partners
        .fold<double>(0, (s, p) => s + p.contributionPercentage);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          "Ortaklar (email + hisse yüzdesi, toplam 1.0 olmalı)",
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        const SizedBox(height: 8),
        for (int i = 0; i < draft.partners.length; i++)
          _PartnerRow(
            partner: draft.partners[i],
            onRemove: () => ref
                .read(institutionFormationDraftProvider.notifier)
                .removePartner(draft.partners[i].email),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _partnerEmail,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Email",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 80,
              child: TextField(
                controller: _partnerPct,
                style: const TextStyle(color: Colors.white),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: "Hisse",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.add, color: _accent),
              onPressed: () {
                final email = _partnerEmail.text.trim();
                final pct = double.tryParse(_partnerPct.text.trim()) ?? 0;
                if (email.isEmpty || pct <= 0) return;
                ref
                    .read(institutionFormationDraftProvider.notifier)
                    .addPartner(FormationPartner(
                      email: email,
                      contributionPercentage: pct,
                    ));
                _partnerEmail.clear();
                _partnerPct.clear();
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          "Toplam hisse: ${total.toStringAsFixed(2)}",
          style: TextStyle(
            color: (total - 1.0).abs() < 0.0001
                ? Colors.greenAccent
                : Colors.orangeAccent,
            fontSize: 12,
          ),
        ),
      ],
    );
  }

  Widget _banksStep(draft) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text("Banka Hesapları (opsiyonel)",
            style: TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        for (int i = 0; i < draft.bankAccounts.length; i++)
          ListTile(
            tileColor: Colors.white.withValues(alpha: 0.04),
            title: Text(
              "Para birimi: ${draft.bankAccounts[i].currencyCode}",
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            subtitle: Text(
              "Bakiye: ${draft.bankAccounts[i].initialBalance} · Rol: ${draft.bankAccounts[i].accountRole}",
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            trailing: IconButton(
              icon: const Icon(Icons.close, color: Colors.white38),
              onPressed: () => ref
                  .read(institutionFormationDraftProvider.notifier)
                  .removeBankAccount(i),
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            final cur = draft.currencyCode ?? 4;
            ref
                .read(institutionFormationDraftProvider.notifier)
                .addBankAccount(FormationBankAccount(currencyCode: cur));
          },
          icon: const Icon(Icons.add, size: 18),
          label: const Text("Banka Hesabı Ekle (ana para birimi)"),
        ),
        const SizedBox(height: 16),
        const Text("Partner Bankalar (opsiyonel)",
            style: TextStyle(color: Colors.white70, fontSize: 13)),
        const SizedBox(height: 8),
        for (int i = 0; i < draft.partnerBanks.length; i++)
          ListTile(
            tileColor: Colors.white.withValues(alpha: 0.04),
            title: Text(
              "Lisanslı Banka ID: ${draft.partnerBanks[i].licensedBankId}",
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            trailing: IconButton(
              icon: const Icon(Icons.close, color: Colors.white38),
              onPressed: () => ref
                  .read(institutionFormationDraftProvider.notifier)
                  .removePartnerBank(i),
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            // Şimdilik sabit bir banka ID — ileride /licensed-banks'tan seçim
            ref
                .read(institutionFormationDraftProvider.notifier)
                .addPartnerBank(const FormationPartnerBank(licensedBankId: 1));
          },
          icon: const Icon(Icons.add, size: 18),
          label: const Text("Partner Banka Ekle"),
        ),
      ],
    );
  }

  Widget _documentsStep(draft) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _docTile(
          label: "Kuruluş Sözleşmesi *",
          fileName: draft.incorporationContractFileName,
          onPick: () => _pickDocument(isContract: true),
        ),
        const SizedBox(height: 10),
        _docTile(
          label: "Ticaret Sicil Gazetesi *",
          fileName: draft.tradeRegistryGazetteFileName,
          onPick: () => _pickDocument(isContract: false),
        ),
        const SizedBox(height: 20),
        if (draft.missingItems.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              "Eksik: ${draft.missingItems.join(', ')}",
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          )
        else
          const Text(
            "Her şey tamam — başvuruyu gönderebilirsin.",
            style: TextStyle(color: Colors.greenAccent, fontSize: 12),
          ),
      ],
    );
  }

  Widget _docTile({
    required String label,
    String? fileName,
    required VoidCallback onPick,
  }) {
    final uploaded = fileName != null;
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
          Icon(
            uploaded ? Icons.description_outlined : Icons.upload_file_outlined,
            color: uploaded ? Colors.white54 : _accent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              uploaded ? fileName : label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: uploaded ? Colors.white70 : Colors.white,
                fontSize: 13,
              ),
            ),
          ),
          IconButton(
            icon: Icon(
              uploaded ? Icons.close : Icons.add_photo_alternate_outlined,
              color: uploaded ? Colors.white54 : _accent,
            ),
            onPressed: onPick,
          ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController c,
    String label, {
    int maxLines = 1,
  }) {
    return TextField(
      controller: c,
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

  Widget _dropdown<T>({
    required String label,
    required T? value,
    required List<(T, String)> items,
    required ValueChanged<T?> onChanged,
  }) {
    return DropdownButtonFormField<T>(
      initialValue: value,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white54),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Colors.white24),
        ),
      ),
      dropdownColor: _bg,
      style: const TextStyle(color: Colors.white),
      items: items
          .map((e) => DropdownMenuItem<T>(value: e.$1, child: Text(e.$2)))
          .toList(),
      onChanged: onChanged,
    );
  }
}

class _PartnerRow extends StatelessWidget {
  final FormationPartner partner;
  final VoidCallback onRemove;
  const _PartnerRow({required this.partner, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  partner.email,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  "Hisse: ${(partner.contributionPercentage * 100).toStringAsFixed(2)}% · "
                  "${partner.positionType == 3 ? 'Yönetici Ortak' : 'Ortak'}",
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white38, size: 18),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}