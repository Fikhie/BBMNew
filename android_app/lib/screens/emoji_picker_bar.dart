import 'package:material_ui/material_ui.dart';

class EmojiPickerBar extends StatefulWidget {
  final ValueChanged<String> onEmojiSelected;
  final bool isDark;

  const EmojiPickerBar({
    super.key,
    required this.onEmojiSelected,
    required this.isDark,
  });

  @override
  State<EmojiPickerBar> createState() => _EmojiPickerBarState();
}

class _EmojiPickerBarState extends State<EmojiPickerBar> {
  int _catIndex = 0;

  static const List<Map<String, dynamic>> _categories = [
    {
      'label': 'Kekinian',
      'emojis': [
        '😂', '🤣', '🫠', '🥺', '🤩', '😎', '🤯', '🫶',
        '🔥', '💯', '✨', '👀', '🫡', '🥳', '🙃', '😜',
        '❤️', '💚', '⚡', '🚀', '🎉', '☕', '👏', '🙌',
      ],
    },
    {
      'label': 'Ekspresi',
      'emojis': [
        '😀', '😁', '😅', '😊', '😍', '🥰', '😘', '😋',
        '🤔', '🤨', '😐', '😑', '🙄', '😏', '😔', '😪',
        '😭', '😤', '😡', '🤬', '😱', '🥶', '🤡', '😴',
      ],
    },
    {
      'label': 'Gestur & Simbol',
      'emojis': [
        '👍', '👎', '👌', '✌️', '🤞', '🤟', '🤘', '🤙',
        '💪', '🙏', '🤝', '💥', '💢', '💫', '⭐', '🌟',
        '🎯', '📌', '✅', '❌', '⚠️', '🔔', '💬', '📱',
      ],
    },
  ];

  @override
  Widget build(BuildContext context) {
    final emojis = List<String>.from(_categories[_catIndex]['emojis'] as List);
    final bgColor = widget.isDark ? const Color(0xFF191F28) : const Color(0xFFF8FAFC);
    final chipBg = widget.isDark ? const Color(0xFF242C38) : const Color(0xFFE9EEF5);
    final textColor = widget.isDark ? Colors.white : const Color(0xFF12161C);

    return Container(
      height: 215,
      color: bgColor,
      child: Column(
        children: [
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              scrollDirection: Axis.horizontal,
              itemCount: _categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final active = idx == _catIndex;
                return ChoiceChip(
                  label: Text(
                    _categories[idx]['label'].toString(),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: active ? FontWeight.bold : FontWeight.normal,
                      color: active ? Colors.white : textColor,
                    ),
                  ),
                  selected: active,
                  selectedColor: const Color(0xFF0098DA),
                  backgroundColor: chipBg,
                  onSelected: (_) => setState(() => _catIndex = idx),
                );
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 8,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
              ),
              itemCount: emojis.length,
              itemBuilder: (context, idx) {
                final emoji = emojis[idx];
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => widget.onEmojiSelected(emoji),
                  child: Center(
                    child: Text(
                      emoji,
                      style: const TextStyle(fontSize: 22),
                    ),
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
