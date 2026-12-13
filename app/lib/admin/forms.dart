// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../core/data.dart' as db;

enum FieldKind { text, password, number, choice, multiple, toggle, date, time }

class FieldSpec {
  const FieldSpec(
    this.key,
    this.label, {
    this.kind = FieldKind.text,
    this.choices = const {},
    this.required = false,
    this.hint,
    this.lines = 1,
    this.minLength,
    this.maxLength,
  });
  final String key, label;
  final String? hint;
  final FieldKind kind;
  final Map<String, String> choices;
  final bool required;
  final int lines;
  final int? minLength, maxLength;
}

Future<db.Row?> editFields(
  BuildContext context,
  String title,
  List<FieldSpec> fields, {
  db.Row initial = const {},
  String action = 'Save',
  Widget? introduction,
}) => showDialog<db.Row>(
  context: context,
  builder: (context) => _Editor(title, fields, initial, action, introduction),
);

class _Editor extends StatefulWidget {
  const _Editor(
    this.title,
    this.fields,
    this.initial,
    this.action,
    this.introduction,
  );
  final Widget? introduction;
  final String title, action;
  final List<FieldSpec> fields;
  final db.Row initial;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  final form = GlobalKey<FormState>();
  late final data = Map<String, dynamic>.of(widget.initial);
  final controllers = <String, TextEditingController>{};

  TextEditingController controller(FieldSpec field) => controllers.putIfAbsent(
    field.key,
    () => TextEditingController(text: data[field.key]?.toString() ?? ''),
  );

  @override
  void dispose() {
    for (final item in controllers.values) {
      item.dispose();
    }
    super.dispose();
  }

  Widget field(FieldSpec spec) {
    final decoration = InputDecoration(
      labelText: spec.label,
      helperText: spec.hint,
      helperMaxLines: 3,
    );
    switch (spec.kind) {
      case FieldKind.toggle:
        return SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(spec.label),
          subtitle: spec.hint == null ? null : Text(spec.hint!),
          value: data[spec.key] == true,
          onChanged: (value) => setState(() => data[spec.key] = value),
        );
      case FieldKind.choice:
        return DropdownButtonFormField<String>(
          initialValue: spec.choices.containsKey(data[spec.key])
              ? data[spec.key] as String
              : null,
          decoration: decoration,
          isExpanded: true,
          items: [
            if (!spec.required)
              const DropdownMenuItem(value: '', child: Text('None')),
            for (final pair in spec.choices.entries)
              DropdownMenuItem(
                value: pair.key,
                child: Text(pair.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) =>
              setState(() => data[spec.key] = value == '' ? null : value),
          validator: (value) => spec.required && value == null
              ? 'Choose ${spec.label.toLowerCase()}'
              : null,
        );
      case FieldKind.multiple:
        final selected = (data[spec.key] as List? ?? []).cast<String>().toSet();
        return FormField<Set<String>>(
          initialValue: selected,
          validator: (_) => spec.required && selected.isEmpty
              ? 'Choose at least one option'
              : null,
          builder: (state) => InputDecorator(
            decoration: decoration.copyWith(errorText: state.errorText),
            child: Wrap(
              spacing: 6,
              runSpacing: 3,
              children: [
                if (spec.choices.isEmpty) const Text('No available options'),
                for (final item in spec.choices.entries)
                  FilterChip(
                    label: Text(item.value),
                    selected: selected.contains(item.key),
                    onSelected: (checked) => setState(() {
                      if (checked) {
                        selected.add(item.key);
                      } else {
                        selected.remove(item.key);
                      }
                      data[spec.key] = selected.toList();
                      state.didChange(selected);
                    }),
                  ),
              ],
            ),
          ),
        );
      case FieldKind.date:
      case FieldKind.time:
        final input = controller(spec);
        return TextFormField(
          controller: input,
          decoration: decoration.copyWith(
            suffixIcon: Icon(
              spec.kind == FieldKind.date
                  ? Icons.event_outlined
                  : Icons.schedule,
            ),
          ),
          readOnly: true,
          validator: (value) =>
              spec.required && (value == null || value.isEmpty)
              ? 'Choose ${spec.label.toLowerCase()}'
              : null,
          onTap: () async {
            if (spec.kind == FieldKind.date) {
              final selected = await showDatePicker(
                context: context,
                firstDate: DateTime(2020),
                lastDate: DateTime(2100),
                initialDate: DateTime.tryParse(input.text) ?? DateTime.now(),
              );
              if (selected != null && mounted) input.text = db.dayKey(selected);
            } else {
              final parts = input.text.split(':');
              final selected = await showTimePicker(
                context: context,
                initialTime: parts.length == 2
                    ? TimeOfDay(
                        hour: int.parse(parts[0]),
                        minute: int.parse(parts[1]),
                      )
                    : const TimeOfDay(hour: 9, minute: 0),
              );
              if (selected != null && mounted) {
                input.text =
                    '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}';
              }
            }
            data[spec.key] = input.text;
          },
        );
      case FieldKind.text:
      case FieldKind.password:
      case FieldKind.number:
        return TextFormField(
          controller: controller(spec),
          decoration: decoration,
          maxLines: spec.lines,
          maxLength: spec.maxLength,
          obscureText: spec.kind == FieldKind.password,
          keyboardType: spec.kind == FieldKind.number
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          onChanged: (value) => data[spec.key] = spec.kind == FieldKind.password
              ? value
              : value.trim(),
          validator: (value) {
            if (spec.required && (value == null || value.trim().isEmpty)) {
              return 'Enter ${spec.label.toLowerCase()}';
            }
            final minimum = spec.minLength;
            if (minimum != null && (value?.trim().length ?? 0) < minimum) {
              return 'Enter at least $minimum characters.';
            }
            if (spec.kind == FieldKind.number &&
                value != null &&
                value.isNotEmpty &&
                (num.tryParse(value) == null || !num.parse(value).isFinite)) {
              return 'Enter a valid number';
            }
            return null;
          },
        );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 580,
      child: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.introduction != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 13),
                  child: widget.introduction,
                ),
              for (final spec in widget.fields)
                if ((spec.key != 'policy' ||
                        data['teaching_kind'] == 'lab' &&
                            widget.initial['policy'] != 'by_session') &&
                    (spec.key != 'linked_subjects' ||
                        data['teaching_kind'] == 'lecture') &&
                    (spec.key != 'parent_lectures' ||
                        data['teaching_kind'] != 'lecture'))
                  Padding(
                    key: ValueKey(spec.key),
                    padding: const EdgeInsets.only(bottom: 13),
                    child: field(spec),
                  ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Back'),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) Navigator.pop(context, data);
        },
        child: Text(widget.action),
      ),
    ],
  );
}
