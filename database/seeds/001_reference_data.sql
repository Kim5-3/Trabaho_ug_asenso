-- Reference data required for the system to operate. Idempotent (safe to re-run).
-- This is configuration/reference data, NOT demonstration records.

-- ---------- Roles ----------
INSERT INTO roles (code, name, description, self_registrable) VALUES
  ('resident',          'Resident / Jobseeker',        'Community member seeking jobs, training or livelihood', true),
  ('employer',          'Employer / Business Owner',   'Representative of a business that posts vacancies',     true),
  ('training_provider', 'Training Provider',           'Institution that offers training programmes',           true),
  ('peso_officer',      'PESO / Government Officer',   'Employment officer who verifies and monitors',          false),
  ('barangay_staff',    'Barangay Personnel',          'Assists residents within assigned barangays',           false),
  ('super_admin',       'Super Administrator',         'Full system administration',                            false)
ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, description = EXCLUDED.description,
  self_registrable = EXCLUDED.self_registrable;

-- ---------- Permissions ----------
INSERT INTO permissions (code, description) VALUES
  ('profile.manage_own',        'Manage own account and profile'),
  ('jobs.apply',                'Apply to job vacancies and track own applications'),
  ('recommendations.view_own',  'View own job recommendations and skills gap'),
  ('training.apply',            'Apply to training programmes'),
  ('livelihood.apply',          'Apply to livelihood programmes'),
  ('business.manage_own',       'Register and manage own business'),
  ('jobs.manage_own',           'Create and manage vacancies of own verified business'),
  ('applicants.review_own',     'Review applicants for own vacancies'),
  ('training.manage_own',       'Manage own training provider and programmes'),
  ('enrollments.review_own',    'Review enrollments for own programmes'),
  ('resident.read_scoped',      'Read resident profiles within assigned scope'),
  ('resident.assist_encode',    'Encode or update resident information on their behalf'),
  ('business.verify',           'Verify or reject businesses'),
  ('provider.verify',           'Verify or reject training providers'),
  ('jobs.approve',              'Approve or reject job vacancies'),
  ('training.approve',          'Approve or reject training programmes'),
  ('livelihood.manage',         'Manage livelihood providers, programmes and applications'),
  ('referrals.create',          'Create referrals for residents'),
  ('referrals.manage',          'Manage all referrals'),
  ('outcomes.manage',           'Record and confirm employment outcomes'),
  ('locations.manage',          'Manage service locations and verify coordinates'),
  ('analytics.view_citywide',   'View city-wide analytics'),
  ('analytics.view_barangay',   'View barangay-level analytics within scope'),
  ('reports.export',            'Generate and export reports'),
  ('notifications.broadcast',   'Send announcements'),
  ('matching.configure',        'Configure matching weights'),
  ('reference.manage',          'Manage categories, skills and barangays'),
  ('users.manage',              'Manage users, roles and account status'),
  ('settings.manage',           'Manage system settings'),
  ('audit.read',                'Read audit logs'),
  ('certificates.verify',       'Verify or reject residents'' certificates')
ON CONFLICT (code) DO UPDATE SET description = EXCLUDED.description;

-- ---------- Role → permission mapping ----------
WITH mapping(role_code, perm_code) AS (VALUES
  ('resident','profile.manage_own'), ('resident','jobs.apply'), ('resident','recommendations.view_own'),
  ('resident','training.apply'), ('resident','livelihood.apply'),

  ('employer','profile.manage_own'), ('employer','business.manage_own'), ('employer','jobs.manage_own'),
  ('employer','applicants.review_own'),

  ('training_provider','profile.manage_own'), ('training_provider','training.manage_own'),
  ('training_provider','enrollments.review_own'),

  ('barangay_staff','profile.manage_own'), ('barangay_staff','resident.read_scoped'),
  ('barangay_staff','resident.assist_encode'), ('barangay_staff','referrals.create'),
  ('barangay_staff','analytics.view_barangay'),

  ('peso_officer','profile.manage_own'), ('peso_officer','resident.read_scoped'),
  ('peso_officer','resident.assist_encode'), ('peso_officer','business.verify'),
  ('peso_officer','provider.verify'), ('peso_officer','jobs.approve'), ('peso_officer','training.approve'),
  ('peso_officer','livelihood.manage'), ('peso_officer','referrals.create'), ('peso_officer','referrals.manage'),
  ('peso_officer','outcomes.manage'), ('peso_officer','locations.manage'),
  ('peso_officer','analytics.view_citywide'), ('peso_officer','analytics.view_barangay'),
  ('peso_officer','reports.export'), ('peso_officer','notifications.broadcast'), ('peso_officer','certificates.verify')
)
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM mapping m
JOIN roles r ON r.code = m.role_code
JOIN permissions p ON p.code = m.perm_code
ON CONFLICT DO NOTHING;

-- Super admin gets every permission.
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM roles r CROSS JOIN permissions p WHERE r.code = 'super_admin'
ON CONFLICT DO NOTHING;

-- ---------- Education levels (rank drives matching) ----------
INSERT INTO education_levels (code, name, rank) VALUES
  ('none',              'No formal education',                0),
  ('elementary',        'Elementary level / graduate',        1),
  ('junior_high',       'Junior High School',                 2),
  ('senior_high',       'Senior High School graduate',        3),
  ('tech_voc',          'Technical-Vocational (TVET) graduate', 4),
  ('college_level',     'College level (undergraduate)',      5),
  ('college_graduate',  'College graduate',                   6),
  ('postgraduate',      'Post-graduate',                      7)
ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, rank = EXCLUDED.rank;

-- ---------- Job categories ----------
INSERT INTO job_categories (name) VALUES
  ('Administrative and Clerical'), ('Agriculture and Forestry'), ('Fisheries and Aquaculture'),
  ('Construction and Trades'), ('Electrical and Electronics'), ('Food Service and Hospitality'),
  ('Retail and Sales'), ('Customer Service'), ('Information Technology'), ('Education'),
  ('Healthcare'), ('Transportation and Logistics'), ('Manufacturing and Production'),
  ('Finance and Bookkeeping'), ('Security Services'), ('Domestic and Personal Services'),
  ('Government and Public Service'), ('Other')
ON CONFLICT (name) DO NOTHING;

-- ---------- Programme categories ----------
INSERT INTO program_categories (domain, name) VALUES
  ('training','Computer Literacy'), ('training','Technical Skills'), ('training','Electrical Installation'),
  ('training','Welding'), ('training','Food Preparation'), ('training','Bookkeeping'),
  ('training','Agriculture'), ('training','Fisheries'), ('training','Entrepreneurship'),
  ('training','Customer Service'), ('training','Other'),
  ('livelihood','Small Business Development'), ('livelihood','Entrepreneurship'),
  ('livelihood','Agriculture'), ('livelihood','Fisheries'), ('livelihood','Food Production'),
  ('livelihood','Cooperative Development'), ('livelihood','Skills-based Self-employment'),
  ('livelihood','Other')
ON CONFLICT (domain, name) DO NOTHING;

-- ---------- Skill categories and skills ----------
INSERT INTO skill_categories (name) VALUES
  ('Digital'), ('Office and Administration'), ('Trades and Technical'), ('Food and Hospitality'),
  ('Agriculture and Fisheries'), ('Business and Finance'), ('Interpersonal'), ('Transport'), ('Health and Care')
ON CONFLICT (name) DO NOTHING;

WITH s(name, cat) AS (VALUES
  ('Computer literacy','Digital'), ('Data entry','Digital'), ('Spreadsheet (Excel/Sheets)','Digital'),
  ('Word processing','Digital'), ('Social media management','Digital'), ('Basic programming','Digital'),
  ('Computer hardware servicing','Digital'),
  ('Filing and records management','Office and Administration'), ('Typing','Office and Administration'),
  ('Cash handling','Office and Administration'), ('Inventory management','Office and Administration'),
  ('Electrical installation','Trades and Technical'), ('Electrical maintenance','Trades and Technical'),
  ('Shielded metal arc welding (SMAW)','Trades and Technical'), ('Carpentry','Trades and Technical'),
  ('Masonry','Trades and Technical'), ('Plumbing','Trades and Technical'),
  ('Automotive servicing','Trades and Technical'), ('Small engine repair','Trades and Technical'),
  ('Cookery','Food and Hospitality'), ('Food safety and sanitation','Food and Hospitality'),
  ('Baking and pastry','Food and Hospitality'), ('Food and beverage service','Food and Hospitality'),
  ('Housekeeping','Food and Hospitality'), ('Food processing','Food and Hospitality'),
  ('Crop production','Agriculture and Fisheries'), ('Organic agriculture','Agriculture and Fisheries'),
  ('Livestock raising','Agriculture and Fisheries'), ('Aquaculture','Agriculture and Fisheries'),
  ('Fish processing','Agriculture and Fisheries'), ('Farm machinery operation','Agriculture and Fisheries'),
  ('Bookkeeping','Business and Finance'), ('Basic accounting','Business and Finance'),
  ('Sales','Business and Finance'), ('Business planning','Business and Finance'),
  ('Customer service','Interpersonal'), ('Communication (English)','Interpersonal'),
  ('Communication (Filipino/Cebuano)','Interpersonal'), ('Teamwork','Interpersonal'),
  ('Driving (light vehicles)','Transport'), ('Driving (heavy vehicles)','Transport'),
  ('Motorcycle driving','Transport'),
  ('Caregiving','Health and Care'), ('First aid','Health and Care')
)
INSERT INTO skills (name, category_id)
SELECT s.name, c.id FROM s JOIN skill_categories c ON c.name = s.cat
ON CONFLICT (name) DO NOTHING;

-- ---------- Barangays of Cabadbaran City ----------
-- Names only. reference_verified = false until confirmed against the PSA PSGC list by an administrator.
-- No coordinates are seeded: centroids/boundaries must come from a verified source.
INSERT INTO barangays (name) VALUES
  ('Antonio Luna'), ('Bay-ang'), ('Bayabas'), ('Caasinan'), ('Cabinet'), ('Calamba'), ('Calibunan'),
  ('Comagascas'), ('Concepcion'), ('Del Pilar'), ('Katugasan'), ('Kauswagan'), ('La Union'), ('Mabini'),
  ('Mahaba'), ('Poblacion 1'), ('Poblacion 2'), ('Poblacion 3'), ('Poblacion 4'), ('Poblacion 5'),
  ('Poblacion 6'), ('Poblacion 7'), ('Poblacion 8'), ('Poblacion 9'), ('Poblacion 10'), ('Poblacion 11'),
  ('Poblacion 12'), ('Puting Bato'), ('Sanghan'), ('Soriano'), ('Tolosa')
ON CONFLICT (city, name) DO NOTHING;

-- ---------- System settings ----------
INSERT INTO system_settings (key, value, description) VALUES
  ('matching.weights',
   '{"skills":0.40,"education":0.20,"experience":0.15,"location":0.15,"preference":0.10}',
   'Initial configurable weights for the weighted matching engine (not proven optimal).'),
  ('matching.min_score_to_recommend', '0.30', 'Results below this score are not shown as recommendations.'),
  ('privacy.notice_version', '"2026-12-draft"', 'Version of the privacy notice residents consent to. Requires DPO review.'),
  ('analytics.small_count_threshold', '5', 'Aggregates below this count are suppressed on public/barangay views.'),
  ('referrals.reminder_days', '14', 'Days an open referral waits before the resident and the referrer get one reminder.')
ON CONFLICT (key) DO NOTHING;
