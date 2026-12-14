import 'package:flutter/material.dart';
import '../db/local_db.dart';
import '../services/firebase_chat_service.dart';

class ChatScreen extends StatefulWidget {
  final String peerPin;
  final String peerName;

  const ChatScreen({
    super.key,
    required this.peerPin,
    required this.peerName,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _msgCtrl = TextEditingController();
  List<Map<String, dynamic>> _messages = [];

  @override
  void initState() {
    super.initState();
    _loadAndMarkRead();

    FirebaseChatService.instance.onMessage.listen((msg) {
      if ((msg['peerPin'] ?? '').toString().toUpperCase() ==
          widget.peerPin.toUpperCase()) {
        _loadAndMarkRead();
      }
    });

    FirebaseChatService.instance.onStatusUpdate.listen((_) {
      _loadMessagesOnly();
    });
  }

  Future<void> _loadMessagesOnly() async {
    final rows = await LocalDb.instance.getMessagesByPeer(widget.peerPin);
    if (mounted) {
      setState(() => _messages = rows);
    }
  }

  Future<void> _loadAndMarkRead() async {
    final rows = await LocalDb.instance.getMessagesByPeer(widget.peerPin);
    if (!mounted) return;
    setState(() => _messages = rows);

    final unreadIds = <String>[];
    for (final row in rows) {
      final isMe = (row['is_me'] ?? 0) == 1;
      final status = (row['status'] ?? '').toString();
      if (!isMe && status != 'read') {
        final id = row['id'].toString();
        unreadIds.add(id);
      }
    }

    if (unreadIds.isNotEmpty) {
      await FirebaseChatService.instance.markMessagesAsRead(
        senderPin: widget.peerPin,
        messageIds: unreadIds,
      );
      await _loadMessagesOnly();
    }
  }

  Future<void> _sendText() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();

    await FirebaseChatService.instance.sendMessage(
      toPin: widget.peerPin,
      content: text,
      type: 'text',
    );
    await _loadMessagesOnly();
  }

  Future<void> _sendPing() async {
    await FirebaseChatService.instance.sendMessage(
      toPin: widget.peerPin,
      content: 'PING!!!',
      type: 'ping',
    );
    await _loadMessagesOnly();
  }

  String _formatStatusBadge(String status) {
    switch (status) {
      case 'read':
        return 'R';
      case 'delivered':
        return 'D';
      case 'sent':
        return '✓';
      default:
        return '...';
    }
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF14171C),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.peerName, style: const TextStyle(fontSize: 16)),
            Text(
              'PIN: ${widget.peerPin}',
              style: const TextStyle(fontSize: 11, color: Colors.lightBlueAccent),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF101318),
        foregroundColor: Colors.white,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: _sendPing,
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFFD32F2F),
                foregroundColor: Colors.white,
              ),
              child: const Text(
                'PING!!!',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _messages.length,
              itemBuilder: (context, index) {
                final m = _messages[index];
                final isMe = (m['is_me'] ?? 0) == 1;
                final isPing = (m['msg_type'] ?? 'text') == 'ping';
                final content = (m['content'] ?? '').toString();
                final status = (m['status'] ?? 'pending').toString();

                return Align(
                  alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isPing
                          ? const Color(0xFF4A1414)
                          : (isMe ? const Color(0xFF0D476A) : const Color(0xFF232933)),
                      borderRadius: BorderRadius.circular(10),
                      border: isPing
                          ? Border.all(color: Colors.redAccent, width: 1.5)
                          : null,
                    ),
                    child: Column(
                      crossAxisAlignment:
                          isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                      children: [
                        Text(
                          content,
                          style: TextStyle(
                            fontSize: isPing ? 18 : 15,
                            fontWeight: isPing ? FontWeight.bold : FontWeight.normal,
                            color: isPing ? Colors.redAccent.shade100 : Colors.white,
                          ),
                        ),
                        if (isMe) ...[
                          const SizedBox(height: 2),
                          Text(
                            _formatStatusBadge(status),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: status == 'read'
                                  ? Colors.lightBlueAccent
                                  : Colors.white60,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1, color: Color(0xFF282E38)),
          Container(
            color: const Color(0xFF1A1E24),
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'Ketik pesan...',
                      hintStyle: TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: Color(0xFF14171C),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _sendText(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _sendText,
                  icon: const Icon(Icons.send, color: Color(0xFF0098DA)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
