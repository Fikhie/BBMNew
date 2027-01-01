import 'package:material_ui/material_ui.dart';

import 'group_info_screen.dart';

class GroupChatHeaderSnippet extends StatefulWidget {
  final String groupId;
  final String initialGroupName;
  final String? initialPhotoBase64;
  final List<Map<String, dynamic>> initialMembers;
  final List<String> initialAdminPins;
  final String currentUserPin;
  final String currentUserName;

  const GroupChatHeaderSnippet({
    super.key,
    required this.groupId,
    required this.initialGroupName,
    this.initialPhotoBase64,
    this.initialMembers = const [],
    this.initialAdminPins = const [],
    required this.currentUserPin,
    required this.currentUserName,
  });

  @override
  State<GroupChatHeaderSnippet> createState() => _GroupChatHeaderSnippetState();
}

class _GroupChatHeaderSnippetState extends State<GroupChatHeaderSnippet> {
  late String _groupName;
  String? _groupPhotoBase64;

  @override
  void initState() {
    super.initState();
    _groupName = widget.initialGroupName;
    _groupPhotoBase64 = widget.initialPhotoBase64;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () async {
        final result = await Navigator.push<Map<String, dynamic>>(
          context,
          MaterialPageRoute(
            builder: (_) => GroupInfoScreen(
              groupId: widget.groupId,
              initialGroupName: _groupName,
              initialPhotoBase64: _groupPhotoBase64,
              initialMembers: widget.initialMembers,
              initialAdminPins: widget.initialAdminPins,
              currentUserPin: widget.currentUserPin,
              currentUserName: widget.currentUserName,
            ),
          ),
        );

        if (result == null || !mounted) {
          return;
        }
        if (result['deleted'] == true) {
          Navigator.pop(context, true);
          return;
        }

        setState(() {
          if (result['groupName'] != null) {
            _groupName = result['groupName'].toString();
          }
          if (result['photoBase64'] != null) {
            _groupPhotoBase64 = result['photoBase64']?.toString();
          }
        });
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              _groupName,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 4),
          const Icon(Icons.arrow_drop_down_rounded, size: 20),
        ],
      ),
    );
  }
}
