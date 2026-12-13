import 'package:flutter/material.dart';
import '../db/local_db.dart';
import '../services/socket_service.dart';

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
  List> _messages = [];

  @override
  void initState() {
    super.initState();
    _loadAndMarkRead();

    SocketService.instance.onMessage.listen((msg) {
      if ((msg['peerPin'] ?? '').toString().toUpperCase() ==
          widget.peerPin.toUpperCase()) {
        _loadAndMarkRead();
      }
    });

    SocketService.instance.onStatusUpdate.listen((_) {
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

    // Cari pesan dari teman (is_me == 0) yang belum ditandai read
    final unreadIds = <String>[];
    for (final row in rows) {
      final isMe = (row['is_me'] ?? 0) == 1;
      final status = (row['status'] ?? '').toString();
      if (!isMe && status != 'read') {
        final id = row['id'].toString();
        unreadIds.add(id);
        await LocalDb.instance.updateMessageStatus(id, 'read');
      }
    }

    if (unreadIds.isNotEmpty) {
      SocketService.instance.markMessagesAsRead(
        senderPin: widget.peerPin,
        messageIds: unreadIds,
      );
    }
  }

  Future<void> _sendText() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();

    await SocketService.instance.sendMessage(
      toPin: widget.peerPin,
      content: text,
      type: 'text',
    );
    await _loadMessagesOnly();
  }

  Future<void> _sendPing() async {
    await SocketService.instance.sendMessage(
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
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.peerName, style: const TextStyle(fontSize: 16)),
            Text(
              'PIN: ${widget.peerPin}',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: _sendPing,
              style: TextButton.styleFrom(
                backgroundColor: Colors.redAccent,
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
                          ? Colors.red.shade100
                          : (isMe ? Colors.blue.shade100 : Colors.grey.shade200),
                      borderRadius: BorderRadius.circular(10),
                      border: isPing
                          ? Border.all(color: Colors.red, width: 1.5)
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
                            color: isPing ? Colors.red.shade900 : Colors.black87,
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
                                  ? Colors.blue.shade800
                                  : Colors.black54,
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
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Ketik pesan...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _sendText(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _sendText,
                  icon: const Icon(Icons.send, color: Colors.blue),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
