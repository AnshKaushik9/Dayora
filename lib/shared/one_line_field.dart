import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Lines joined with spaces, for a field that has only one.
String oneLine(String text) => text.contains(RegExp(r'[\r\n]'))
    ? text.trim().replaceAll(RegExp(r'\s*[\r\n]+\s*'), ' ')
    : text;

/// A text field that is one line high. Enter and Next go on to [onNext].
///
/// Flutter removes the line breaks of pasted text, which would glue the words
/// together. Here they become spaces.
class OneLineField extends StatelessWidget {
  const OneLineField({
    required this.controller,
    required this.onChanged,
    required this.onNext,
    required this.style,
    required this.decoration,
    super.key,
  });
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onNext;
  final TextStyle style;
  final InputDecoration decoration;

  static Future<void> _paste(
    EditableTextState field,
    SelectionChangedCause cause,
  ) async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !field.mounted) return;
    final value = field.textEditingValue;
    final place = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final line = oneLine(text);
    field
      ..userUpdateTextEditingValue(
        TextEditingValue(
          text: value.text.replaceRange(place.start, place.end, line),
          selection: TextSelection.collapsed(offset: place.start + line.length),
        ),
        cause,
      )
      ..hideToolbar();
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      PasteTextIntent: CallbackAction<PasteTextIntent>(
        onInvoke: (intent) {
          final field = FocusManager.instance.primaryFocus?.context
              ?.findAncestorStateOfType<EditableTextState>();
          return field == null ? null : _paste(field, intent.cause);
        },
      ),
    },
    child: TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.next,
      // Replaces moving to whatever follows in the page.
      onEditingComplete: onNext,
      style: style,
      decoration: decoration,
      contextMenuBuilder: (context, field) =>
          AdaptiveTextSelectionToolbar.buttonItems(
            anchors: field.contextMenuAnchors,
            buttonItems: [
              for (final item in field.contextMenuButtonItems)
                item.type == ContextMenuButtonType.paste
                    ? item.copyWith(
                        onPressed: () =>
                            _paste(field, SelectionChangedCause.toolbar),
                      )
                    : item,
            ],
          ),
    ),
  );
}
