import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:ccs_sleep_studio/src/group_statistics_engine.dart';
import 'package:ccs_sleep_studio/src/linear_models.dart';

// Reference values were produced with statsmodels 0.15 (OLS anova_lm typ=2 and
// MixedLM REML with per-term Type II Wald F = chi2 / q) on this exact dataset.
const _csv = '''Subject,Group,Status,Age,Y
s00,B,X,42.4,5.909
s00,B,Y,42.4,6.239
s01,A,X,32.1,4.544
s01,A,Y,32.1,6.012
s02,A,X,35.0,4.852
s02,A,Y,35.0,5.472
s03,B,X,32.6,5.866
s03,B,X,32.6,6.301
s03,B,Y,32.6,5.777
s03,B,Y,32.6,6.309
s04,A,X,29.7,1.885
s04,A,Y,29.7,3.549
s05,A,X,42.2,4.093
s05,A,Y,42.2,4.586
s06,B,X,35.7,3.325
s06,B,Y,35.7,4.122
s07,A,X,36.2,2.969
s07,A,X,36.2,3.071
s07,A,Y,36.2,4.892
s07,A,Y,36.2,3.771
s08,A,X,47.1,5.03
s08,A,Y,47.1,6.013
s09,B,X,40.5,5.39
s09,B,Y,40.5,6.871
s10,A,X,27.6,6.702
s10,A,Y,27.6,6.958
s11,A,X,56.0,5.496
s11,A,X,56.0,4.319
s11,A,Y,56.0,5.783
s11,A,Y,56.0,6.085
s12,B,X,45.5,5.936
s12,B,Y,45.5,7.077
s13,A,X,34.6,6.598
s13,A,Y,34.6,6.899
s14,A,X,30.5,4.695
s14,A,Y,30.5,5.625
s15,B,X,49.2,6.381
s15,B,X,49.2,6.698
s15,B,Y,49.2,8.263
s15,B,Y,49.2,6.679
''';

void main() {
  late List<double> y;
  late Map<String, List<String>> factors;
  late Map<String, List<double>> cov;
  late List<String> subj;

  setUpAll(() {
    final lines = _csv.trim().split('\n');
    final h = lines.first.split(',');
    final rows = lines.skip(1).map((l) => l.split(',')).toList();
    int ix(String n) => h.indexOf(n);
    y = [for (final r in rows) double.parse(r[ix('Y')])];
    factors = {
      'Group': [for (final r in rows) r[ix('Group')]],
      'Status': [for (final r in rows) r[ix('Status')]],
    };
    cov = {
      'Age': [for (final r in rows) double.parse(r[ix('Age')])]
    };
    subj = [for (final r in rows) r[ix('Subject')]];
  });

  const terms = [
    LmTerm(['Group']),
    LmTerm(['Status']),
    LmTerm(['Age']),
    LmTerm(['Group', 'Status']),
  ];

  double fOf(LmFit f, String t) => f.effects.firstWhere((e) => e.term == t).f;

  test('OLS Type II F-tests match statsmodels (unbalanced, with covariate)', () {
    final f = LinearModels.fit(
      y: y, factors: factors, covariates: cov, terms: terms,
      pValue: StatMath.fDistributionPValue,
    );
    expect(fOf(f, 'Group'), closeTo(6.617452492859341, 1e-4));
    expect(fOf(f, 'Status'), closeTo(5.008472191746571, 1e-4));
    expect(fOf(f, 'Age'), closeTo(1.8414139736036907, 1e-4));
    expect(fOf(f, 'Group × Status'), closeTo(0.11165845142321236, 1e-4));
  });

  test('random-intercept REML LMM matches statsmodels MixedLM', () {
    final f = LinearModels.fit(
      y: y, factors: factors, covariates: cov, terms: terms,
      pValue: StatMath.fDistributionPValue, subjects: subj, mixed: true,
    );
    // relative tolerance 1 % (optimizer tolerance differs between libraries)
    void near(double got, double want) =>
        expect((got - want).abs() / want.abs() < 0.01, isTrue, reason: '$got vs $want');
    near(fOf(f, 'Group'), 1.2524706229387395);
    near(fOf(f, 'Status'), 31.09606176041629);
    near(fOf(f, 'Age'), 0.4790963085106354);
    near(fOf(f, 'Group × Status'), 0.6836865052887374);
    near(f.sigma2, 0.23343862466993984);
    near(f.sigma2Subject, 1.4275901666096311);
    // between-subject factor gets between-subject df
    final g = f.effects.firstWhere((e) => e.term == 'Group');
    expect(g.dfDenom < y.length - 16, isTrue);
  });

  test('rank-deficient (aliased) columns are tolerated', () {
    final f = LinearModels.fit(
      y: y,
      factors: {...factors, 'Dup': List<String>.from(factors['Group']!)},
      covariates: cov,
      terms: const [LmTerm(['Group']), LmTerm(['Dup']), LmTerm(['Age'])],
      pValue: StatMath.fDistributionPValue,
    );
    expect(f.effects.every((e) => e.f.isFinite), isTrue);
    expect(math.sqrt(f.sigma2).isFinite, isTrue);
  });
}
