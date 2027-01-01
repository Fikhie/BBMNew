import 'package:material_ui/material_ui.dart';
import '../services/firebase_chat_service.dart';

/// Pemberitahuan permintaan kontak masuk dengan 3 opsi:
/// - Terima: muncul di kontak kedua HP.
/// - Tolak: hilangkan pemberitahuan (dan tidak masuk daftar kontak).
/// - Lewatkan: muncul di daftar kontak paling bawah sendiri dengan status Pending.
class ContactRequestConfirmHelper {
  static Widget buildIncomingRequestsBanner({
    required BuildContext context,
    required FirebaseChatService chatService,
  }) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: chatService.streamIncomingContactRequests(),
      builder: (context, snapshot) {
        final requests = snapshot.data ?? [];
        if (requests.isEmpty) return const SizedBox.shrink();

        return Column(
          children: requests.map((req) {
            final reqUid = (req['requesterUid'] ?? '').toString();
            final reqName = (req['requesterName'] ?? 'Pengguna tau').toString();
            final reqPin = (req['requesterPin'] ?? '').toString();

            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: const Color(0xFF1E232B),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Pemberitahuan Permintaan PIN',
                      style: TextStyle(
                        color: Color(0xFFF27624),
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$reqName${reqPin.isNotEmpty ? ' (PIN: $reqPin)' : ''} ingin menambahkan Anda lewat PIN.',
                      style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        TextButton(
                          onPressed: () async {
                            try {
                              await chatService.skipContactRequest(reqUid);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      '$reqName dilewatkan — muncul di paling bawah kontak dengan status Pending.',
                                    ),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Gagal melewatkan permintaan: $e')),
                                );
                              }
                            }
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.amber,
                          ),
                          child: const Text('Lewatkan'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            try {
                              await chatService.respondContactRequest(
                                requesterUid: reqUid,
                                accept: false,
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Permintaan dari $reqName ditolak.')),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Gagal menolak permintaan: $e')),
                                );
                              }
                            }
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                            side: const BorderSide(color: Colors.redAccent),
                          ),
                          child: const Text('Tolak'),
                        ),
                        ElevatedButton(
                          onPressed: () async {
                            try {
                              await chatService.respondContactRequest(
                                requesterUid: reqUid,
                                accept: true,
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('$reqName diterima — muncul di kontak kedua HP.'),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Gagal menerima permintaan: $e')),
                                );
                              }
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0098DA),
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Terima'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}
