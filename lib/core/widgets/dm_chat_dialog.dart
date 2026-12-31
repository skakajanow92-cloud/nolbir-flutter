import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/dm.dart';
import '../../features/profile/application/dm_providers.dart';

class DmChatDialog extends ConsumerStatefulWidget {
  final String? threadId;
  final int? recipientUserId;
  final String recipientName;
  final int threadType;
  final String? relatedListingId;

  const DmChatDialog({
    super.key,
    this.threadId,
    this.recipientUserId,
    required this.recipientName,
    this.threadType = 0,
    this.relatedListingId,
  });

  @override
  ConsumerState<DmChatDialog> createState() => _DmChatDialogState();
}

class _DmChatDialogState extends ConsumerState<DmChatDialog> {
  final _controller = TextEditingController();
  String? _threadId;
  List<DmMessage> _messages = [];
  bool _loading = true;
  bool _sending = false;
  String? _error;
  Uint8List? _fileBytes;
  String? _fileName;

  @override
  void initState() {
    super.initState();
    _threadId = widget.threadId;
    if (_threadId != null) _loadMessages();
    if (_threadId == null) _loading = false;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadMessages() async {
    if (_threadId == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(dmRepositoryProvider);
      final out = await repo.listMessages(_threadId!, limit: 50);
      final items = (out['items'] as List?) ?? const [];
      final messages = items
          .whereType<Map>()
          .map((m) => DmMessage.fromJson(Map<String, dynamic>.from(m)))
          .toList()
          .reversed
          .toList();
      if (!mounted) return;
      setState(() {
        _messages = messages;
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

  Future<void> _pickFile() async {
    final file = await FilePicker.pickFile(type: FileType.any);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _fileBytes = bytes;
      _fileName = file.name;
    });
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty && _fileBytes == null) return;
    if (widget.recipientUserId == null && _threadId == null) return;
    setState(() => _sending = true);
    try {
      final repo = ref.read(dmRepositoryProvider);
      final out = await repo.sendMessage(
        recipientUserId: widget.recipientUserId ?? 0,
        messageText: text.isEmpty ? null : text,
        threadType: widget.threadType,
        relatedListingId: widget.relatedListingId,
        fileBytes: _fileBytes,
        fileName: _fileName,
      );
      _threadId = out['thread_id'] as String?;
      _controller.clear();
      setState(() {
        _fileBytes = null;
        _fileName = null;
      });
      await _loadMessages();
      ref.invalidate(dmThreadsProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Gönderilemedi: $e')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 600, maxWidth: 480),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.chat_bubble_outline,
                    color: Color(0xFF3A6B4A),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.recipientName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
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
            ),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    )
                  : _messages.isEmpty
                  ? const Center(
                      child: Text(
                        'Henüz mesaj yok',
                        style: TextStyle(color: Colors.white54, fontSize: 13),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: _messages.length,
                      itemBuilder: (_, i) =>
                          _MessageBubble(message: _messages[i]),
                    ),
            ),
            if (_fileName != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.attach_file,
                      color: Colors.white54,
                      size: 16,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        _fileName!,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white54,
                        size: 16,
                      ),
                      onPressed: () => setState(() {
                        _fileBytes = null;
                        _fileName = null;
                      }),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.attach_file, color: Colors.white54),
                    onPressed: _pickFile,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        hintText: "Mesaj yaz...",
                        hintStyle: TextStyle(color: Colors.white38),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  IconButton(
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send, color: Colors.white),
                    onPressed: _sending ? null : _send,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final DmMessage message;
  const _MessageBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.messageText != null && message.messageText!.isNotEmpty)
              Text(
                message.messageText!,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            if (message.media?.url != null &&
                message.media!.url!.isNotEmpty) ...[
              const SizedBox(height: 4),
              if (message.messageType == 2)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    message.media!.url!,
                    width: 160,
                    fit: BoxFit.cover,
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.attach_file,
                      color: Colors.white70,
                      size: 14,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '[${message.messageType == 1
                          ? 'dosya'
                          : message.messageType == 3
                          ? 'video'
                          : 'ses'}]',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
