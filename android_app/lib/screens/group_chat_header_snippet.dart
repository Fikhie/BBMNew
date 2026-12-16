// Contoh pemasangan pada header chat group saat nama group diklik:
GestureDetector(
  onTap: () async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => GroupInfoScreen(
          groupId: groupId,
          initialGroupName: groupName,
          initialPhotoBase64: groupPhotoBase64,
          initialMembers: groupMembers,
          initialAdminPins: groupAdminPins,
          currentUserPin: currentUserPin,
          currentUserName: currentUserName,
        ),
      ),
    );

    if (result != null && mounted) {
      if (result['deleted'] == true) {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        if (result['groupName'] != null) {
          groupName = result['groupName'].toString();
        }
        if (result['photoBase64'] != null) {
          groupPhotoBase64 = result['photoBase64']?.toString();
        }
      });
    }
  },
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text(
          groupName,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      const SizedBox(width: 4),
      const Icon(Icons.arrow_drop_down_rounded, size: 20),
    ],
  ),
)
