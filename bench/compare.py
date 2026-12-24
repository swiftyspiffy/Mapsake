#!/usr/bin/env python3
"""Benchmark results tooling for the Mapsake performance suite.

Stdlib only (runs on the Linux box and the Mac mini).

Commands:
  stamp <run.json> [--sha SHA] [--branch B] [--dirty] [--host H] [--xcode V]
      Inject git/host/xcode fields the test process cannot know. Rewrites the file in place.

  compare <run.json> [--baseline FILE] [--strict]
      Diff a run against a reference (bench/baselines/<envKey>.json by default), enforce absolute
      budgets, and print a markdown table. Median and p95 verdicts use thresholds per unit
      (ms: 10% AND 2ms; hitch counts: 25% AND 2; memory: 10% AND 25MB):
        REGRESSION           both thresholds exceeded (zero baselines gate on the absolute floor)
        improvement          symmetric to regression
        REGRESSION (noisy)   relative spread > 25%, but the change exceeds DOUBLE thresholds
        unstable             relative spread > 25% and the change is within double thresholds
        ~                    within noise
      Exits 1 on regressions, budget failures, or coverage loss only with --strict; otherwise
      report-only. Environment drift exits 2 in strict mode.

  promote <run.json> [--reason TEXT]
      Bless the run as the new baseline for its envKey. Only do this with the user's say-so,
      or when an Xcode/runtime/hardware change makes history incomparable (record why in the
      commit message).

  merge <out.json> <in1.json> [in2.json ...]
      Fold several partial result files (e.g. per-scenario UI snapshots) into one run file.
      Later files win on scenario-id collisions.

  latest-reference <run.json> [--results-dir DIR]
      Print the newest comparable committed/result run for active change detection. Environment,
      suite, runtime, Xcode, and requested tiers must match. The run itself is excluded.

  ui-fold <out.json> <raw_dir> --sim-name NAME [--kind sim|device]
      Fold the raw PerfStore snapshots the app dumped during the UI lane
      (Documents/bench/ui/<scenario>-<seq>.json) into one 'ui' suite run file:
      launch.* scenarios become first-touch and five-run cold-launch milestone/phase/hitch/memory
      metrics; interactions use exact pre/post windows for hitches, ops, and memory. The complete
      UI scenario/snapshot contract is mandatory unless --allow-partial is explicitly supplied.
"""

import argparse
from datetime import datetime, timezone
import fnmatch
import json
import math
import os
import re
import shutil
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASELINES_DIR = os.path.join(REPO_ROOT, "bench", "baselines")

# Regression thresholds per unit: BOTH relative and absolute must be exceeded to flag
# (guards against micro-op noise). Hitch counts and memory get their own bands.
THRESHOLDS = {
    "ms": (0.10, 2.0),      # 10% AND 2ms
    "count": (0.25, 2.0),   # 25% AND 2 hitches
    "MB": (0.10, 25.0),     # 10% AND 25MB
    "s": (0.10, 1.0),       # 10% AND 1 second
    "%": (0.10, 2.0),       # 10% AND 2 percentage points of process CPU
    "core-s": (0.10, 0.5),  # 10% AND 0.5 CPU core-seconds
    "pp": (0.10, 0.5),      # 10% AND 0.5 battery percentage points
    "rank": (0.25, 1.0),    # thermal-state ordinal change
}
UNSTABLE_RATIO = 0.25  # stddev/median above this = noisy; gated only at double thresholds


def load(path):
    with open(path) as f:
        return json.load(f)


def save(path, data):
    with open(path, "w") as f:
        json.dump(data, f, indent=2, sort_keys=True)
        f.write("\n")


def cmd_stamp(args):
    run = load(args.run)
    git = run.get("git", {})
    if args.sha:
        git["sha"] = args.sha
    if args.branch:
        git["branch"] = args.branch
    git["dirty"] = bool(args.dirty)
    run["git"] = git
    env = run.get("env", {})
    if args.host:
        env["host"] = args.host
    if args.xcode:
        env["xcode"] = args.xcode
    run["env"] = env
    if args.source_digest:
        run["sourceDigest"] = args.source_digest
    save(args.run, run)
    print(f"stamped {args.run} (sha={git.get('sha', '?')}, envKey={env.get('envKey', '?')})")


def cmd_attest(args):
    import importlib.util
    from pathlib import Path

    spec = importlib.util.spec_from_file_location(
        "release_source_digest", Path(REPO_ROOT) / "ci/source-tree-digest.py")
    digest_module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(digest_module)
    state = digest_module.source_state(Path(REPO_ROOT))
    if state["sourceDigest"] != args.source_digest:
        raise ValueError("source changed after testing; refusing a release attestation")
    run = load(args.run)
    run["sourceDigest"] = args.source_digest
    run["releaseGatePassed"] = True
    save(args.run, run)
    attestation = {
        "schema": 1,
        "generatedAt": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        "sourceDigest": args.source_digest,
        "marketingVersion": args.marketing_version,
        "build": args.build,
        "result": os.path.basename(args.run),
        "suiteVersion": run.get("suiteVersion"),
        "tiers": run.get("tiers"),
        "sourceManifest": state["sourceManifest"],
        "projectContentHash": state["projectContentHash"],
    }
    save(args.out, attestation)
    print(f"attested release gate -> {args.out}")


def scenario_map(run):
    return {s["id"]: s for s in run.get("scenarios", [])}


def is_unstable(s):
    median = abs(float(s.get("median", 0)))
    # Sparse hitch samples commonly have a zero median and one or two non-zero tail values. A zero
    # denominator previously classified those distributions as perfectly stable, making a 4ms p95
    # shift look like a release regression. Use the mean as the representative center in that case;
    # absolute budgets remain the hard gate for the tail itself.
    center = median if median > 0 else abs(float(s.get("mean", 0)))
    if center == 0:
        center = max(abs(float(s.get(key, 0))) for key in ("p95", "min", "max"))
    return center > 0 and float(s.get("stddev", 0)) / center > UNSTABLE_RATIO


def verdict(base, cur, stat="median"):
    """Return (label, delta_pct, delta)."""
    b, c = base.get(stat, base.get("median", 0)), cur.get(stat, cur.get("median", 0))
    unit = cur.get("unit") or base.get("unit") or "ms"
    rel_t, abs_t = THRESHOLDS.get(unit, THRESHOLDS["ms"])
    delta = c - b
    delta_pct = (delta / b * 100) if b > 0 else (100.0 if delta > 0 else 0.0)

    def exceeds(d, rel, abso):
        # A zero baseline can't be divided; any change past the absolute floor counts.
        return d > abso and (b <= 0 or d / b > rel)

    undersampled = min(int(base.get("iterations", 0)), int(cur.get("iterations", 0))) < 3
    if undersampled:
        # There is no distribution to compare. Keep one-shot values visible as diagnostics and use
        # absolute budgets for critical one-shot paths; pretending one observation is stable creates
        # flaky gates that train developers to ignore the suite.
        return "unstable", delta_pct, delta
    noisy = is_unstable(base) or is_unstable(cur)
    if noisy:
        # Noisy scenarios still gate, but only on a change too big to be their own noise.
        if exceeds(delta, rel_t * 2, abs_t * 2):
            return "REGRESSION (noisy)", delta_pct, delta
        if exceeds(-delta, rel_t * 2, abs_t * 2):
            return "improvement (noisy)", delta_pct, delta
        return "unstable", delta_pct, delta
    if exceeds(delta, rel_t, abs_t):
        return "REGRESSION", delta_pct, delta
    if exceeds(-delta, rel_t, abs_t):
        return "improvement", delta_pct, delta
    return "~", delta_pct, delta


def should_compare_relative_p95(iterations, tail_only=False):
    """Require a real tail sample before a relative p95 can fail a run.

    Five observations are enough for dedicated hitch-tail scenarios because their entire purpose is
    to retain the worst interaction windows. General logic scenarios need at least 15 observations;
    with five, the interpolated p95 is effectively one sample and repeatedly moves by more than the
    relative threshold while the median is stable. Absolute p95 budgets still gate every run.
    """
    return iterations >= (5 if tail_only else 15)


def budget_violations(run, path):
    if not path or not os.path.exists(path):
        return [], []
    policy = load(path)
    env_key = run.get("env", {}).get("envKey", "unknown")
    suite = run.get("suite", "logic")
    rows, violations = [], []
    for scenario in run.get("scenarios", []):
        sid = scenario.get("id", "")
        for rule in policy.get("rules", []):
            if not fnmatch.fnmatch(sid, rule.get("pattern", "*")):
                continue
            if not fnmatch.fnmatch(env_key, rule.get("environment", "*")):
                continue
            if not fnmatch.fnmatch(suite, rule.get("suite", "*")):
                continue
            if rule.get("unit") and scenario.get("unit") != rule["unit"]:
                continue
            stat = rule.get("stat", "median")
            value = float(scenario.get(stat, scenario.get("median", 0)))
            limit = float(rule["max"])
            label = rule.get("label", rule.get("pattern", "budget"))
            passed = value <= limit
            rows.append((sid, stat, value, limit, label, passed))
            if not passed:
                violations.append(f"{sid} {stat} {value:g}{scenario.get('unit', '')} > {limit:g}")
    return rows, violations


def print_budgets(rows, violations, thermal=False):
    if not rows:
        return
    print("\n## Performance budgets\n")
    print("| scenario | statistic | measured | budget | verdict |")
    print("|---|---:|---:|---:|---|")
    for sid, stat, value, limit, label, passed in rows:
        verdict_label = "pass" if passed else ("FAIL (environment, not gated)" if thermal else "FAIL")
        print(f"| {sid} | {stat} | {value:g} | {limit:g} | {verdict_label}: {label} |")
    print(f"\n{len(violations)} budget violation(s).")


def contract_violations(run, path):
    """Validate result integrity and minimum deterministic lane/tier cardinality."""
    failures = []
    scenarios = run.get("scenarios", [])
    seen = set()
    for index, scenario in enumerate(scenarios):
        sid = scenario.get("id")
        if not sid:
            failures.append(f"scenario {index} has no id")
            continue
        if sid in seen:
            failures.append(f"duplicate scenario id: {sid}")
        seen.add(sid)
        if int(scenario.get("iterations", 0)) < 1:
            failures.append(f"{sid} has no measured iterations")
        if scenario.get("unit") not in THRESHOLDS:
            failures.append(f"{sid} has unsupported unit {scenario.get('unit')!r}")
        values = {}
        for statistic in ("min", "median", "p95", "max", "mean", "stddev"):
            try:
                value = float(scenario[statistic])
            except (KeyError, TypeError, ValueError):
                failures.append(f"{sid} has invalid {statistic}")
                continue
            if not math.isfinite(value):
                failures.append(f"{sid} has non-finite {statistic}")
            values[statistic] = value
        if all(key in values for key in ("min", "median", "p95", "max")):
            if not values["min"] <= values["median"] <= values["max"]:
                failures.append(f"{sid} median falls outside min/max")
            if not values["min"] <= values["p95"] <= values["max"]:
                failures.append(f"{sid} p95 falls outside min/max")

    if not path or not os.path.exists(path):
        return failures
    policy = load(path)
    tiers = sorted(run.get("tiers") or [])
    for rule in policy.get("rules", []):
        if rule.get("suite") != run.get("suite"):
            continue
        if rule.get("kind", "*") not in ("*", run.get("env", {}).get("kind")):
            continue
        if sorted(rule.get("tiers") or []) != tiers:
            continue
        minimum = int(rule["minimumScenarios"])
        actual = len(scenarios)
        if actual < minimum:
            failures.append(
                f"{run.get('suite')} {','.join(tiers)} produced {actual} scenarios; "
                f"contract requires at least {minimum}"
            )
    # Cardinality catches broad accidental skips; named release gates ensure the data-safety lane
    # itself cannot disappear while unrelated scenarios keep the total above the minimum.
    for requirement in policy.get("requiredPatterns", []):
        if requirement.get("suite") != run.get("suite"):
            continue
        if requirement.get("kind", "*") not in ("*", run.get("env", {}).get("kind")):
            continue
        when_tier = requirement.get("whenTier")
        if when_tier and when_tier not in tiers:
            continue
        pattern = requirement["pattern"]
        minimum = int(requirement.get("minimumMatches", 1))
        actual = sum(1 for scenario in scenarios if fnmatch.fnmatch(scenario.get("id", ""), pattern))
        if actual < minimum:
            failures.append(
                f"required pattern {pattern!r} produced {actual} scenarios; "
                f"contract requires at least {minimum}"
            )
    return failures


def print_contracts(violations):
    if not violations:
        return
    print("\n## Coverage contract failures\n")
    for violation in violations:
        print(f"- {violation}")


def cmd_compare(args):
    run = load(args.run)
    env_key = run.get("env", {}).get("envKey", "unknown")
    suite = run.get("suite", "logic")
    baseline_path = args.baseline or os.path.join(BASELINES_DIR, f"{env_key}-{suite}.json")
    hot_run = ((run.get("env", {}).get("thermal") or "nominal") != "nominal"
               or bool(run.get("env", {}).get("lowPowerMode", False)))
    budget_path = None if args.no_budgets else (args.budgets or os.path.join(REPO_ROOT, "bench", "budgets.json"))
    budget_rows, budget_failures = budget_violations(run, budget_path)
    contract_path = (None if args.no_contracts else
                     (args.contracts or os.path.join(REPO_ROOT, "bench", "contracts.json")))
    contract_failures = contract_violations(run, contract_path)

    if not os.path.exists(baseline_path):
        print(f"No baseline for envKey '{env_key}' suite '{suite}' ({baseline_path}).")
        print("This looks like a first run: review it, then bless it with:")
        print(f"  python3 bench/compare.py promote {args.run}")
        print_budgets(budget_rows, budget_failures, thermal=hot_run)
        print_contracts(contract_failures)
        return 1 if args.strict and (contract_failures or (budget_failures and not hot_run)) else 0

    base = load(baseline_path)
    base_env = base.get("env", {}).get("envKey", "unknown")
    if base_env != env_key:
        print(f"ERROR: baseline envKey '{base_env}' != run envKey '{env_key}'.")
        print("Sim and device results are never compared to each other.")
        return 2
    if base.get("suite", "logic") != suite:
        print(f"ERROR: baseline suite '{base.get('suite')}' != run suite '{suite}'.")
        return 2
    drift = []
    for key in ("deviceModel", "runtime", "xcode"):
        before, after = base.get("env", {}).get(key), run.get("env", {}).get(key)
        if before and after and before != after:
            drift.append(f"{key}: {before!r} -> {after!r}")
    if drift:
        print("WARNING: benchmark environment drift; results are not directly comparable:")
        for item in drift:
            print(f"  - {item}")
        if args.strict and not args.allow_env_drift:
            return 2

    same_suite_version = base.get("suiteVersion") == run.get("suiteVersion")
    if not same_suite_version:
        print(
            "NOTICE: benchmark measurement semantics changed "
            f"({base.get('suiteVersion', '?')} -> {run.get('suiteVersion', '?')}); "
            "common metrics are reference-only for this run."
        )

    # Runs at elevated thermal state produce environmental swings, not code signal:
    # regressions still print, but they are annotated and never gate --strict.
    hot = any((r.get("env", {}).get("thermal") or "nominal") != "nominal"
              or bool(r.get("env", {}).get("lowPowerMode", False)) for r in (run, base))

    base_map, cur_map = scenario_map(base), scenario_map(run)
    requested_tiers = set(run.get("tiers") or [])
    rows, regressions, improvements, thermal_flags, coverage_regressions = [], [], [], [], []
    for sid in sorted(set(base_map) | set(cur_map)):
        b, c = base_map.get(sid), cur_map.get(sid)
        if b and not c:
            scenario_tier = sid.rpartition("@")[2]
            if requested_tiers and scenario_tier in {"small", "medium", "stress"} \
                    and scenario_tier not in requested_tiers:
                continue
            migrated = semantic_namespace_migration(sid, cur_map, same_suite_version)
            if migrated:
                replacement = cur_map[migrated]
                rows.append((sid, f"{b['median']:g}", f"{replacement['median']:g}", "",
                             f"renamed to {migrated}"))
                continue
            replacement = replaced_ui_journey(sid, cur_map, suite)
            if replacement:
                rows.append((sid, f"{b['median']:g}", "-", "",
                             f"retired route; covered by {replacement} (not timing-comparable)"))
                continue
            if optional_ui_diagnostic(sid, suite):
                rows.append((sid, f"{b['median']:g}", "0", "", "diagnostic not observed"))
                continue
            label = "removed"
            coverage_regressions.append(sid)
            rows.append((sid, f"{b['median']:g}", "-", "", label))
            continue
        if c and not b:
            rows.append((sid, "-", f"{c['median']:g}", "", "new"))
            continue
        if not same_suite_version:
            rows.append((sid, f"{b['median']:g}", f"{c['median']:g}", "", "semantics changed"))
            continue
        iterations = min(int(b.get("iterations", 0)), int(c.get("iterations", 0)))
        tail_only = ".worstHitchMS@" in sid or ".op.AtlasMutationToRender@" in sid
        if tail_only and should_compare_relative_p95(iterations, tail_only=True):
            label, pct, delta = verdict(b, c, stat="p95")
            if label.startswith("REGRESSION"):
                label = "REGRESSION (p95 noisy)" if "noisy" in label else "REGRESSION (p95)"
            elif label.startswith("improvement"):
                label = "improvement (p95)"
        else:
            label, pct, delta = verdict(b, c)
            # General relative tail comparisons need 15 observations. Short logic and launch runs
            # remain protected by median comparison plus absolute p95 policy in budgets.json.
            if should_compare_relative_p95(iterations) and not tail_only:
                p95_label, p95_pct, p95_delta = verdict(b, c, stat="p95")
                if not label.startswith("REGRESSION") and p95_label.startswith("REGRESSION"):
                    label = "REGRESSION (p95 noisy)" if "noisy" in p95_label else "REGRESSION (p95)"
                    pct, delta = p95_pct, p95_delta
                elif label == "~" and p95_label.startswith("improvement"):
                    label = "improvement (p95)"
                    pct, delta = p95_pct, p95_delta
        if label.startswith("REGRESSION"):
            if hot:
                label = "REGRESSION (environment, not gated)"
                thermal_flags.append(sid)
            else:
                regressions.append(sid)
        elif label.startswith("improvement"):
            improvements.append(sid)
        unit = c.get("unit") or "ms"
        stat_prefix = "p95 " if "p95" in label else ""
        rows.append((sid, f"{b['median']:g}", f"{c['median']:g}",
                     f"{stat_prefix}{pct:+.1f}% ({delta:+.2f}{unit})", label))

    base_sha = base.get("git", {}).get("sha", "?")
    cur_sha = run.get("git", {}).get("sha", "?")
    print(f"\n## Benchmark compare — {env_key}")
    print(f"baseline {base_sha} ({base.get('date', '?')})  vs  run {cur_sha} ({run.get('date', '?')})\n")
    widths = [max(len(r[i]) for r in rows + [("scenario", "base", "run", "delta", "verdict")])
              for i in range(5)]
    header = ("scenario", "base", "run", "delta", "verdict")
    print("| " + " | ".join(h.ljust(w) for h, w in zip(header, widths)) + " |")
    print("|" + "|".join("-" * (w + 2) for w in widths) + "|")
    for r in rows:
        print("| " + " | ".join(v.ljust(w) for v, w in zip(r, widths)) + " |")

    print(f"\n{len(regressions)} regression(s), {len(improvements)} improvement(s), "
          f"{len(rows)} scenario(s).")
    if thermal_flags:
        print(f"Environment-flagged (not gated, thermal or Low Power): {', '.join(thermal_flags)}")
    if regressions:
        print("Regressions: " + ", ".join(regressions))
    if coverage_regressions:
        print("Coverage regressions: " + ", ".join(coverage_regressions))
    print_budgets(budget_rows, budget_failures, thermal=hot)
    print_contracts(contract_failures)
    if args.strict and (contract_failures or
                        (not hot and (regressions or coverage_regressions or budget_failures))):
        return 1
    return 0


def semantic_namespace_migration(sid, current, same_suite_version):
    """Recognize the versioned move of operation metrics into the `.op.` namespace.

    Coverage remains strict for genuinely missing scenarios. This only accepts a rename when the
    current run contains the same journey, metric, and tier under the explicit operation namespace.
    """
    if same_suite_version:
        return None
    scenario, separator, tier = sid.rpartition("@")
    journey, dot, metric = scenario.rpartition(".")
    if not separator or not dot or not journey or not metric or journey.endswith(".op"):
        return None
    candidate = f"{journey}.op.{metric}@{tier}"
    return candidate if candidate in current else None


def replaced_ui_journey(sid, current, suite):
    """An intentionally removed entry point needs its replacement's actual coverage.

    Do not compare removed Passport shortcuts or Atlas swipe controls with their longer
    Settings/filter-sheet replacements. Each new journey checks the old entry point is absent.
    Missing replacement metrics, tiers, and unrelated journeys remain coverage failures.
    """
    if suite != "ui":
        return None
    journey, separator, tier = sid.rpartition("@")
    if not separator:
        return None
    for old, new in [("passport.pdfShortcut", "passport.pdfSettings"),
                     ("atlas.directionalCues", "atlas.filters")]:
        if journey == old or journey.startswith(old + "."):
            candidate = new + journey[len(old):] + "@" + tier
            return candidate if candidate in current else None
    return None


def optional_ui_diagnostic(sid, suite):
    """Return true for sparse operation timings, whose absence means the operation did not run.

    UI journey and snapshot coverage is enforced independently by UI_SNAPSHOT_CONTRACT. Operation
    timings are conditional diagnostics: an optimization can legitimately remove an overlay rebuild
    from pan/zoom, so treating the missing timing as lost test coverage reverses the desired signal.
    """
    if suite != "ui":
        return False
    scenario = sid.rpartition("@")[0]
    if ".op." in scenario:
        return True
    metric = scenario.rpartition(".")[2]
    return bool(metric and metric[0].isupper())


def cmd_promote(args):
    run = load(args.run)
    env_key = run.get("env", {}).get("envKey")
    if not env_key:
        print("ERROR: run has no env.envKey; run `stamp` first or check the results file.")
        return 2
    os.makedirs(BASELINES_DIR, exist_ok=True)
    dest = os.path.join(BASELINES_DIR, f"{env_key}-{run.get('suite', 'logic')}.json")
    if args.reason:
        run["baselineReason"] = args.reason
        save(args.run, run)
    shutil.copyfile(args.run, dest)
    print(f"promoted {args.run} -> {dest}")
    print("Commit it with the reason for the reset (new baseline / toolchain change / hardware change).")
    return 0


def _stats(values, unit, sid, tier, iterations, op=None):
    vs = sorted(values)
    n = len(vs)
    mean = sum(vs) / n
    stddev = (sum((v - mean) ** 2 for v in vs) / (n - 1)) ** 0.5 if n > 1 else 0.0
    pos = 0.95 * (n - 1)
    lo, hi = int(pos), min(int(pos) + 1, n - 1)
    p95 = vs[lo] + (vs[hi] - vs[lo]) * (pos - lo)
    r = lambda v: round(v, 1)
    return {
        "id": sid, "op": op, "tier": tier, "iterations": iterations, "warmup": 0,
        "unit": unit, "median": r(vs[n // 2] if n % 2 else (vs[n // 2 - 1] + vs[n // 2]) / 2),
        "p95": r(p95), "min": r(vs[0]), "max": r(vs[-1]), "mean": r(mean),
        "stddev": r(stddev), "memDeltaMB": 0,
    }


# Which PerfStore frame context carries each interaction scenario's hitches.
UI_CONTEXTS = {
    "atlas.filters": "atlas",
    "atlas.addFlow": "atlas",
    "atlas.searchAddFlow": "atlas",
    "atlas.endurance": "atlas",
    "atlas.granularity": "atlas",
    "atlas.mapModes": "atlas",
    "atlas.globeProjection": "atlas",
    "atlas.parks": "atlas",
    "atlas.timeZones": "atlas",
    "atlas.timeZoneProjection": "atlas",
    "atlas.panzoom": "atlas",
    "atlas.sustainedEnergy": "atlas",
    "atlas.lensSwitch": "atlas",
    "atlas.boundaryFlags": "atlas",
    "atlas.photoBubbles": "atlas",
    "atlas.photoExclusion": "atlas",
    "atlas.pressureGlobe": "atlas",
    "achievements.scroll": "achievements",
    "passport.pager": "passport",
    "passport.pdfSettings": "passport",
    "atlas.photoExclusionAcknowledgement": "atlas",
    "atlas.photoExclusionAcknowledgement.relaunch": "atlas",
    "atlas.photoExclusionAcknowledgement.newOutside": "atlas",
    "atlas.photoExclusionAcknowledgement.newExcluded": "atlas",
    "trips.directCreation": "trips",
    # The cover picker/editor crosses system sheets; account for every active frame context.
    "trips.coverSelection": None,
    "places.scroll": "places",
    "country.weatherPrompt": "places",
    "country.tabs": "places",
    "record.open": "record",
    "record.photoScopePrimaryAction": "record",
    "friends.scroll": "friends",
    "friends.removeConfirmation": "friends",
    "friends.activityTimeline": "friends",
    "profile.scroll": "profile",
    "profile.tools": "profile",
    "profile.heroLayout": "profile",
    "profile.bannerEditor": "profile",
    "settings.open": "settings",
    "settings.storageConsumption": "settings",
    "settings.remoteMCP": "settings",
    "settings.importLiveActivity": "settings",
    "feedback.thermalReport": "settings",
    "feedback.storageConsent": "settings",
    "feedback.advancedDetailed": "settings.support",
    "feedback.inspectorDetailed": "settings.support",
    "storage.advancedInspector": "settings.support",
    "storage.inspector": "settings.data",
    "profile.flightTimeZones": "profile",
    "widgets.customize": "settings",
    "widgets.clockCatalog": "settings",
    "settings.photoRoutes": "settings",
    "qualityOfLife.dataTools": "settings",
    "qualityOfLife.settingsSearch": "settings",
    "qualityOfLife.globalSearch": "profile",
    "qualityOfLife.settingsCategories": "settings",
    "atlas.photoRoutes": "atlas",
    "atlas.searchAndReset": "atlas",
    "atlas.radiusToolHandoff": "atlas",
    "tour.safeArea": "settings",
    "dna.open": "dna",
    "stamps.open": "stamps",
    "passport.worldClockMovedToAtlas": "passport",
    "passport.favoriteClock": "worldClock",
    "passport.chipConsent": "profile",
    "passport.immediateLockGuard": "profile",
    "passport.stampsToolbar": "passport",
    "travelGames.open": "travelGames",
    "manualOnly.games": "travelGames",
    "constellations.open": "constellations",
    "constellations.lifecycle": "constellations",
    "memories.notificationSettings": "memories",
    "memories.hub": "memories",
    "settings.boundaryFlags": "settings",
    "settings.optionalCountryInventory": "profile",
    "photoExplorer.open": "photoExplorer",
    "photoExplorer.search": "photoExplorer",
    "photoExplorer.collections": "photoExplorer.collections",
    "photoExplorer.map": "photoExplorer.map",
    "photoExplorer.timeline": "photoExplorer.timeline",
    "photoExplorer.searches": "photoExplorer.searches",
    "photoExplorer.compare": "photoExplorer.compare",
    "photoExplorer.organize": "photoExplorer.organize",
    "import.batchSources": "record",
    "import.templateExamples": "record",
    "sync.healthy": "atlas",
    "sync.warning": "atlas",
    "security.pinUnlock": "atlas",
    "security.biometricAuto": "atlas",
    "security.exportPIN": "settings",
    "tabs.cycle": None,   # whole-run hitch total across contexts
    "passport.revisits": None,  # Passport/Achievements/Atlas cycle, including real async workers
    "passport.heatmapCaching": "passport",
    "passport.summaryReuse": "passport",
    "settings.restore": "settings",
    "atlas.timeZoneOptions": "atlas",
    "navigation.firstInteraction": None,
}

# This is a coverage contract, not just a list used for attribution. A UI test can be skipped by
# XCTest and still leave the lane green; ui-fold therefore requires every benchmark journey and
# the exact number of snapshots that makes its measurement valid.
UI_SNAPSHOT_CONTRACT = {
    "launch.cold": 6,
    **{name: (9 if name.startswith("atlas.") else 3) for name in UI_CONTEXTS},
    # These renderer/crash journeys perform one complete interaction window. The repeated Atlas
    # endurance tests continue to own the nine-snapshot distribution contracts.
    "atlas.filters": 3,
    "atlas.photoRoutes": 3,
    "atlas.searchAndReset": 3,
    "atlas.radiusToolHandoff": 3,
    "atlas.boundaryFlags": 3,
    "atlas.photoBubbles": 3,
    "atlas.photoExclusion": 3,
    "atlas.photoExclusionAcknowledgement": 3,
    "atlas.photoExclusionAcknowledgement.relaunch": 3,
    "atlas.photoExclusionAcknowledgement.newOutside": 3,
    "atlas.photoExclusionAcknowledgement.newExcluded": 3,
    "atlas.pressureGlobe": 3,
    "memories.hub": 3,
    "settings.boundaryFlags": 3,
    "atlas.timeZoneOptions": 3,
    "atlas.timeZoneProjection": 3,
}

# This regression deliberately seeds 82,000 photos regardless of the general UI lane. It must
# remain mandatory at stress, without accidentally requiring every other journey at stress too.
UI_FIXED_FIXTURE_TIERS = {"atlas.pressureGlobe": "stress"}


def ui_snapshot_coverage_errors(by_scenario, requested_tier=None):
    tiers = {requested_tier} if requested_tier else {
        sid.rpartition("@")[2] for sid in by_scenario
        if "@" in sid and sid.rpartition("@")[0] not in UI_FIXED_FIXTURE_TIERS
    }
    if not tiers:
        return ["UI coverage requires a general fixture tier, not only fixed-tier journeys"]
    expected = {
        f"{base}@{UI_FIXED_FIXTURE_TIERS.get(base, tier)}": count
        for tier in tiers for base, count in UI_SNAPSHOT_CONTRACT.items()
    }
    errors = []
    for sid, count in sorted(expected.items()):
        actual = len(by_scenario.get(sid, []))
        if actual != count:
            errors.append(f"{sid}: coverage contract requires {count} snapshot(s), found {actual}")
    for sid in sorted(set(by_scenario) - set(expected)):
        errors.append(f"{sid}: missing from UI_SNAPSHOT_CONTRACT/UI_CONTEXTS")
    return errors

REQUIRED_LAUNCH_MILESTONES = (
    "appInit", "containerReady", "bootstrapStart", "marksConfigured", "geometryLoaded",
    "monitorStart", "firstInteractive", "splashAnimationStart", "splashAnimationSettled",
    "atlasRenderRequested", "atlasReady", "atlasFirstRender", "atlasOverlaysApplied",
    "atlasContentRendered", "splashFadeStarted", "splashAnimationFinished",
)

# Bootstrap and LaunchView start as sibling SwiftUI tasks, so neither start marker is ordered
# relative to the other. The edges below express every real dependency without inventing one.
REQUIRED_LAUNCH_ORDER = (
    ("appInit", "containerReady"),
    ("containerReady", "bootstrapStart"),
    ("containerReady", "splashAnimationStart"),
    ("bootstrapStart", "marksConfigured"),
    ("marksConfigured", "geometryLoaded"),
    ("geometryLoaded", "monitorStart"),
    ("monitorStart", "firstInteractive"),
    ("firstInteractive", "splashAnimationStart"),
    ("splashAnimationStart", "splashAnimationSettled"),
    ("splashAnimationSettled", "atlasRenderRequested"),
    ("atlasRenderRequested", "atlasReady"),
    ("atlasReady", "atlasFirstRender"),
    ("atlasFirstRender", "atlasOverlaysApplied"),
    ("atlasOverlaysApplied", "atlasContentRendered"),
    ("atlasContentRendered", "splashFadeStarted"),
    ("splashFadeStarted", "splashAnimationFinished"),
)

LAUNCH_PHASES = {
    "preMain": (None, "appInit"),
    "containerSetup": ("appInit", "containerReady"),
    "rootConstruction": ("containerReady", "splashAnimationStart"),
    "bootstrap": ("bootstrapStart", "firstInteractive"),
    "splashMotion": ("splashAnimationStart", "splashAnimationSettled"),
    "atlasCreation": ("atlasRenderRequested", "atlasReady"),
    "atlasFirstFrame": ("atlasRenderRequested", "atlasFirstRender"),
    "atlasContentApply": ("atlasFirstRender", "atlasOverlaysApplied"),
    "atlasContentRender": ("atlasOverlaysApplied", "atlasContentRendered"),
    "atlasVisualReady": ("atlasRenderRequested", "atlasContentRendered"),
    "splashHold": ("splashAnimationSettled", "splashFadeStarted"),
    "splashFade": ("splashFadeStarted", "splashAnimationFinished"),
    "totalVisible": (None, "splashAnimationFinished"),
}

LAUNCH_HITCH_PHASES = {
    "splashMotion": ("splashAnimationStart", "splashAnimationSettled"),
    "atlasInitialRender": ("atlasRenderRequested", "atlasContentRendered"),
    "splashFade": ("splashFadeStarted", "splashAnimationFinished"),
    "totalVisible": ("splashAnimationStart", "splashAnimationFinished"),
}

LAUNCH_OPS = {
    "AtlasAnnotationsRebuild", "AtlasInitialContentToRender", "AtlasOverlaysRebuild",
    "gazetteer.anchors.load", "gazetteer.countries.load", "gazetteer.states.load", "marks.reload",
}


def _iso_date(value):
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except (TypeError, ValueError):
        return None


def _snapshot_elapsed(snapshot):
    generated = _iso_date(snapshot.get("generatedAt"))
    started = _iso_date(snapshot.get("processStart"))
    if generated and started:
        return max(0.0, (generated - started).total_seconds())
    samples = snapshot.get("samples", [])
    return max((float(s.get("t", 0)) for s in samples), default=0.0)


def _launch_map(snapshot):
    return {m["name"]: float(m["ms"]) for m in snapshot.get("launch", [])}


def _phase_values(entries, start_name, end_name):
    values = []
    for entry in entries:
        milestones = _launch_map(entry["snapshot"])
        start = milestones.get(start_name, 0.0) if start_name else 0.0
        values.append(milestones[end_name] - start)
    return values


def _hitch_phase_values(entries, start_name, end_name):
    counts, totals, worsts = [], [], []
    for entry in entries:
        snapshot = entry["snapshot"]
        milestones = _launch_map(snapshot)
        start, end = milestones[start_name], milestones[end_name]
        hitches = [
            float(h.get("ms", 0)) for h in snapshot.get("frames", {}).get("recent", [])
            if start < float(h.get("t", 0)) * 1_000 <= end
        ]
        counts.append(float(len(hitches)))
        totals.append(sum(hitches))
        worsts.append(max(hitches, default=0.0))
    return counts, totals, worsts


def _append_launch_metrics(scenarios, entries, base, tier):
    for name in REQUIRED_LAUNCH_MILESTONES:
        values = [_launch_map(e["snapshot"])[name] for e in entries]
        scenarios.append(_stats(values, "ms", f"{base}.{name}@{tier}", tier, len(values)))

    for phase, (start, end) in LAUNCH_PHASES.items():
        values = _phase_values(entries, start, end)
        scenarios.append(_stats(values, "ms", f"{base}.phase.{phase}@{tier}", tier, len(values)))

    for phase, (start, end) in LAUNCH_HITCH_PHASES.items():
        counts, totals, worsts = _hitch_phase_values(entries, start, end)
        scenarios.append(_stats(counts, "count", f"{base}.{phase}.hitches@{tier}", tier, len(counts)))
        scenarios.append(_stats(totals, "ms", f"{base}.{phase}.hitchMS@{tier}", tier, len(totals)))
        scenarios.append(_stats(worsts, "ms", f"{base}.{phase}.worstHitchMS@{tier}", tier, len(worsts)))

    peaks = []
    for entry in entries:
        snapshot = entry["snapshot"]
        finish_s = _launch_map(snapshot)["splashAnimationFinished"] / 1_000 + 0.75
        samples = [float(s.get("residentMB", 0)) for s in snapshot.get("samples", [])
                   if float(s.get("t", 0)) <= finish_s]
        if not samples:
            samples.append(float(snapshot.get("live", {}).get("residentMB", 0)))
        peaks.append(max(samples, default=0.0))
    scenarios.append(_stats(peaks, "MB", f"{base}.peakResidentMB@{tier}", tier, len(peaks)))

    op_values = {}
    for entry in entries:
        snapshot = entry["snapshot"]
        finish_s = _launch_map(snapshot)["splashAnimationFinished"] / 1_000
        for op in snapshot.get("recentOps", []):
            name = op.get("name")
            if name in LAUNCH_OPS and float(op.get("t", 0)) <= finish_s:
                op_values.setdefault(name, []).append(float(op.get("ms", 0)))
    for name, values in sorted(op_values.items()):
        scenarios.append(_stats(values, "ms", f"{base}.op.{name}@{tier}", tier,
                                len(values), op=name))


def cmd_ui_fold(args):
    raw = []
    for name in sorted(os.listdir(args.raw_dir)):
        if not name.endswith(".json"):
            continue
        entry = load(os.path.join(args.raw_dir, name))
        if entry.get("scenario") == "app-preview":
            # Functional/screenshot journeys use this untiered fixture label and do not
            # define settle/baseline/post measurement windows. Keep their raw files as
            # diagnostics; they cannot substitute for any required benchmark scenario.
            print(f"diagnostic screenshot session excluded from UI metrics: {name}")
            continue
        entry["snapshot"] = json.loads(entry["snapshot"])
        raw.append(entry)
    if not raw:
        print("no raw UI snapshots found")
        return 2

    by_scenario = {}
    for e in raw:
        by_scenario.setdefault(e["scenario"], []).append(e)

    scenarios = []
    errors = []
    os_version = raw[0]["snapshot"].get("device", {}).get("osVersion", "0")

    def context_totals(snapshot, base):
        """(count, totalMS, worstMS) for the scenario's frame context (or whole run)."""
        frames = snapshot.get("frames", {})
        ctx = UI_CONTEXTS.get(base)
        if ctx:
            info = frames.get("byContext", {}).get(ctx, {})
            return info.get("count", 0), info.get("totalMS", 0), info.get("worstMS", 0)
        by_ctx = frames.get("byContext", {}).values()
        return (frames.get("totalHitches", 0),
                sum(i.get("totalMS", 0) for i in by_ctx),
                max((i.get("worstMS", 0) for i in by_ctx), default=0))

    thermal_rank = {"nominal": 0, "fair": 1, "serious": 2, "critical": 3}
    worst_thermal = "nominal"
    low_power = False
    for e in raw:
        for s in e["snapshot"].get("samples", []) + [e["snapshot"].get("live", {})]:
            t = s.get("thermal", "nominal")
            if thermal_rank.get(t, 0) > thermal_rank.get(worst_thermal, 0):
                worst_thermal = t
            low_power = low_power or bool(s.get("lowPower", False))

    if not getattr(args, "allow_partial", False):
        errors.extend(ui_snapshot_coverage_errors(by_scenario, getattr(args, "ui_tier", None)))

    for sid, entries in sorted(by_scenario.items()):
        entries.sort(key=lambda e: e.get("seq", 0))
        base, _, tier = sid.partition("@")
        if base.startswith("launch"):
            if len(entries) < 6:
                errors.append(f"{sid}: expected 6 launch snapshots, found {len(entries)}")
            for entry in entries:
                milestones = _launch_map(entry["snapshot"])
                missing = [name for name in REQUIRED_LAUNCH_MILESTONES if name not in milestones]
                if missing:
                    errors.append(f"{sid} seq {entry.get('seq')}: missing {', '.join(missing)}")
                    continue
                if any(value < 0 for value in milestones.values()):
                    errors.append(f"{sid} seq {entry.get('seq')}: negative launch milestone")
                for start, end in REQUIRED_LAUNCH_ORDER:
                    if milestones[end] < milestones[start]:
                        errors.append(
                            f"{sid} seq {entry.get('seq')}: {end} precedes {start}"
                        )
                for phase, (start, end) in LAUNCH_PHASES.items():
                    start_ms = milestones.get(start, 0.0) if start else 0.0
                    if milestones[end] < start_ms:
                        errors.append(f"{sid} seq {entry.get('seq')}: phase {phase} is out of order")

            valid = [e for e in entries
                     if all(name in _launch_map(e["snapshot"])
                            for name in REQUIRED_LAUNCH_MILESTONES)]
            if not valid:
                continue
            # The first clean-install launch provisions the deterministic fixture and warms system
            # services. Preserve it as a first-touch diagnostic, then gate the next five comparable
            # warm-system cold processes as launch.cold.
            _append_launch_metrics(scenarios, valid[:1], "launch.firstTouch", tier)
            kept = valid[1:] if len(valid) > 1 else valid
            _append_launch_metrics(scenarios, kept, base, tier)
        else:
            if len(entries) < 3 or len(entries) % 3 != 0:
                errors.append(
                    f"{sid}: expected complete settle/baseline/post triplets, "
                    f"found {len(entries)} snapshot(s)"
                )
                continue

            counts, hitch_totals, worst_hitches = [], [], []
            peaks, growths = [], []
            energy_durations, average_cpu, p95_cpu = [], [], []
            cpu_core_seconds, battery_drops, thermal_rises = [], [], []
            spin_ticks = []
            op_values = {}
            for triplet_index in range(0, len(entries), 3):
                # The first snapshot is the background/resume settle checkpoint. The second was
                # captured after reactivation settled and is the exact interaction baseline.
                pre = entries[triplet_index + 1]["snapshot"]
                post = entries[triplet_index + 2]["snapshot"]
                post_count, post_ms, _ = context_totals(post, base)
                pre_count, pre_ms, _ = context_totals(pre, base)
                counts.append(float(max(0, post_count - pre_count)))
                hitch_totals.append(float(max(0.0, post_ms - pre_ms)))

                # generatedAt/processStart gives the exact in-process pre/post window. Using the
                # hitch ring's last N rows would misattribute launch work when a scenario is busy.
                window_start = _snapshot_elapsed(pre)
                window_end = _snapshot_elapsed(post)
                if base == "trips.coverSelection":
                    # A zero hitch count is not a pass if the sheet disabled frame observation.
                    # Trip surfaces balance begin/endFrameContext through their view lifecycle.
                    tracked_samples = [s for s in post.get("samples", [])
                        if window_start < float(s.get("t", 0)) <= window_end
                        and s.get("phase") == "active"
                        and (s.get("context") == "trips"
                             or str(s.get("context", "")).startswith("trips."))]
                    if len(tracked_samples) < 2:
                        errors.append(f"{sid}: cover window needs at least two active trip frame-context samples")
                context = UI_CONTEXTS.get(base)
                worst_hitches.append(float(max((h.get("ms", 0)
                    for h in post.get("frames", {}).get("recent", [])
                    if window_start < h.get("t", 0) <= window_end
                    and (context is None or h.get("context") == context)), default=0)))

                pre_resident = float(pre.get("live", {}).get("residentMB", 0))
                post_resident = float(post.get("live", {}).get("residentMB", 0))
                residents = [float(s.get("residentMB", 0)) for s in post.get("samples", [])
                             if window_start < float(s.get("t", 0)) <= window_end]
                residents += [pre_resident, post_resident]
                peaks.append(max(residents, default=0.0))
                growths.append(post_resident - pre_resident)

                if base.startswith("atlas.sustainedEnergy"):
                    spin_ticks.append(float(max(
                        0,
                        int(post.get("data", {}).get("atlasSpinTicks", 0))
                        - int(pre.get("data", {}).get("atlasSpinTicks", 0)),
                    )))
                    # Restrict energy metrics to the final quiet segment so they measure the
                    # continuous render loop instead of launch or MapKit tile setup. The device
                    # lane keeps a full minute; Simulator CPU calibration uses thirty seconds.
                    idle_window = 60.0 if args.kind == "device" else 30.0
                    energy_start = max(window_start, window_end - idle_window)
                    duration = max(0.0, window_end - energy_start)
                    window_samples = [s for s in post.get("samples", [])
                                      if energy_start < float(s.get("t", 0)) <= window_end
                                      and s.get("phase", "active") == "active"]
                    if duration < 15:
                        errors.append(
                            f"{sid} seq {entries[triplet_index + 2].get('seq')}: "
                            f"sustained window is only {duration:.1f}s (minimum 15s)"
                        )
                    if len(window_samples) < 6:
                        errors.append(
                            f"{sid} seq {entries[triplet_index + 2].get('seq')}: "
                            f"sustained window has only {len(window_samples)} resource samples "
                            "(minimum 6)"
                        )
                    cpus = [float(s.get("cpuPct", 0)) for s in window_samples]
                    avg = sum(cpus) / len(cpus) if cpus else 0.0
                    sorted_cpu = sorted(cpus)
                    cpu_p95 = 0.0
                    if sorted_cpu:
                        position = 0.95 * (len(sorted_cpu) - 1)
                        lower = int(position)
                        upper = min(lower + 1, len(sorted_cpu) - 1)
                        cpu_p95 = (sorted_cpu[lower]
                                   + (sorted_cpu[upper] - sorted_cpu[lower])
                                   * (position - lower))
                    energy_durations.append(duration)
                    average_cpu.append(avg)
                    p95_cpu.append(cpu_p95)
                    cpu_core_seconds.append(avg / 100.0 * duration)

                    prior_samples = [s for s in post.get("samples", [])
                                     if float(s.get("t", 0)) <= energy_start
                                     if float(s.get("battery", -1)) >= 0]
                    if not prior_samples:
                        prior_samples = [s for s in pre.get("samples", [])
                                         if float(s.get("battery", -1)) >= 0]
                    after_samples = [s for s in window_samples
                                     if float(s.get("battery", -1)) >= 0]
                    battery_before = (float(prior_samples[-1]["battery"])
                                      if prior_samples else -1)
                    battery_after = (float(after_samples[-1]["battery"])
                                     if after_samples else -1)
                    battery_drops.append(
                        max(0.0, (battery_before - battery_after) * 100.0)
                        if battery_before >= 0 and battery_after >= 0 else 0.0)

                    initial_thermal = pre.get("live", {}).get("thermal", "nominal")
                    highest_thermal = max(
                        [thermal_rank.get(initial_thermal, 0)]
                        + [thermal_rank.get(s.get("thermal", "nominal"), 0)
                           for s in window_samples]
                    )
                    thermal_rises.append(float(max(
                        0, highest_thermal - thermal_rank.get(initial_thermal, 0))))

                for op in post.get("recentOps", []):
                    t = float(op.get("t", 0))
                    if window_start < t <= window_end:
                        op_values.setdefault(op.get("name", "unknown"), []).append(
                            float(op.get("ms", 0)))

            iterations = len(counts)
            scenarios.append(_stats(counts, "count", sid, tier, iterations))
            # Always emit zero rows. If a previously smooth interaction gains its first hitch, it
            # must compare as a regression instead of appearing as an ungated new scenario.
            scenarios.append(_stats(hitch_totals, "ms", f"{base}.hitchMS@{tier}", tier, iterations))
            scenarios.append(_stats(worst_hitches, "ms", f"{base}.worstHitchMS@{tier}", tier, iterations))
            scenarios.append(_stats(peaks, "MB", f"{base}.peakResidentMB@{tier}", tier, iterations))
            scenarios.append(_stats(growths, "MB", f"{base}.residentGrowthMB@{tier}", tier, iterations))
            if base.startswith("atlas.sustainedEnergy"):
                scenarios.append(_stats(energy_durations, "s", f"{base}.duration@{tier}", tier, iterations))
                scenarios.append(_stats(average_cpu, "%", f"{base}.averageCPU@{tier}", tier, iterations))
                scenarios.append(_stats(p95_cpu, "%", f"{base}.p95CPU@{tier}", tier, iterations))
                scenarios.append(_stats(cpu_core_seconds, "core-s", f"{base}.cpuCoreSeconds@{tier}", tier, iterations))
                scenarios.append(_stats(battery_drops, "pp", f"{base}.batteryDrop@{tier}", tier, iterations))
                scenarios.append(_stats(thermal_rises, "rank", f"{base}.thermalRise@{tier}", tier, iterations))
                scenarios.append(_stats(spin_ticks, "count", f"{base}.cameraTicks@{tier}", tier, iterations))
            for name, values in sorted(op_values.items()):
                scenarios.append(_stats(values, "ms", f"{base}.op.{name}@{tier}", tier,
                                        len(values), op=name))

            if base == "tabs.cycle":
                # Keep the original stable ID while also publishing per-scenario peak/growth rows.
                peak = next(s["median"] for s in reversed(scenarios)
                            if s["id"] == f"{base}.peakResidentMB@{tier}")
                scenarios.append(_stats([peak], "MB", f"memory.tabCycle@{tier}", tier, iterations))

    if errors:
        print("UI snapshot validation failed:")
        for error in errors:
            print(f"  - {error}")
        return 2

    # osVersion is ProcessInfo's verbose string (e.g. "Version 26.0 (Build 23A123)").
    m = re.search(r"(\d+)", str(os_version))
    major = m.group(1) if m else "0"
    slug = "".join(c for c in args.sim_name.lower() if c.isalnum())
    run = {
        "schema": 2,
        "suite": "ui",
        # Corrected fixture identity prevents manual-only -> standard appending a second world.
        # Relative timings from the old workload are not comparable; absolute/coverage gates stay.
        "suiteVersion": "2026.09.1",
        "runID": args.run_id,
        "date": raw[0]["snapshot"].get("generatedAt", ""),
        "env": {
            "kind": args.kind,
            "envKey": f"{args.kind}-{slug}-ios{major}",
            "deviceName": args.sim_name,
            "deviceModel": raw[0]["snapshot"].get("device", {}).get("model", "unknown"),
            "runtime": os_version,
            "thermal": worst_thermal,
            "lowPowerMode": low_power,
        },
        "tiers": sorted({sid.rpartition("@")[2] for sid in by_scenario if "@" in sid}),
        "scenarios": scenarios,
    }
    save(args.out, run)
    print(f"folded {len(raw)} snapshot(s) into {len(scenarios)} scenario(s) -> {args.out}")
    return 0


def cmd_merge(args):
    merged = None
    scenarios = {}
    for path in args.inputs:
        run = load(path)
        if merged is None:
            merged = run
        for s in run.get("scenarios", []):
            scenarios[s["id"]] = s
    if merged is None:
        print("no input files")
        return 2
    merged["scenarios"] = [scenarios[k] for k in sorted(scenarios)]
    save(args.out, merged)
    print(f"merged {len(args.inputs)} file(s), {len(scenarios)} scenario(s) -> {args.out}")
    return 0


def cmd_latest_reference(args):
    current = load(args.run)
    current_path = os.path.realpath(args.run)
    current_env = current.get("env", {})
    current_date = _iso_date(current.get("date"))
    candidates = []
    for name in os.listdir(args.results_dir):
        if not name.endswith(".json"):
            continue
        path = os.path.join(args.results_dir, name)
        if os.path.realpath(path) == current_path:
            continue
        try:
            candidate = load(path)
        except (OSError, ValueError, json.JSONDecodeError):
            continue
        if candidate.get("suite") != current.get("suite"):
            continue
        env = candidate.get("env", {})
        if env.get("envKey") != current_env.get("envKey"):
            continue
        if any(env.get(key) and current_env.get(key) and env.get(key) != current_env.get(key)
               for key in ("runtime", "xcode", "deviceModel")):
            continue
        current_tiers, candidate_tiers = set(current.get("tiers") or []), set(candidate.get("tiers") or [])
        if current_tiers and candidate_tiers and current_tiers != candidate_tiers:
            continue
        date = _iso_date(candidate.get("date"))
        if current_date and date and date >= current_date:
            continue
        candidates.append((candidate.get("suiteVersion") == current.get("suiteVersion"),
                           date.timestamp() if date else 0.0, path))
    if not candidates:
        return 1
    same_version = [item for item in candidates if item[0]]
    pool = same_version or candidates
    print(max(pool, key=lambda item: item[1])[2])
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("stamp")
    p.add_argument("run")
    p.add_argument("--sha")
    p.add_argument("--branch")
    p.add_argument("--dirty", action="store_true")
    p.add_argument("--host")
    p.add_argument("--xcode")
    p.add_argument("--source-digest")
    p.set_defaults(fn=cmd_stamp)

    p = sub.add_parser("attest")
    p.add_argument("run")
    p.add_argument("out")
    p.add_argument("--source-digest", required=True)
    p.add_argument("--marketing-version", required=True)
    p.add_argument("--build", required=True)
    p.set_defaults(fn=cmd_attest)

    p = sub.add_parser("compare")
    p.add_argument("run")
    p.add_argument("--baseline")
    p.add_argument("--strict", action="store_true")
    p.add_argument("--budgets")
    p.add_argument("--no-budgets", action="store_true")
    p.add_argument("--contracts")
    p.add_argument("--no-contracts", action="store_true")
    p.add_argument("--allow-env-drift", action="store_true")
    p.set_defaults(fn=cmd_compare)

    p = sub.add_parser("promote")
    p.add_argument("run")
    p.add_argument("--reason")
    p.set_defaults(fn=cmd_promote)

    p = sub.add_parser("merge")
    p.add_argument("out")
    p.add_argument("inputs", nargs="+")
    p.set_defaults(fn=cmd_merge)

    p = sub.add_parser("ui-fold")
    p.add_argument("out")
    p.add_argument("raw_dir")
    p.add_argument("--sim-name", required=True)
    p.add_argument("--kind", default="sim", choices=["sim", "device"])
    p.add_argument("--run-id")
    p.add_argument("--ui-tier", choices=["small", "medium", "stress"],
                   help="general UI fixture tier; fixed stress regressions remain mandatory")
    p.add_argument("--allow-partial", action="store_true",
                   help="developer-only: fold a focused subset without enforcing the UI contract")
    p.set_defaults(fn=cmd_ui_fold)

    p = sub.add_parser("latest-reference")
    p.add_argument("run")
    p.add_argument("--results-dir", default=os.path.join(REPO_ROOT, "bench", "results"))
    p.set_defaults(fn=cmd_latest_reference)

    args = ap.parse_args()
    sys.exit(args.fn(args) or 0)


if __name__ == "__main__":
    main()
