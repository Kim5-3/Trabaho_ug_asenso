/// Human-readable labels for API enum values. Keys match the database CHECK constraints.
const employmentStatusLabels = {
  'unemployed': 'Unemployed',
  'underemployed': 'Underemployed',
  'employed': 'Employed',
  'self_employed': 'Self-employed',
  'student': 'Student',
  'out_of_school_youth': 'Out-of-school youth',
  'farmer': 'Farmer',
  'fisherfolk': 'Fisherfolk',
  'livelihood_seeker': 'Livelihood seeker',
};

const preferredLocationLabels = {
  'own_barangay': 'My own barangay',
  'within_city': 'Within Cabadbaran City',
  'within_province': 'Within Agusan del Norte',
  'within_region': 'Within Caraga Region',
  'anywhere': 'Anywhere',
};

const workArrangementLabels = {
  'any': 'Any arrangement',
  'onsite': 'On-site',
  'remote': 'Remote / work from home',
  'hybrid': 'Hybrid',
};

const employmentTypeLabels = {
  'full_time': 'Full-time',
  'part_time': 'Part-time',
  'contract': 'Contract / project',
  'seasonal': 'Seasonal',
  'internship': 'Internship / OJT',
  'self_employment': 'Self-employment',
};

const sexLabels = {
  'female': 'Female',
  'male': 'Male',
  'prefer_not_to_say': 'Prefer not to say',
};

const proficiencyLabels = {1: 'Basic', 2: 'Intermediate', 3: 'Advanced', 4: 'Expert'};

const verificationLabels = {
  'pending': 'Not yet verified',
  'verified': 'Verified',
  'rejected': 'Rejected',
  'suspended': 'Suspended',
};

String labelOf(Map<String, String> map, Object? key) => map[key] ?? (key?.toString() ?? '—');
