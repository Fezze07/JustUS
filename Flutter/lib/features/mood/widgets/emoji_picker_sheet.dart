import 'package:material_ui/material_ui.dart';
import 'package:justus/all_imports.dart';

class EmojiPickerSheet extends StatefulWidget {
  const EmojiPickerSheet({
    super.key,
    required this.title,
    required this.onEmojiSelected,
    this.initialEmoji,
    this.recentEmojis = const [],
  });

  final String title;
  final String? initialEmoji;
  final List<String> recentEmojis;

  /// Returns true when the selection was accepted; the sheet closes only then.
  final bool Function(String emoji) onEmojiSelected;

  @override
  State<EmojiPickerSheet> createState() => _EmojiPickerSheetState();
}

class _EmojiPickerSheetState extends State<EmojiPickerSheet> {
  final TextEditingController _emojiController = TextEditingController();
  String? _errorText;

  final List<String> _defaultEmojis = [
    '😀',
    '😃',
    '😄',
    '😁',
    '😆',
    '😅',
    '🤣',
    '😂',
    '🙂',
    '🙃',
    '😉',
    '😊',
    '😇',
    '🥰',
    '😍',
    '🤩',
    '😘',
    '😗',
    '😚',
    '😙',
    '😋',
    '😛',
    '😜',
    '🤪',
    '😝',
    '🤑',
    '🤗',
    '🤭',
    '🤫',
    '🤔',
    '🤐',
    '🤨',
    '😐',
    '😑',
    '😶',
    '😏',
    '😒',
    '🙄',
    '😬',
    '🤥',
    '😌',
    '😔',
    '😪',
    '🤤',
    '😴',
    '😷',
    '🤒',
    '🤕',
  ];

  List<String> get _displayEmojis {
    final display = <String>[];
    for (final emoji in widget.recentEmojis) {
      if (!display.contains(emoji)) {
        display.add(emoji);
      }
    }
    for (final emoji in _defaultEmojis) {
      if (display.length >= _defaultEmojis.length) break;
      if (!display.contains(emoji)) {
        display.add(emoji);
      }
    }

    return display;
  }

  void _addEmoji() {
    final input = _emojiController.text.trim();
    if (input.isEmpty) {
      setState(() => _errorText = context.loc.mood_enterEmoji);

      return;
    }

    if (input.characters.length != 1) {
      setState(() => _errorText = context.loc.mood_enterSingleEmoji);

      return;
    }

    _select(input);
  }

  void _select(String emoji) {
    if (widget.onEmojiSelected(emoji)) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _emojiController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final emojisToDisplay = _displayEmojis;

    return VPSheet(
      title: widget.title,
      maxHeightFactor: 0.85,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: VPTextField(
                controller: _emojiController,
                hint: context.loc.mood_enterEmoji,
                errorText: _errorText,
                onChanged: (_) {
                  if (_errorText != null) {
                    setState(() => _errorText = null);
                  }
                },
                onSubmitted: (_) => _addEmoji(),
              ),
            ),
            const SizedBox(width: 16),
            GestureDetector(
              onTap: _addEmoji,
              child: Container(
                height: 56, // Match the typical TextField height
                width: 56,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppPalette.brandGradientAccent,
                      context.palette.primary
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  boxShadow: [
                    BoxShadow(
                      color: context.palette.primary.withValues(alpha: 0.4),
                      blurRadius: 8,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(Icons.add,
                    color: context.palette.contentPrimary, size: 28),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Divider(color: context.palette.overlay),
        const SizedBox(height: 16),
        Expanded(
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 6,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: emojisToDisplay.length,
            itemBuilder: (context, index) {
              final emoji = emojisToDisplay[index];

              return GestureDetector(
                onTap: () => _select(emoji),
                child: Container(
                  decoration: BoxDecoration(
                    color: context.palette.border,
                    shape: BoxShape.circle,
                    border: emoji == widget.initialEmoji
                        ? Border.all(color: context.palette.primary, width: 2)
                        : null,
                  ),
                  alignment: Alignment.center,
                  child:
                      Text(emoji, style: AppTypography.emojiMedium.copyWith()),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
