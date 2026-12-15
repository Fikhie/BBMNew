import 'package:flutter/material.dart';
import '../services/firebase_chat_service.dart';

class AddGroupMembersDialog extends StatefulWidget {
  final String groupId;
  final String groupName;
  final FirebaseChatService chatService;

  const AddGroupMembersDialog({
    super.key,
    required this.groupId,
    required this.groupName,
    required this.chatService,
  });

  @override
  State<AddGroupMembersDialog> createState() => _AddGroupMembersDialogState();
}

class _AddGroupMembersDialogState extends State<AddGroupMembersDialog> {
  final Set<String> _selectedUids = {};
  bool _isSaving = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Tambah Teman ke "${widget.groupName}"'),
      content: SizedBox(
        width: double.maxFinite,
        height: 320,
        child: StreamBuilder<Set<String>>(
          stream: widget.chatService.streamGroupMemberUids(widget.groupId),
          builder: (context, memberSnap) {
            final existingMembers = memberSnap.data ?? <String>{};

            return StreamBuilder<List<Map<String, dynamic>>>(
              stream: widget.chatService.streamContacts(),
              builder: (context, contactSnap) {
                if (contactSnap.connectionState == ConnectionState.waiting &&
                    !contactSnap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final contacts = contactSnap.data ?? [];
                if (contacts.isEmpty) {
                  return const Center(
                    child: Text('Belum ada teman di daftar kontak Anda.'),
                  );
                }

                return ListView.builder(
                  itemCount: contacts.length,
                  itemBuilder: (context, index) {
                    final c = contacts[index];
                    final uid = (c['uid'] ?? '').toString().trim();
                    final name = (c['name'] ?? 'Kontak').toString();
                    final pin = (c['pin'] ?? '').toString();
                    final alreadyInGroup = existingMembers.contains(uid);
                    final isChecked = alreadyInGroup || _selectedUids.contains(uid);

                    return CheckboxListTile(
                      value: isChecked,
                      enabled: !alreadyInGroup && !_isSaving && uid.isNotEmpty,
                      title: Text(name),
                      subtitle: Text(
                        alreadyInGroup ? 'Sudah menjadi anggota grup' : 'PIN: $pin',
                      ),
                      onChanged: (val) {
                        setState(() {
                          if (val == true) {
                            _selectedUids.add(uid);
                          } else {
                            _selectedUids.remove(uid);
                          }
                        });
                      },
                    );
                  },
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context, false),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: (_selectedUids.isEmpty || _isSaving)
              ? null
              : () async {
                  setState(() => _isSaving = true);
                  try {
                    await widget.chatService.addMembersToGroup(
                      groupId: widget.groupId,
                      memberUids: _selectedUids.toList(),
                    );
                    if (!context.mounted) return;
                    Navigator.pop(context, true);
                  } catch (e) {
                    if (!context.mounted) return;
                    setState(() => _isSaving = false);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Gagal menambah anggota: $e')),
                    );
                  }
                },
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('Tambahkan (${_selectedUids.length})'),
        ),
      ],
    );
  }
}
