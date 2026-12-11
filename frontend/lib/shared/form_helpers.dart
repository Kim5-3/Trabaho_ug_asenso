import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/api/api_client.dart';
import '../core/theme.dart';
import 'widgets.dart';

/// A modal form: validates, runs [onSubmit], shows API errors in place, closes on success.
/// Full-screen on phones, a dialog on larger screens.
class FormDialog extends StatefulWidget {
  const FormDialog({super.key, required this.title, required this.builder, required this.onSubmit, this.submitLabel = 'Save'});
  final String title;
  final String submitLabel;
  final List<Widget> Function(BuildContext context, StateSetter setState) builder;
  final Future<void> Function() onSubmit;

  static Future<bool?> show(
    BuildContext context, {
    required String title,
    required List<Widget> Function(BuildContext, StateSetter) builder,
    required Future<void> Function() onSubmit,
    String submitLabel = 'Save',
  }) =>
      showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => FormDialog(title: title, builder: builder, onSubmit: onSubmit, submitLabel: submitLabel),
      );

  @override
  State<FormDialog> createState() => _FormDialogState();
}

class _FormDialogState extends State<FormDialog> {
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit();
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      final details = e.fieldErrors.values.toSet().join('\n');
      setState(() => _error = details.isEmpty ? e.message : '${e.message}:\n$details');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 600;
    final body = Form(
      key: _form,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_error != null) ...[MessageBanner.error(_error!), const SizedBox(height: AppSpacing.md)],
          ...widget.builder(context, setState),
        ]),
      ),
    );
    final actions = [
      TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
      BusyButton(label: widget.submitLabel, busy: _busy, onPressed: _submit),
    ];

    if (phone) {
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.title),
            leading: IconButton(icon: const Icon(Icons.close), tooltip: 'Cancel', onPressed: _busy ? null : () => Navigator.pop(context, false)),
          ),
          body: body,
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [actions[0], const SizedBox(width: 8), actions[1]]),
            ),
          ),
        ),
      );
    }
    return AlertDialog(
      title: Text(widget.title),
      contentPadding: EdgeInsets.zero,
      content: SizedBox(width: 600, child: body),
      actions: actions,
    );
  }
}

/// Spacing helper for form columns.
const formGap = SizedBox(height: AppSpacing.md);

/// Date input bound to an ISO 'YYYY-MM-DD' string; opens a date picker.
class DateField extends StatefulWidget {
  const DateField({super.key, required this.label, required this.value, required this.onChanged, this.required = false, this.firstDate, this.lastDate, this.validator});
  final String label;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool required;
  final DateTime? firstDate, lastDate;
  final String? Function(String?)? validator;

  @override
  State<DateField> createState() => _DateFieldState();
}

class _DateFieldState extends State<DateField> {
  late final _ctrl = TextEditingController(text: _display(widget.value));

  static String _display(String? iso) =>
      iso == null || iso.isEmpty ? '' : DateFormat('MMM d, yyyy').format(DateTime.parse(iso));

  @override
  void didUpdateWidget(DateField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _ctrl.text = _display(widget.value);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.value != null && widget.value!.isNotEmpty ? DateTime.parse(widget.value!) : now,
      firstDate: widget.firstDate ?? DateTime(1940),
      lastDate: widget.lastDate ?? DateTime(now.year + 10),
    );
    if (picked != null) widget.onChanged(DateFormat('yyyy-MM-dd').format(picked));
  }

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: _ctrl,
        readOnly: true,
        onTap: _pick,
        decoration: InputDecoration(
          labelText: widget.label,
          suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
            if (!widget.required && (widget.value ?? '').isNotEmpty)
              IconButton(tooltip: 'Clear date', icon: const Icon(Icons.clear), onPressed: () => widget.onChanged(null)),
            IconButton(tooltip: 'Pick a date', icon: const Icon(Icons.calendar_today_outlined), onPressed: _pick),
          ]),
        ),
        validator: (_) {
          if (widget.required && (widget.value ?? '').isEmpty) return '${widget.label} is required';
          return widget.validator?.call(widget.value);
        },
      );
}

/// Dropdown for a list of reference items or a label map.
class SelectField<T> extends StatelessWidget {
  const SelectField({super.key, required this.label, required this.value, required this.options, required this.onChanged, this.required = false, this.emptyLabel = '— Not specified —'});
  final String label;

  /// Text for the empty choice: "Any" on search filters, "Not specified" on forms.
  final String emptyLabel;
  final T? value;
  final Map<T, String> options;
  final ValueChanged<T?> onChanged;
  final bool required;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<T>(
        initialValue: options.containsKey(value) ? value : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          if (!required) DropdownMenuItem<T>(value: null, child: Text(emptyLabel, style: const TextStyle(color: AppColors.textMuted))),
          for (final e in options.entries) DropdownMenuItem<T>(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onChanged,
        validator: required ? (v) => v == null ? 'Please choose: ${label.toLowerCase()}' : null : null,
      );
}

/// Two fields side-by-side on wide screens, stacked on narrow ones.
class FieldPair extends StatelessWidget {
  const FieldPair(this.a, this.b, {super.key});
  final Widget a, b;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) => c.maxWidth > 460
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: a),
                const SizedBox(width: AppSpacing.md),
                Expanded(child: b),
              ])
            : Column(children: [a, formGap, b]),
      );
}
