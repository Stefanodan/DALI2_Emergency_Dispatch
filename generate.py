#!/usr/bin/env python3
"""
generate.py - expands the DALI2 templates into examples/emergency_hospital.pl

The generator contains NO DALI logic: it only (1) parses wards/patients,
(2) substitutes placeholders, (3) expands and concatenates the templates.
Agent logic lives in templates/*.pl: to change it, edit the template and
regenerate - never this script.

Deterministic: same input -> byte-identical output (block order follows the
order of the config files; no dict influences the emission order).

Usage:   python generate.py
"""

import re
import sys
from pathlib import Path

# --- paths (relative to the project root = folder of this file) ---
ROOT      = Path(__file__).resolve().parent
WARDS     = ROOT / "config" / "wards"
PATIENTS  = ROOT / "config" / "patients"
TEMPLATES = ROOT / "templates"
OUTPUT    = ROOT / "examples" / "emergency_hospital.pl"

STAFF       = ["Nurses", "Doctors", "Resuscitators"]  # order in config/wards: [nurses, doctors, resuscitators]
MARKER_LINE = "%%===BODY==="                          # marker line: doc above is dropped, body below is emitted

RE_WARD     = re.compile(r"^\s*ward\(\s*(\w+)\s*,\s*\[\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\]\s*\)\s*\.\s*$")
RE_PATIENT  = re.compile(r"^\s*patient\(\s*(\w+)\s*,\s*(\w+)\s*\)\s*\.\s*$")

HEADER = """\
%% ============================================================
%% GENERATED FILE - produced by generate.py - DO NOT EDIT BY HAND
%% To change the logic: edit the templates in templates/ and regenerate:
%%     python generate.py
%% Configuration sources: config/wards, config/patients
%% ============================================================
"""


def parse_config(path, regex, kind):
    """Reads a config file skipping blank lines and comments (%); applies the regex
    to every significant line. Returns a list of tuples, in file order."""
    rows = []
    for n, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("%"):
            continue
        m = regex.match(line)
        if not m:
            sys.exit(f"[generate.py] {path.name}:{n}: unrecognised {kind} line: {raw!r}")
        rows.append(m.groups())
    return rows


def strip_doc(name, txt):
    """Returns the template body: everything after the marker line.
    The marker must appear as a LINE OF ITS OWN (exact match after strip) and
    EXACTLY once, so that a '%%===BODY===' inside a string or comment is never
    mistaken for the delimiter. Fails loudly otherwise."""
    lines = txt.splitlines(keepends=True)
    hits = [i for i, ln in enumerate(lines) if ln.strip() == MARKER_LINE]
    if len(hits) != 1:
        sys.exit(f"[generate.py] {name}: expected exactly 1 marker '{MARKER_LINE}' on its own "
                 f"line, found {len(hits)}")
    return "".join(lines[hits[0] + 1:])


def template_body(name):
    """Reads a template and returns only the body (after the marker line)."""
    return strip_doc(name, (TEMPLATES / name).read_text(encoding="utf-8"))


def expand(body, mapping):
    """Substitutes {{KEY}} -> value; fails if any placeholder is left unresolved."""
    for key, val in mapping.items():
        body = body.replace("{{" + key + "}}", val)
    leftover = re.findall(r"\{\{(\w+)\}\}", body)
    if leftover:
        sys.exit(f"[generate.py] unresolved placeholders: {sorted(set(leftover))}")
    return body


def staff_atom(nurses, doctors, resuscitators):
    """[4,2,2] -> ['Nurses'-4,'Doctors'-2,'Resuscitators'-2]"""
    pairs = (f"'{name}'-{val}" for name, val in zip(STAFF, (nurses, doctors, resuscitators)))
    return "[" + ",".join(pairs) + "]"


def main():
    wards    = parse_config(WARDS, RE_WARD, "ward")
    patients = parse_config(PATIENTS, RE_PATIENT, "patient")

    # validation: every patient must belong to a declared ward
    ward_names = {w for (w, *_ ) in wards}
    for (pid, ward) in patients:
        if ward not in ward_names:
            sys.exit(f"[generate.py] patient {pid}: ward '{ward}' not declared in config/wards")

    ward_tpl   = template_body("ward.template.pl")
    sensor_tpl = template_body("health_sensor.template.pl")
    sim_tpl    = template_body("values_simulator.template.pl")

    parts = [HEADER]

    # 1) ward blocks - in config/wards order
    for (w, n, d, r) in wards:
        parts.append(expand(ward_tpl, {
            "AGENT_NAME": f"ward_{w}",
            "WARD":       w,
            "STAFF":      staff_atom(n, d, r),
        }))

    # 2) health_sensor blocks - in config/patients order
    for (pid, ward) in patients:
        parts.append(expand(sensor_tpl, {
            "AGENT_NAME": f"health_sensor_{ward}_{pid}",
            "WARD":       ward,
            "PATIENT":    pid,
        }))

    # 3) hr_coordinator - fixed block
    hrc = TEMPLATES / "hr_coordinator.block.pl"
    if hrc.exists():
        wards_atom = "[" + ", ".join(f"ward_{w}" for (w, *_ ) in wards) + "]"
        parts.append(expand(template_body("hr_coordinator.block.pl"), {"WARDS": wards_atom}))
    else:
        sys.stderr.write(
            "[generate.py] WARNING: templates/hr_coordinator.block.pl missing -> "
            "hr_coordinator NOT included: the inter-ward loan path will not work.\n"
        )
        parts.append(
            "%% ============================================================\n"
            "%% hr_coordinator: BLOCK MISSING\n"
            "%% ============================================================\n"
        )

    # 4) values_simulator - injected targets = ALL patients (config/patients order)
    hr_targets = "\n".join(
        f"believes(sim_hr_target({pid}, health_sensor_{ward}_{pid}))."
        for (pid, ward) in patients
    )
    oo_targets = "\n".join(
        f"believes(sim_oo_target({pid}, health_sensor_{ward}_{pid}))."
        for (pid, ward) in patients
    )
    parts.append(expand(sim_tpl, {"TARGETS": hr_targets + "\n" + oo_targets}))

    # 5) logger - fixed block
    parts.append(template_body("logger.block.pl"))

    OUTPUT.write_text("\n".join(parts), encoding="utf-8")
    print(f"[generate.py] wrote {OUTPUT.relative_to(ROOT)}: "
          f"{len(wards)} ward, {len(patients)} health_sensor, +values_simulator +logger"
          + ("" if hrc.exists() else " (hr_coordinator MISSING)"))


if __name__ == "__main__":
    main()
