import 'package:material_ui/material_ui.dart';
import '../services/firebase_chat_service.dart';
import 'user_profile_screen.dart';

class StatusCommentsSheet extends StatefulWidget {
  final Map<String, dynamic> status;
  final String currentUserName;
  final String currentUserPin;
  final bool isOwnStatus;

  const StatusCommentsSheet({
    super.key,
    required this.status,
    required this.currentUserName,
    required this.currentUserPin,
    required this.isOwnStatus,
  });

  static Future<void> show(
    BuildContext context, {
    required Map<String, dynamic> status,
    required String currentUserName,
    required String currentUserPin,
    required bool isOwnStatus,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF18202C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => StatusCommentsSheet(
        status: status,
        currentUserName: currentUserName,
        currentUserPin: currentUserPin,
        isOwnStatus: isOwnStatus,
      ),
    );
  }

  @override
  State<StatusCommentsSheet> createState() => _StatusCommentsSheetState();
}

class _StatusCommentsSheetState extends State<StatusCommentsSheet> {
  final FirebaseChatService _chatService = FirebaseChatService();
  final TextEditingController _commentCtrl = TextEditingController();
  bool _isSending = false;

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendComment(String statusId) async {
    final txt = _commentCtrl.text.trim();
    if (txt.isEmpty || statusId.isEmpty || _isSending) return;
    setState(() => _isSending = true);
    try {
      await _chatService.addStatusComment(statusId, {
        'authorName': widget.currentUserName,
        'authorPin': widget.currentUserPin,
        'uid': _chatService.currentUid,
        'text': txt,
      });
      _commentCtrl.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim komentar: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _deleteComment(
    String statusId,
    int commentIndex,
    Map<String, dynamic> comment,
  ) async {
    if (statusId.isEmpty) return;
    try {
      final dynamic svc = _chatService;
      try {
        await svc.deleteStatusComment(statusId, commentIndex, comment);
      } catch (_) {
        await svc.removeStatusComment(statusId, commentIndex);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Komentar dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus komentar: $e')),
      );
    }
  }

  void _openCommentAuthorProfile(Map<String, dynamic> comment) {
    final name = (comment['authorName'] ?? 'Pengguna tau').toString().trim();
    final pin = (comment['authorPin'] ?? '').toString().trim();
    final uid = (comment['uid'] ?? comment['authorUid'] ?? '').toString().trim();
    final myUid = _chatService.currentUid.trim();
    final myPin = widget.currentUserPin.trim().toUpperCase();
    final isOwn = (myUid.isNotEmpty && uid == myUid) ||
        (myPin.isNotEmpty && pin.toUpperCase() == myPin);

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          authorName: name,
          authorPin: pin,
          authorUid: uid,
          isOwnProfile: isOwn,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final statusId = (widget.status['id'] ?? '').toString();
    final myUid = _chatService.currentUid.trim();
    final myPin = widget.currentUserPin.trim().toUpperCase();

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _chatService.streamStatuses(),
        builder: (context, snapshot) {
          final all = snapshot.data ?? [];
          final current = all.firstWhere(
            (item) => (item['id'] ?? '').toString() == statusId,
            orElse: () => widget.status,
          );
          final comments = (current['comments'] is List)
              ? List<Map<String, dynamic>>.from(
                  (current['comments'] as List)
                      .whereType<Map>()
                      .map((e) => Map<String, dynamic>.from(e)),
                )
              : <Map<String, dynamic>>[];

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Komentar Status (${comments.length})',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: comments.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: Text(
                            'Belum ada komentar.',
                            style: TextStyle(color: Color(0xFF94A3B8)),
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: comments.length,
                        separatorBuilder: (_, __) => const Divider(
                          height: 8,
                          color: Color(0xFF283548),
                        ),
                        itemBuilder: (_, idx) {
                          final c = comments[idx];
                          final cPin = (c['authorPin'] ?? '').toString().trim().toUpperCase();
                          final cUid = (c['uid'] ?? c['authorUid'] ?? '').toString().trim();
                          final canDelete = widget.isOwnStatus ||
                              (myUid.isNotEmpty && cUid == myUid) ||
                              (myPin.isNotEmpty && cPin == myPin);

                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: GestureDetector(
                              onTap: () => _openCommentAuthorProfile(c),
                              child: Text(
                                (c['authorName'] ?? 'Pengguna tau').toString(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: Color(0xFF0098DA),
                                ),
                              ),
                            ),
                            subtitle: Text(
                              (c['text'] ?? '').toString(),
                              style: const TextStyle(color: Color(0xFFCBD5E1)),
                            ),
                            trailing: canDelete
                                ? IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      color: Colors.redAccent,
                                      size: 20,
                                    ),
                                    tooltip: 'Hapus Komentar',
                                    onPressed: () => _deleteComment(statusId, idx, c),
                                  )
                                : null,
                          );
                        },
                      ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _commentCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        hintText: 'Tulis komentar...',
                        hintStyle: TextStyle(color: Color(0xFF94A3B8)),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0098DA),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _isSending ? null : () => _sendComment(statusId),
                    child: Text(_isSending ? '...' : 'Kirim'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
