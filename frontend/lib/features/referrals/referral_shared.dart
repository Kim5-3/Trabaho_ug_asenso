import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart' show StatusBadge;
import '../auth/auth_controller.dart';
import '../profile/profile_controller.dart' show Json;

const referralStatusLabels = {
  'open': 'Open',
  'acknowledged': 'Acknowledged',
  'in_progress': 'In progress (applied)',
  'closed_success': 'Successful',
  'closed_unsuccessful': 'Not successful',
  'cancelled': 'Cancelled',
};

const referralTypeLabels = {
  'job': 'Job vacancy',
  'training': 'Training programme',
  'livelihood': 'Livelihood programme',
  'service': 'Service office',
};

const outcomeTypeLabels = {
  'hired': 'Hired',
  'self_employed': 'Self-employed',
  'livelihood_started': 'Livelihood started',
  'training_completed': 'Training completed',
  'other': 'Other',
};

const outcomeReviewLabels = {'pending': 'Awaiting PESO review', 'confirmed': 'Confirmed', 'rejected': 'Not confirmed'};

/// Changes staff may record by hand from each status (mirrors the backend workflow).
const referralNextSteps = <String, List<String>>{
  'open': ['acknowledged', 'in_progress', 'closed_success', 'closed_unsuccessful', 'cancelled'],
  'acknowledged': ['in_progress', 'closed_success', 'closed_unsuccessful', 'cancelled'],
  'in_progress': ['closed_success', 'closed_unsuccessful', 'cancelled'],
};
const referralActive = ['open', 'acknowledged', 'in_progress'];

Color referralStatusColor(String? s) => switch (s) {
      'closed_success' => AppColors.success,
      'closed_unsuccessful' => AppColors.danger,
      'cancelled' => AppColors.textMuted,
      'in_progress' => AppColors.teal,
      _ => AppColors.amber,
    };

Color outcomeReviewColor(String? s) => switch (s) {
      'confirmed' => AppColors.success,
      'rejected' => AppColors.danger,
      _ => AppColors.amber,
    };

class ColoredChip extends StatelessWidget {
  const ColoredChip(this.text, this.color, {super.key});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => StatusBadge(text, color: color);
}

Widget referralChip(String? status) => ColoredChip(labelOf(referralStatusLabels, status), referralStatusColor(status));
Widget outcomeChip(String? status) => ColoredChip(labelOf(outcomeReviewLabels, status), outcomeReviewColor(status));

/// Slip codes are shown as XXXXX-XXXXX for readability.
String formatReference(String? ref) => ref == null || ref.length != 10 ? (ref ?? '') : '${ref.substring(0, 5)}-${ref.substring(5)}';

String shortDate(Object? iso) => iso == null ? '—' : DateFormat('MMM d, yyyy').format(DateTime.parse(iso as String).toLocal());

/// Public page of the opportunity a referral points to, if any.
String? targetLink(Json r) => switch (r['referral_type']) {
      'job' when r['vacancy_id'] != null => '/jobs/${r['vacancy_id']}',
      'training' when r['training_program_id'] != null => '/training/${r['training_program_id']}',
      'livelihood' when r['livelihood_program_id'] != null => '/livelihood/${r['livelihood_program_id']}',
      _ => null,
    };

String targetText(Json r) {
  final title = r['target_title'] as String?;
  if (title == null) return 'Service office (see slip note)';
  return [title, r['target_org']].whereType<String>().join(' — ');
}

/// Search-and-pick field: type, press search, choose one of the results.
class SearchPick extends StatefulWidget {
  const SearchPick({super.key, required this.label, required this.search, required this.onPicked, this.initial, this.hint});
  final String label;
  final String? hint;
  final Future<List<({String id, String title, String subtitle})>> Function(String q) search;
  final ValueChanged<({String id, String title, String subtitle})?> onPicked;
  final ({String id, String title, String subtitle})? initial;

  @override
  State<SearchPick> createState() => _SearchPickState();
}

class _SearchPickState extends State<SearchPick> {
  final _q = TextEditingController();
  late ({String id, String title, String subtitle})? _picked = widget.initial;
  List<({String id, String title, String subtitle})>? _results;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.search(_q.text.trim());
      if (mounted) setState(() => _results = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_picked != null) {
      return InputDecorator(
        decoration: InputDecoration(labelText: widget.label),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_picked!.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (_picked!.subtitle.isNotEmpty) Text(_picked!.subtitle, style: const TextStyle(color: AppColors.textMuted)),
            ]),
          ),
          TextButton(
            onPressed: () {
              setState(() => _picked = null);
              widget.onPicked(null);
            },
            child: const Text('Change'),
          ),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: _q,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _run(),
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: widget.hint,
          suffixIcon: _busy
              ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(tooltip: 'Search', icon: const Icon(Icons.search), onPressed: _run),
        ),
      ),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
      if (_results != null && _results!.isEmpty)
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Nothing found.', style: TextStyle(color: AppColors.textMuted))),
      for (final r in _results ?? const <({String id, String title, String subtitle})>[])
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.add_circle_outline),
          title: Text(r.title),
          subtitle: r.subtitle.isEmpty ? null : Text(r.subtitle),
          onTap: () {
            setState(() => _picked = r);
            widget.onPicked(r);
          },
        ),
    ]);
  }
}

typedef Pick = ({String id, String title, String subtitle});

Future<List<Pick>> searchResidents(ApiClient api, String q) async {
  final body = await api.get('/residents', query: {'q': q, 'pageSize': 8}) as Json;
  return [
    for (final r in (body['data'] as List).cast<Json>())
      (id: r['id'] as String, title: '${r['first_name']} ${r['last_name']}', subtitle: (r['barangay_name'] ?? '') as String),
  ];
}

/// Open opportunities (or verified service offices) the resident can be referred to.
Future<List<Pick>> searchTargets(ApiClient api, String type, String q) async {
  if (type == 'service') {
    final body = await api.get('/map/features', query: {'layers': 'services'}) as Json;
    final items = [
      for (final f in (body['features'] as List).cast<Json>())
        for (final i in ((f['properties'] as Json)['items'] as List).cast<Json>()) i,
    ];
    final needle = q.toLowerCase();
    return [
      for (final i in items)
        if (needle.isEmpty || (i['title'] as String).toLowerCase().contains(needle))
          (id: i['id'] as String, title: i['title'] as String, subtitle: (i['subtitle'] ?? '') as String),
    ];
  }
  final path = {'job': '/vacancies', 'training': '/training-programs', 'livelihood': '/livelihood/programs'}[type]!;
  final body = await api.get(path, query: {'q': q, 'pageSize': 8}) as Json;
  return [
    for (final r in (body['data'] as List).cast<Json>())
      (
        id: r['id'] as String,
        title: r['title'] as String,
        subtitle: (r['business_trade_name'] ?? r['business_name'] ?? r['provider_name'] ?? '') as String,
      ),
  ];
}

/// New referral. [resident] / [type]+[target] can be preset from the page that opened it.
Future<Json?> showNewReferralDialog(BuildContext context, WidgetRef ref, {Pick? resident, String? type, Pick? target}) async {
  final api = ref.read(apiClientProvider);
  Pick? who = resident;
  String kind = type ?? 'job';
  Pick? what = target;
  final reason = TextEditingController();
  final slipNote = TextEditingController();
  Json? created;
  final ok = await FormDialog.show(
    context,
    title: 'New referral',
    submitLabel: 'Create referral',
    onSubmit: () async {
      if (who == null) throw ApiException(400, 'MISSING', 'Choose the resident');
      if (kind != 'service' && what == null) throw ApiException(400, 'MISSING', 'Choose what the resident is referred to');
      created = await api.post('/referrals', {
        'residentId': who!.id,
        'referralType': kind,
        'targetId': what?.id,
        'reason': reason.text.trim(),
        'slipNote': slipNote.text.trim().isEmpty ? null : slipNote.text.trim(),
      }) as Json;
    },
    builder: (context, setState) => [
      SearchPick(
        label: 'Resident',
        hint: 'Search by name. Only residents you are allowed to see are listed.',
        initial: who,
        search: (q) => searchResidents(api, q),
        onPicked: (p) => setState(() => who = p),
      ),
      formGap,
      SelectField<String>(
        label: 'Refer to',
        value: kind,
        required: true,
        options: referralTypeLabels,
        onChanged: (v) => setState(() {
          kind = v ?? 'job';
          what = null;
        }),
      ),
      formGap,
      SearchPick(
        key: ValueKey('target-$kind'),
        label: kind == 'service' ? 'Office (optional)' : 'Opportunity',
        hint: kind == 'service'
            ? 'Offices with a verified map pin. If the office is not listed, describe it in the slip note.'
            : 'Only listings that are open for applications are shown.',
        initial: what,
        search: (q) => searchTargets(api, kind, q),
        onPicked: (p) => setState(() => what = p),
      ),
      formGap,
      TextFormField(
        controller: reason,
        maxLines: 3,
        decoration: const InputDecoration(labelText: 'Reason for the referral', helperText: 'The resident can see this. Do not include sensitive details.'),
        validator: (s) => (s ?? '').trim().isEmpty ? 'Required' : null,
      ),
      formGap,
      TextFormField(
        controller: slipNote,
        maxLines: 2,
        decoration: InputDecoration(
          labelText: kind == 'service' && what == null ? 'Slip note — where to go' : 'Slip note (optional)',
          helperText: 'Printed on the slip for the receiving employer or office.',
        ),
        validator: (s) => kind == 'service' && what == null && (s ?? '').trim().isEmpty ? 'Describe where the resident should go' : null,
      ),
    ],
  );
  return ok == true ? created : null;
}

/// PESO records an outcome it has checked itself (confirmed at once).
Future<bool?> showRecordOutcomeDialog(BuildContext context, WidgetRef ref, {Pick? resident, String? referralId}) {
  final api = ref.read(apiClientProvider);
  Pick? who = resident;
  String type = 'hired';
  String? start;
  final title = TextEditingController(), employer = TextEditingController(), notes = TextEditingController();
  return FormDialog.show(
    context,
    title: 'Record an outcome',
    submitLabel: 'Record',
    onSubmit: () async {
      if (who == null) throw ApiException(400, 'MISSING', 'Choose the resident');
      await api.post('/outcomes', {
        'residentId': who!.id,
        'outcomeType': type,
        'positionTitle': title.text.trim().isEmpty ? null : title.text.trim(),
        'employerName': employer.text.trim().isEmpty ? null : employer.text.trim(),
        'startDate': start,
        'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
        'referralId': referralId,
      });
    },
    builder: (context, setState) => [
      const Text('Record only outcomes you have checked (e.g. with the employer). It is saved as confirmed.',
          style: TextStyle(color: AppColors.textMuted)),
      formGap,
      SearchPick(label: 'Resident', initial: who, search: (q) => searchResidents(api, q), onPicked: (p) => setState(() => who = p)),
      if (referralId != null) const Padding(padding: EdgeInsets.only(top: 6), child: Text('The referral will be closed as successful.')),
      formGap,
      ..._outcomeFields(setState, type: type, onType: (v) => type = v, title: title, employer: employer, notes: notes,
          start: start, onStart: (v) => start = v, types: const ['hired', 'self_employed', 'other']),
    ],
  );
}

/// Resident reports their own outcome (pending until PESO reviews it).
Future<bool?> showReportOutcomeDialog(BuildContext context, WidgetRef ref) {
  String type = 'hired';
  String? start;
  final title = TextEditingController(), employer = TextEditingController(), notes = TextEditingController();
  return FormDialog.show(
    context,
    title: 'Report an outcome',
    submitLabel: 'Send to PESO',
    onSubmit: () => ref.read(apiClientProvider).post('/outcomes/mine', {
      'outcomeType': type,
      'positionTitle': title.text.trim().isEmpty ? null : title.text.trim(),
      'employerName': employer.text.trim().isEmpty ? null : employer.text.trim(),
      'startDate': start,
      'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
    }),
    builder: (context, setState) => [
      const Text('Found work or started a business? Let PESO know. PESO may contact you or the employer to confirm it. '
          'This helps the city see which programmes work.', style: TextStyle(color: AppColors.textMuted)),
      formGap,
      ..._outcomeFields(setState, type: type, onType: (v) => type = v, title: title, employer: employer, notes: notes,
          start: start, onStart: (v) => start = v, types: const ['hired', 'self_employed', 'other']),
    ],
  );
}

List<Widget> _outcomeFields(
  StateSetter setState, {
  required String type,
  required ValueChanged<String> onType,
  required TextEditingController title,
  required TextEditingController employer,
  required TextEditingController notes,
  required String? start,
  required ValueChanged<String?> onStart,
  required List<String> types,
}) =>
    [
      SelectField<String>(
        label: 'What happened',
        value: type,
        required: true,
        options: {for (final t in types) t: outcomeTypeLabels[t]!},
        onChanged: (v) => setState(() => onType(v ?? 'hired')),
      ),
      formGap,
      TextFormField(
        controller: title,
        decoration: InputDecoration(labelText: type == 'hired' ? 'Job title' : 'Job title / kind of business (optional)'),
        validator: (s) => type == 'hired' && (s ?? '').trim().isEmpty ? 'Enter the job title' : null,
      ),
      formGap,
      TextFormField(controller: employer, decoration: InputDecoration(labelText: type == 'hired' ? 'Employer (optional)' : 'Business name (optional)')),
      formGap,
      DateField(label: 'Start date (optional)', value: start, onChanged: (v) => setState(() => onStart(v)), lastDate: DateTime.now().add(const Duration(days: 90))),
      formGap,
      TextFormField(controller: notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes (optional)')),
    ];
