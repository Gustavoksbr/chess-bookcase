import 'package:flutter/material.dart';

import '../chess/pgn_io.dart';
import '../theme.dart';
import '../i18n.dart';

class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.maxLines = 1,
    this.keyboardType,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final int maxLines;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr(label), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          maxLines: maxLines,
          minLines: 1,
          keyboardType: keyboardType,
          onChanged: onChanged,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(fontSize: 15, color: AppColors.textStrong),
          decoration: InputDecoration(hintText: hint),
        ),
      ],
    );
  }
}

/// Campo de data que guarda o valor no formato PGN (AAAA.MM.DD).
class DateField extends StatelessWidget {
  const DateField({super.key, required this.label, required this.value, required this.onChanged});
  final String label;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr(label), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        const SizedBox(height: 4),
        InkWell(
          onTap: () async {
            final now = DateTime.now();
            final picked = await showDatePicker(
              context: context,
              initialDate: parsePgnDate(value) ?? now,
              firstDate: DateTime(1800),
              lastDate: DateTime(now.year + 5),
            );
            if (picked != null) onChanged(pgnDateFrom(picked));
          },
          child: InputDecorator(
            decoration: InputDecoration(
              suffixIcon: value.isEmpty
                  ? const Icon(Icons.calendar_today_outlined, size: 18)
                  : IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => onChanged('')),
            ),
            child: Text(
              tr(value.isEmpty ? 'Escolher' : displayDate(value)),
              style: TextStyle(fontSize: 15, color: value.isEmpty ? AppColors.textFaint : AppColors.textStrong),
            ),
          ),
        ),
      ],
    );
  }
}

class ChoiceChips extends StatelessWidget {
  const ChoiceChips({super.key, required this.options, required this.selected, required this.onSelected, this.labels});
  final List<String> options;
  final String selected;
  final ValueChanged<String> onSelected;
  final Map<String, String>? labels;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final o in options)
          ChoiceChip(
            label: Text(tr(labels?[o] ?? o)),
            selected: o == selected,
            showCheckmark: false,
            selectedColor: AppColors.accent,
            backgroundColor: AppColors.background,
            side: BorderSide(color: o == selected ? AppColors.accent : AppColors.border),
            labelStyle: TextStyle(
              color: o == selected ? Colors.white : AppColors.text,
              fontWeight: o == selected ? FontWeight.w600 : FontWeight.w400,
            ),
            onSelected: (_) => onSelected(o == selected ? '' : o),
          ),
      ],
    );
  }
}
