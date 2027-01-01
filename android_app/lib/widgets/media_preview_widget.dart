import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';

class MediaPreviewItem {
  final String id;
  final String type; // 'image' | 'video' | 'file'
  final String filePath;
  final String fileName;
  final String? compressionQuality; // 'HD' | '480' | null
  final String? base64Data;

  const MediaPreviewItem({
    required this.id,
    required this.type,
    required this.filePath,
    required this.fileName,
    this.compressionQuality,
    this.base64Data,
  });
}

class MediaPreviewBar extends StatefulWidget {
  final List<MediaPreviewItem> items;
  final VoidCallback onSendAll;
  final VoidCallback onClearAll;
  final void Function(List<MediaPreviewItem> selected) onForwardSelected;
  final void Function(List<MediaPreviewItem> selected) onSaveSelected;
  final void Function(List<MediaPreviewItem> selected) onDeleteSelected;

  const MediaPreviewBar({
    super.key,
    required this.items,
    required this.onSendAll,
    required this.onClearAll,
    required this.onForwardSelected,
    required this.onSaveSelected,
    required this.onDeleteSelected,
  });

  @override
  State<MediaPreviewBar> createState() => _MediaPreviewBarState();
}

class _MediaPreviewBarState extends State<MediaPreviewBar> {
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};

  void _toggleSelect(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
        if (_selectedIds.isEmpty) _selectionMode = false;
      } else {
        _selectionMode = true;
        _selectedIds.add(id);
      }
    });
  }

  List<MediaPreviewItem> _currentTargets() {
    if (_selectedIds.isEmpty) return widget.items;
    return widget.items.where((e) => _selectedIds.contains(e.id)).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();

    return Container(
      color: const Color(0xFF172230),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _selectionMode
                    ? '${_selectedIds.length} lampiran dipilih'
                    : 'Preview Lampiran (${widget.items.length})',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const Spacer(),
              if (!_selectionMode)
                TextButton.icon(
                  onPressed: widget.onSendAll,
                  icon: const Icon(Icons.send, size: 16, color: Colors.tealAccent),
                  label: const Text('Kirim', style: TextStyle(color: Colors.tealAccent)),
                ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, color: Colors.white),
                onSelected: (val) {
                  final targets = _currentTargets();
                  if (val == 'save') widget.onSaveSelected(targets);
                  if (val == 'delete') widget.onDeleteSelected(targets);
                  if (val == 'forward') widget.onForwardSelected(targets);
                  setState(() {
                    _selectedIds.clear();
                    _selectionMode = false;
                  });
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'save', child: Text('Simpan')),
                  PopupMenuItem(value: 'delete', child: Text('Hapus')),
                  PopupMenuItem(value: 'forward', child: Text('Teruskan')),
                ],
              ),
            ],
          ),
          SizedBox(
            height: 86,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: widget.items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final item = widget.items[index];
                final isSelected = _selectedIds.contains(item.id);
                Widget thumb;
                if (item.type == 'image' && item.filePath.isNotEmpty && File(item.filePath).existsSync()) {
                  thumb = Image.file(File(item.filePath), width: 82, height: 82, fit: BoxFit.cover);
                } else if (item.type == 'image' && (item.base64Data ?? '').isNotEmpty) {
                  thumb = Image.memory(base64Decode(item.base64Data!), width: 82, height: 82, fit: BoxFit.cover);
                } else {
                  thumb = Container(
                    width: 82,
                    height: 82,
                    color: Colors.black26,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          item.type == 'video' ? Icons.videocam : Icons.insert_drive_file,
                          color: Colors.white70,
                        ),
                        if (item.compressionQuality != null)
                          Text(
                            item.compressionQuality!,
                            style: const TextStyle(color: Colors.tealAccent, fontSize: 10),
                          ),
                      ],
                    ),
                  );
                }

                return GestureDetector(
                  onLongPress: () => _toggleSelect(item.id),
                  onTap: () {
                    if (_selectionMode) _toggleSelect(item.id);
                  },
                  child: Stack(
                    children: [
                      ClipRRect(borderRadius: BorderRadius.circular(8), child: thumb),
                      if (_selectionMode)
                        Positioned(
                          top: 2,
                          right: 2,
                          child: Container(
                            decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                            child: Icon(
                              isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                              color: isSelected ? Colors.tealAccent : Colors.white70,
                              size: 20,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
