// lib/src/linear_models.dart
//
// Dependency-free linear-model core for the group-statistics engine:
//   * OLS with Type II (marginal) sums-of-squares F-tests - valid for
//     unbalanced designs and with continuous covariates;
//   * random-intercept linear mixed model (one random intercept per subject)
//     fitted by REML, with Type II Wald F-tests using between-within
//     denominator degrees of freedom.
//
// Numerics use the sweep operator on the (weighted) cross-product matrix, which
// handles rank-deficient designs by skipping aliased columns. The functions
// are validated against statsmodels (OLS anova_lm typ=2, MixedLM REML) in
// validation/ (see the accompanying preprint).

import 'dart:math' as math;

typedef PValueFn = double Function(double f, double df1, double df2);

/// A model term: a set of variable names (a main effect has one name, an
/// interaction two or more). Variables are either factors or covariates.
class LmTerm {
  const LmTerm(this.vars);
  final List<String> vars;
  String get name => vars.join(' × ');
  bool containedIn(LmTerm other) =>
      other.vars.length > vars.length && vars.every(other.vars.contains);
  bool get isInteraction => vars.length > 1;
}

class LmEffect {
  LmEffect({
    required this.term,
    required this.f,
    required this.p,
    required this.dfNum,
    required this.dfDenom,
    required this.partialEtaSq,
    required this.ss,
  });
  final String term;
  final double f;
  final double p;
  final double dfNum;
  final double dfDenom;
  final double partialEtaSq;
  final double ss;
}

class LmFit {
  LmFit({
    required this.effects,
    required this.coefNames,
    required this.coef,
    required this.se,
    required this.sigma2,
    required this.sigma2Subject,
    required this.n,
    required this.nSubjects,
    required this.reml,
  });
  final List<LmEffect> effects;
  final List<String> coefNames;
  final List<double> coef;
  final List<double> se;
  final double sigma2; // residual variance
  final double sigma2Subject; // random-intercept variance (0 for OLS)
  final int n;
  final int nSubjects;
  final bool reml;
}

class _Design {
  _Design(this.cols, this.names, this.termOfCol);
  final List<List<double>> cols; // column-major
  final List<String> names;
  final List<int> termOfCol; // index into terms (-1 = intercept)
}

class _Sweep {
  _Sweep(this.beta, this.rss, this.rank, this.inv, this.logDet, this.aliased);
  final List<double> beta;
  final double rss;
  final int rank;
  final List<List<double>> inv; // (X'WX)^-1 on non-aliased columns (0 elsewhere)
  final double logDet;
  final List<bool> aliased;
}

class LinearModels {
  static const double _tol = 1e-9;

  // ── design construction ────────────────────────────────────────────────
  static _Design _buildDesign(
    List<LmTerm> terms,
    Map<String, List<String>> factors,
    Map<String, List<double>> covs,
    int n,
  ) {
    final cols = <List<double>>[List<double>.filled(n, 1.0)];
    final names = <String>['Intercept'];
    final termOfCol = <int>[-1];
    // per-variable column sets (treatment coding for factors; centred covariate)
    final varCols = <String, List<List<double>>>{};
    final varNames = <String, List<String>>{};
    final levelsOf = <String, List<String>>{};
    for (final e in factors.entries) {
      final lv = e.value.toSet().toList()..sort();
      levelsOf[e.key] = lv;
      final cs = <List<double>>[];
      final nm = <String>[];
      for (var l = 1; l < lv.length; l++) {
        cs.add([for (var i = 0; i < n; i++) e.value[i] == lv[l] ? 1.0 : 0.0]);
        nm.add('${e.key}[${lv[l]}]');
      }
      varCols[e.key] = cs;
      varNames[e.key] = nm;
    }
    for (final e in covs.entries) {
      final m = e.value.reduce((a, b) => a + b) / n;
      varCols[e.key] = [
        [for (final v in e.value) v - m]
      ];
      varNames[e.key] = [e.key];
    }
    for (var t = 0; t < terms.length; t++) {
      var curCols = <List<double>>[List<double>.filled(n, 1.0)];
      var curNames = <String>[''];
      for (final v in terms[t].vars) {
        final vc = varCols[v]!;
        final vn = varNames[v]!;
        final nc = <List<double>>[];
        final nn = <String>[];
        for (var a = 0; a < curCols.length; a++) {
          for (var b = 0; b < vc.length; b++) {
            nc.add([for (var i = 0; i < n; i++) curCols[a][i] * vc[b][i]]);
            nn.add(curNames[a].isEmpty ? vn[b] : '${curNames[a]}:${vn[b]}');
          }
        }
        curCols = nc;
        curNames = nn;
      }
      for (var c = 0; c < curCols.length; c++) {
        cols.add(curCols[c]);
        names.add(curNames[c]);
        termOfCol.add(t);
      }
    }
    return _Design(cols, names, termOfCol);
  }

  // ── sweep solver on weighted cross-products ────────────────────────────
  /// [subj]: per-observation subject index (or null for OLS); [lambda]: ratio
  /// sigma_u^2 / sigma_e^2 for the random-intercept weights W = I - sum c_s 11'.
  static _Sweep _solve(
    List<List<double>> x,
    List<double> y,
    List<int>? subj,
    int nSubj,
    double lambda,
    List<int> use,
  ) {
    final p = use.length;
    final n = y.length;
    final a = List.generate(p + 1, (_) => List<double>.filled(p + 1, 0.0));
    for (var i = 0; i < p; i++) {
      final xi = x[use[i]];
      for (var j = i; j < p; j++) {
        final xj = x[use[j]];
        var s = 0.0;
        for (var r = 0; r < n; r++) {
          s += xi[r] * xj[r];
        }
        a[i][j] = s;
        a[j][i] = s;
      }
      var s = 0.0;
      for (var r = 0; r < n; r++) {
        s += xi[r] * y[r];
      }
      a[i][p] = s;
      a[p][i] = s;
    }
    var yy = 0.0;
    for (var r = 0; r < n; r++) {
      yy += y[r] * y[r];
    }
    a[p][p] = yy;

    if (subj != null && lambda > 0) {
      final cnt = List<int>.filled(nSubj, 0);
      final sums = List.generate(nSubj, (_) => List<double>.filled(p + 1, 0.0));
      for (var r = 0; r < n; r++) {
        final s = subj[r];
        cnt[s]++;
        for (var i = 0; i < p; i++) {
          sums[s][i] += x[use[i]][r];
        }
        sums[s][p] += y[r];
      }
      for (var s = 0; s < nSubj; s++) {
        if (cnt[s] == 0) continue;
        final c = lambda / (1.0 + cnt[s] * lambda);
        for (var i = 0; i <= p; i++) {
          for (var j = 0; j <= p; j++) {
            a[i][j] -= c * sums[s][i] * sums[s][j];
          }
        }
      }
    }

    // scale for tolerance
    final diag0 = [for (var i = 0; i < p; i++) a[i][i]];
    var logDet = 0.0;
    var rank = 0;
    final aliased = List<bool>.filled(p, false);
    for (var k = 0; k < p; k++) {
      final d = a[k][k];
      if (d <= _tol * math.max(1.0, diag0[k])) {
        aliased[k] = true;
        for (var j = 0; j <= p; j++) {
          a[k][j] = 0.0;
          a[j][k] = 0.0;
        }
        continue;
      }
      logDet += math.log(d);
      rank++;
      for (var j = 0; j <= p; j++) {
        a[k][j] /= d;
      }
      for (var i = 0; i <= p; i++) {
        if (i == k) continue;
        final b = a[i][k];
        if (b == 0.0) continue;
        for (var j = 0; j <= p; j++) {
          a[i][j] -= b * a[k][j];
        }
        a[i][k] = -b / d;
      }
      a[k][k] = 1.0 / d;
    }
    final beta = [for (var i = 0; i < p; i++) aliased[i] ? 0.0 : a[i][p]];
    final inv = [
      for (var i = 0; i < p; i++) [for (var j = 0; j < p; j++) a[i][j]]
    ];
    return _Sweep(beta, math.max(0.0, a[p][p]), rank, inv, logDet, aliased);
  }

  static List<int> _colsFor(_Design d, Iterable<int> termIdx) {
    final set = termIdx.toSet();
    return [
      for (var c = 0; c < d.cols.length; c++)
        if (d.termOfCol[c] == -1 || set.contains(d.termOfCol[c])) c
    ];
  }

  // ── REML profile over lambda ───────────────────────────────────────────
  static double _remlCrit(
    double lambda,
    List<List<double>> x,
    List<double> y,
    List<int> subj,
    int nSubj,
    List<int> cnt,
    List<int> use,
  ) {
    final s = _solve(x, y, subj, nSubj, lambda, use);
    final n = y.length;
    final df = n - s.rank;
    if (df <= 0 || s.rss <= 0) return double.negativeInfinity;
    var logV = 0.0;
    for (var g = 0; g < nSubj; g++) {
      logV += math.log(1.0 + cnt[g] * lambda);
    }
    return -0.5 * (df * math.log(s.rss / df) + logV + s.logDet);
  }

  static double _optimiseLambda(
    List<List<double>> x,
    List<double> y,
    List<int> subj,
    int nSubj,
    List<int> cnt,
    List<int> use,
  ) {
    double f(double l) => _remlCrit(l, x, y, subj, nSubj, cnt, use);
    var bestL = 0.0;
    var bestV = f(0.0);
    final grid = <double>[
      for (var i = 0; i <= 60; i++) math.pow(10.0, -4.0 + i * (8.0 / 60.0)).toDouble()
    ];
    var bi = -1;
    for (var i = 0; i < grid.length; i++) {
      final v = f(grid[i]);
      if (v > bestV) {
        bestV = v;
        bestL = grid[i];
        bi = i;
      }
    }
    if (bi < 0) return 0.0; // boundary: no between-subject variance
    // golden-section refinement on log10 scale between neighbouring grid points
    var lo = math.log(grid[math.max(0, bi - 1)]) / math.ln10;
    var hi = math.log(grid[math.min(grid.length - 1, bi + 1)]) / math.ln10;
    const gr = 0.6180339887498949;
    var c = hi - gr * (hi - lo);
    var d = lo + gr * (hi - lo);
    var fc = f(math.pow(10.0, c).toDouble());
    var fd = f(math.pow(10.0, d).toDouble());
    for (var it = 0; it < 80 && (hi - lo) > 1e-9; it++) {
      if (fc > fd) {
        hi = d;
        d = c;
        fd = fc;
        c = hi - gr * (hi - lo);
        fc = f(math.pow(10.0, c).toDouble());
      } else {
        lo = c;
        c = d;
        fc = fd;
        d = lo + gr * (hi - lo);
        fd = f(math.pow(10.0, d).toDouble());
      }
    }
    final l = math.pow(10.0, 0.5 * (lo + hi)).toDouble();
    final v = f(l);
    return v >= bestV ? l : bestL;
  }

  // ── public API ─────────────────────────────────────────────────────────
  /// Fits the model and returns Type II effects.
  ///
  /// [subjects] non-null and [mixed] true -> random-intercept LMM (REML);
  /// otherwise OLS. [pValue] computes the upper-tail F probability.
  static LmFit fit({
    required List<double> y,
    required Map<String, List<String>> factors,
    required Map<String, List<double>> covariates,
    required List<LmTerm> terms,
    required PValueFn pValue,
    List<String>? subjects,
    bool mixed = false,
  }) {
    final n = y.length;
    final ym = y.reduce((a, b) => a + b) / n;
    final yc = [for (final v in y) v - ym];
    final design = _buildDesign(terms, factors, covariates, n);

    List<int>? subj;
    var nSubj = 0;
    var cnt = <int>[];
    if (subjects != null) {
      final map = <String, int>{};
      subj = [for (final s in subjects) map.putIfAbsent(s, () => map.length)];
      nSubj = map.length;
      cnt = List<int>.filled(nSubj, 0);
      for (final s in subj) {
        cnt[s]++;
      }
    }
    final useMixed = mixed && subj != null && nSubj > 1 && nSubj < n;

    // Subject-level rank (columns constant within subject) for BW df.
    bool constantWithinSubject(List<double> col) {
      if (subj == null) return false;
      final first = List<double?>.filled(nSubj, null);
      for (var r = 0; r < n; r++) {
        final s = subj[r];
        if (first[s] == null) {
          first[s] = col[r];
        } else if ((first[s]! - col[r]).abs() > 1e-12) {
          return false;
        }
      }
      return true;
    }

    // Fit helper returning sweep and (sigma2, lambda)
    ({_Sweep s, double lambda, double sigma2}) fitCols(List<int> use) {
      if (!useMixed) {
        final s = _solve(design.cols, yc, null, 0, 0.0, use);
        final df = n - s.rank;
        return (s: s, lambda: 0.0, sigma2: df > 0 ? s.rss / df : double.nan);
      }
      final lam = _optimiseLambda(design.cols, yc, subj!, nSubj, cnt, use);
      final s = _solve(design.cols, yc, subj, nSubj, lam, use);
      final df = n - s.rank; // REML: sigma2 = RSS_W / (N - r)
      return (s: s, lambda: lam, sigma2: df > 0 ? s.rss / df : double.nan);
    }

    final allTerms = List<int>.generate(terms.length, (i) => i);
    final fullUse = _colsFor(design, allTerms);
    final full = fitCols(fullUse);

    final effects = <LmEffect>[];
    for (var t = 0; t < terms.length; t++) {
      final base = [
        for (var u = 0; u < terms.length; u++)
          if (u != t && !terms[t].containedIn(terms[u])) u
      ];
      final tCols = [
        for (var c = 0; c < design.cols.length; c++)
          if (design.termOfCol[c] == t) c
      ];
      if (!useMixed) {
        final withT = fitCols(_colsFor(design, [...base, t]));
        final without = fitCols(_colsFor(design, base));
        final dfT = (withT.s.rank - without.s.rank).toDouble();
        if (dfT <= 0) continue;
        final ssT = math.max(0.0, without.s.rss - withT.s.rss);
        final dfErr = (n - full.s.rank).toDouble();
        final mse = full.s.rss / dfErr;
        final fv = mse > 0 ? (ssT / dfT) / mse : 0.0;
        effects.add(LmEffect(
          term: terms[t].name,
          f: fv,
          p: pValue(fv, dfT, dfErr),
          dfNum: dfT,
          dfDenom: dfErr,
          partialEtaSq: (ssT + full.s.rss) > 0 ? ssT / (ssT + full.s.rss) : 0.0,
          ss: ssT,
        ));
      } else {
        final use = _colsFor(design, [...base, t]);
        final m = fitCols(use);
        // locate T's columns inside `use`
        final idx = [for (var i = 0; i < use.length; i++) if (tCols.contains(use[i]) && !m.s.aliased[i]) i];
        final q = idx.length;
        if (q == 0) continue;
        // Wald chi2 = b' (sigma2 * inv_TT)^-1 b via sweep on the q x q block
        final sub = [
          for (final i in idx) [for (final j in idx) m.sigma2 * m.s.inv[i][j]]
        ];
        final b = [for (final i in idx) m.s.beta[i]];
        final chi2 = _quadFormInverse(sub, b);
        final fv = chi2 / q;
        // between-within denominator df
        final tConst = tCols.every((c) => constantWithinSubject(design.cols[c]));
        final subjLevelCols = [
          for (final c in use)
            if (constantWithinSubject(design.cols[c])) c
        ];
        final rB = subjLevelCols.isEmpty
            ? 0
            : _solve(design.cols, yc, null, 0, 0.0, subjLevelCols).rank;
        final dfBetween = (nSubj - rB).toDouble();
        final dfWithin = (n - nSubj - (m.s.rank - rB)).toDouble();
        final dfDen = tConst ? dfBetween : dfWithin;
        if (dfDen <= 0) continue;
        final p = pValue(fv, q.toDouble(), dfDen);
        // F-based partial eta^2 (Lakens): F*df1/(F*df1+df2)
        final eta = (fv * q) / (fv * q + dfDen);
        effects.add(LmEffect(
          term: terms[t].name,
          f: fv,
          p: p,
          dfNum: q.toDouble(),
          dfDenom: dfDen,
          partialEtaSq: eta,
          ss: chi2 * m.sigma2,
        ));
      }
    }

    final se = <double>[];
    for (var i = 0; i < fullUse.length; i++) {
      final v = full.sigma2 * full.s.inv[i][i];
      se.add(full.s.aliased[i] || v < 0 ? double.nan : math.sqrt(v));
    }
    final coef = List<double>.from(full.s.beta);
    // intercept is on the centred-y scale
    if (coef.isNotEmpty) coef[0] += ym;
    return LmFit(
      effects: effects,
      coefNames: [for (final c in fullUse) design.names[c]],
      coef: coef,
      se: se,
      sigma2: full.sigma2,
      sigma2Subject: full.lambda * full.sigma2,
      n: n,
      nSubjects: nSubj,
      reml: useMixed,
    );
  }

  /// b' S^-1 b for a small symmetric positive-definite S (Gauss-Jordan).
  static double _quadFormInverse(List<List<double>> s, List<double> b) {
    final q = b.length;
    final a = [
      for (var i = 0; i < q; i++) [...s[i], b[i]]
    ];
    for (var k = 0; k < q; k++) {
      var piv = k;
      for (var i = k + 1; i < q; i++) {
        if (a[i][k].abs() > a[piv][k].abs()) piv = i;
      }
      final tmp = a[k];
      a[k] = a[piv];
      a[piv] = tmp;
      final d = a[k][k];
      if (d.abs() < 1e-300) return 0.0;
      for (var j = k; j <= q; j++) {
        a[k][j] /= d;
      }
      for (var i = 0; i < q; i++) {
        if (i == k) continue;
        final f = a[i][k];
        if (f == 0) continue;
        for (var j = k; j <= q; j++) {
          a[i][j] -= f * a[k][j];
        }
      }
    }
    var r = 0.0;
    for (var i = 0; i < q; i++) {
      r += b[i] * a[i][q];
    }
    return r;
  }
}
