'use strict';
// Pure unit tests of the weighted matching engine (no database).
const e = require('../src/services/matching/engine');

const W = e.DEFAULT_WEIGHTS;
const TODAY = new Date('2026-12-06');

const resident = (o = {}) => ({
  barangayId: 1, municipality: 'Cabadbaran City', educationRank: 3,
  skills: new Map([[10, { proficiency: 3 }], [11, { proficiency: 1 }]]),
  experiences: [], preferredCategoryIds: [], preferredEmploymentTypes: [], workArrangement: 'any',
  preferredLocation: 'within_city', expectedSalaryMin: null, ...o,
});
const vacancy = (o = {}) => ({
  categoryId: 5, minEducationRank: null, minEducationName: null, educationMandatory: false,
  minExperienceMonths: 0, experienceMandatory: false, skills: [], barangayId: 1, barangayName: 'B1',
  municipality: 'Cabadbaran City', workArrangement: 'onsite', employmentType: 'full_time',
  salaryMin: null, salaryMax: null, salaryPeriod: 'monthly', ...o,
});

describe('weights', () => {
  test('defaults are the documented 0.40/0.20/0.15/0.15/0.10 and sum to 1', () => {
    expect(W).toEqual({ skills: 0.4, education: 0.2, experience: 0.15, location: 0.15, preference: 0.1 });
    expect(() => e.normaliseWeights(W)).not.toThrow();
  });
  test('rejects weights that do not sum to 1, are negative or missing', () => {
    expect(() => e.normaliseWeights({ ...W, skills: 0.5 })).toThrow(/add up to 1/);
    expect(() => e.normaliseWeights({ ...W, skills: -0.1, education: 0.7 })).toThrow(/Invalid weight/);
    expect(() => e.normaliseWeights({ skills: 1 })).toThrow(/Invalid weight/);
  });
});

describe('skills component', () => {
  const skills = [
    { skillId: 10, name: 'Baking', isMandatory: true, minProficiency: 2 },
    { skillId: 11, name: 'Cashiering', isMandatory: false, minProficiency: 2 },
    { skillId: 12, name: 'Driving', isMandatory: false, minProficiency: 1 },
  ];
  test('mandatory counts double; partial credit by proficiency ratio; missing gets none', () => {
    const s = e.scoreSkills(resident(), vacancy({ skills }));
    // earned = 2 (baking) + 1*(1/2) (cashiering partial) + 0 = 2.5; total = 2+1+1 = 4
    expect(s.score).toBeCloseTo(2.5 / 4, 6);
    expect(s.matched.map((x) => x.name)).toEqual(['Baking']);
    expect(s.partial.map((x) => x.name)).toEqual(['Cashiering']);
    expect(s.missing.map((x) => x.name)).toEqual(['Driving']);
    expect(s.unmet).toEqual([]);
  });
  test('a mandatory skill below the required level is reported as unmet', () => {
    const s = e.scoreSkills(resident({ skills: new Map([[10, { proficiency: 1 }]]) }), vacancy({ skills }));
    expect(s.unmet).toEqual(['Skill: Baking (Intermediate or higher)']);
  });
  test('no listed skills → full credit with an explanation', () => {
    const s = e.scoreSkills(resident(), vacancy());
    expect(s.score).toBe(1);
    expect(s.reasons[0]).toMatch(/did not list/);
  });
});

describe('education component', () => {
  test('meets → 1, one level below → 0.5, two below → 0, unknown → 0', () => {
    const v = vacancy({ minEducationRank: 4, minEducationName: 'TVET graduate' });
    expect(e.scoreEducation(resident({ educationRank: 6 }), v).score).toBe(1);
    expect(e.scoreEducation(resident({ educationRank: 3 }), v).score).toBe(0.5);
    expect(e.scoreEducation(resident({ educationRank: 2 }), v).score).toBe(0);
    expect(e.scoreEducation(resident({ educationRank: null }), v).score).toBe(0);
  });
  test('unmet is reported only when mandatory', () => {
    const v = { minEducationRank: 4, minEducationName: 'TVET graduate' };
    expect(e.scoreEducation(resident({ educationRank: 3 }), vacancy(v)).unmet).toEqual([]);
    expect(e.scoreEducation(resident({ educationRank: 3 }), vacancy({ ...v, educationMandatory: true })).unmet).toEqual(['Education: TVET graduate']);
  });
});

describe('experience component', () => {
  test('overlapping periods are counted once', () => {
    const m = e.monthsCovered([
      { start: new Date('2025-01-01'), end: new Date('2025-07-01') },
      { start: new Date('2025-04-01'), end: new Date('2025-10-01') },
    ]);
    expect(m).toBeCloseTo(273 / 30.4375, 3); // Jan 1 → Oct 1 2025 = 273 days
  });
  test('same-category months count fully, other categories half; capped at 1', () => {
    const exp = [
      { categoryId: 5, startDate: '2025-12-06', endDate: null, isCurrent: true },        // 12 months same category
      { categoryId: 9, startDate: '2023-12-06', endDate: '2024-12-06', isCurrent: false }, // 12 months other → 6
    ];
    const s = e.scoreExperience(resident({ experiences: exp }), vacancy({ minExperienceMonths: 36 }), TODAY);
    expect(s.relevantMonths).toBeCloseTo(18, 0);
    expect(s.score).toBeCloseTo(0.5, 1);
    expect(e.scoreExperience(resident({ experiences: exp }), vacancy({ minExperienceMonths: 6 }), TODAY).score).toBe(1);
  });
  test('mandatory experience unmet when total is below the requirement', () => {
    const s = e.scoreExperience(resident(), vacancy({ minExperienceMonths: 12, experienceMandatory: true }), TODAY);
    expect(s.score).toBe(0);
    expect(s.unmet).toEqual(['Experience: at least 1 yr']);
  });
});

describe('location component (administrative areas; no resident coordinates)', () => {
  test('remote = 1, same barangay = 1, same city = 0.8 (0.5 if resident prefers own barangay)', () => {
    expect(e.scoreLocation(resident(), vacancy({ workArrangement: 'remote', municipality: 'Butuan City', barangayId: null })).score).toBe(1);
    expect(e.scoreLocation(resident(), vacancy()).score).toBe(1);
    expect(e.scoreLocation(resident(), vacancy({ barangayId: 2 })).score).toBe(0.8);
    expect(e.scoreLocation(resident({ preferredLocation: 'own_barangay' }), vacancy({ barangayId: 2 })).score).toBe(0.5);
  });
  test('outside the city depends on how far the resident is willing to go', () => {
    const v = vacancy({ municipality: 'Butuan City', barangayId: null });
    expect(e.scoreLocation(resident({ preferredLocation: 'within_city' }), v).score).toBe(0.2);
    expect(e.scoreLocation(resident({ preferredLocation: 'anywhere' }), v).score).toBe(0.7);
  });
});

describe('preference component', () => {
  test('neutral 0.5 with a hint when nothing is stated', () => {
    const s = e.scorePreference(resident(), vacancy());
    expect(s.score).toBe(0.5);
    expect(s.reasons[0]).toMatch(/Add your job preferences/);
  });
  test('averages only stated preferences; salary compared for monthly pay only', () => {
    const r = resident({ preferredCategoryIds: [5], preferredEmploymentTypes: ['part_time'], expectedSalaryMin: 15000 });
    const s = e.scorePreference(r, vacancy({ salaryMax: 12000 }));
    // category 1, type 0, salary 12000/15000 = 0.8 → mean 0.6
    expect(s.score).toBeCloseTo(0.6, 6);
    expect(e.scorePreference(r, vacancy({ salaryMax: 500, salaryPeriod: 'daily' })).checks.map((c) => c.key)).toEqual(['category', 'employment_type']);
  });
});

describe('matchOne', () => {
  test('combines components with the weights, rounded to 4 decimals, and explains itself', () => {
    const v = vacancy({
      skills: [{ skillId: 10, name: 'Baking', isMandatory: true, minProficiency: 2 }],
      minEducationRank: 3, minEducationName: 'SHS', barangayId: 2,
    });
    const m = e.matchOne(resident(), v, W, TODAY);
    // skills 1, education 1, experience 1 (none required), location 0.8, preference 0.5
    expect(m.components).toEqual({ skills: 1, education: 1, experience: 1, location: 0.8, preference: 0.5 });
    expect(m.score).toBe(0.92); // 0.40 + 0.20 + 0.15 + 0.15·0.8 + 0.10·0.5
    expect(m.meetsMandatory).toBe(true);
    expect(Object.keys(m.explanation.reasons)).toEqual(e.COMPONENTS);
  });
  test('changing weights changes the score (configurable)', () => {
    const v = vacancy({ skills: [{ skillId: 99, name: 'Welding', isMandatory: false, minProficiency: 1 }] });
    const a = e.matchOne(resident(), v, W, TODAY).score;
    const b = e.matchOne(resident(), v, { skills: 0.8, education: 0.05, experience: 0.05, location: 0.05, preference: 0.05 }, TODAY).score;
    expect(b).toBeLessThan(a);
  });
  test('ranking puts candidates who meet mandatory requirements first', () => {
    const list = [{ score: 0.9, meetsMandatory: false }, { score: 0.5, meetsMandatory: true }, { score: 0.7, meetsMandatory: true }];
    expect(list.sort(e.compareMatches).map((x) => x.score)).toEqual([0.7, 0.5, 0.9]);
  });
});
