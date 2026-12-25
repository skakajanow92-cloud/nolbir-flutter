import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../models/moderation/pending_verification.dart';
import '../application/moderation_providers.dart';
import 'moderation_panel_card_view.dart';

class VerificationReviewView extends ConsumerStatefulWidget {
  final PendingVerification item;
  const VerificationReviewView({super.key, required this.item});

  @override
  ConsumerState<VerificationReviewView> createState() =>
      _VerificationReviewViewState();
}

class _VerificationReviewViewState
    extends ConsumerState<VerificationReviewView> {
  bool _isSubmitting = false;
  String? _error;
  DocumentUrlInfo? _documentUrl;
  final _notesController = TextEditingController();
  final _reasonController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadDocumentUrl();
  }

  @override
  void dispose() {
    _notesController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _loadDocumentUrl() async {
    final docId = widget.item.document?.id;
    if (docId == null) return;
    try {
      final info = await ref
          .read(moderationRepositoryProvider)
          .getDocumentUrl(docId);
      if (mounted) setState(() => _documentUrl = info);
    } catch (_) {
      // Belge URL alınamazsa sessizce geç — belge olmayabilir
    }
  }

  Future<void> _openDocument() async {
    final url = _documentUrl?.url;
    if (url == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _approve() async {
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      final notes = _notesController.text.trim();
      await ref
          .read(pendingVerificationsProvider.notifier)
          .approve(widget.item.approvalId, notes: notes.isEmpty ? null : notes);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Başvuru onaylandı")));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _reject() async {
    final reason = _reasonController.text.trim();
    if (reason.isEmpty) {
      setState(() => _error = "Red nedeni zorunlu");
      return;
    }
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      await ref
          .read(pendingVerificationsProvider.notifier)
          .reject(widget.item.approvalId, reason);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Başvuru reddedildi")));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.item.document;
    final sess = widget.item.session;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text("Başvuru · ${widget.item.type}"),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Section("Kullanıcı", [
              _Row("Ad Soyad", widget.item.targetUser.fullName ?? "-"),
              _Row("E-posta", widget.item.targetUser.email),
              _Row("Telefon", widget.item.targetUser.phoneNo ?? "-"),
              _Row("Kullanıcı ID", widget.item.targetUser.id.toString()),
            ]),
            if (doc != null) ...[
              const SizedBox(height: 16),
              _Section("Belge", [
                _Row("Tür", _docTypeLabel(doc.documentType)),
                _Row("Numara", doc.documentNumber ?? "-"),
                _Row("Ülke Kodu", doc.countryCode.toString()),
                _Row(
                  "Geçerlilik",
                  "${doc.validFrom ?? '-'} → ${doc.validUntil ?? '-'}",
                ),
                _Row("Doğrulama Durumu", doc.verificationStatus.toString()),
              ]),
              if (_documentUrl != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _openDocument,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text("Belgeyi Görüntüle"),
                ),
              ],
            ],
            if (sess != null) ...[
              const SizedBox(height: 16),
              _Section("C1 Görüşme", [
                _Row(
                  "Yöntem",
                  sess.method == 0 ? "Yerinde (Şube)" : "Canlı Görüşme",
                ),
                _Row("Durum", _sessionStatusLabel(sess.status)),
                _Row("Planlanan", sess.scheduledAt ?? "-"),
                _Row("Tamamlanan", sess.conductedAt ?? "-"),
              ]),
            ],
            const SizedBox(height: 20),
            TextField(
              controller: _notesController,
              style: const TextStyle(color: Colors.white),
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: "Onay Notu (opsiyonel)",
                labelStyle: TextStyle(color: Colors.white54),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reasonController,
              style: const TextStyle(color: Colors.white),
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: "Red Nedeni (reddederken zorunlu)",
                labelStyle: TextStyle(color: Colors.white54),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : _reject,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      side: const BorderSide(color: Colors.redAccent),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text("Reddet"),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _isSubmitting ? null : _approve,
                    style: FilledButton.styleFrom(
                      backgroundColor: ModerationPanelCardView.accent,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text("Onayla"),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _docTypeLabel(int t) => switch (t) {
  0 => "Pasaport",
  1 => "Kimlik Kartı",
  2 => "İkamet İzni",
  _ => "Diğer ($t)",
};

String _sessionStatusLabel(int s) => switch (s) {
  0 => "Planlandı",
  1 => "Tamamlandı",
  _ => "Durum $s",
};

class _Section extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Section(this.title, this.children);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1D1915),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  const _Row(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
