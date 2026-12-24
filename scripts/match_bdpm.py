#!/usr/bin/env python3
"""Dawaï — pre-fill the barcode dictionary from the French public medicine database (BDPM).

Usage:
  python3 -I scripts/match_bdpm.py <dir with CIS_bdpm.txt, CIS_CIP_bdpm.txt, CIS_COMPO_bdpm.txt> \
          [--registry supabase/seed/repertoire_medicaments_mauritanie_mars2026.csv] \
          [--out supabase/manual/barcodes_seed_bdpm.sql]

The three files come from https://base-donnees-publique.medicaments.gouv.fr (« Téléchargements »).
No network access, no dependency (standard library only).

What it does: for every French presentation on sale (CIP13 = the EAN-13 printed under the bars) it looks for ONE line of the
national registry (Mauritania) with the same brand, the same active substance(s), the same strength, the same form and the
same pack size. Only matches where all five agree and where the registry line is unique are written. Everything doubtful
is left out and counted in the report. The generated SQL (to paste in the SQL Editor after 045) finds the medicines by
(name, active ingredient, form) as written in the registry, and only inserts when exactly ONE medicine matches; it never
touches an existing code.
"""
import argparse
import csv
import re
import sys
import unicodedata
from collections import defaultdict, Counter
from pathlib import Path


def plain(text):
    text = unicodedata.normalize('NFD', (text or '').replace('\u00a0', ' ').lower().replace('œ', 'oe'))
    text = ''.join(c for c in text if not unicodedata.combining(c))
    return re.sub(r'\s+', ' ', text).strip()


def read_table(path):
    raw = Path(path).read_bytes()
    try:
        text = raw.decode('utf-8')
    except UnicodeDecodeError:
        text = raw.decode('cp1252')
    return [line.split('\t') for line in text.splitlines() if line.strip()]


# ---------------------------------------------------------------- forms
FORM_RULES = [
    (r'effervescent', 'cp_eff'), (r'orodispersible', 'cp_orodisp'), (r'\b(comprime|cp|cpr|comp|cps|comprimes)\b', 'cp'),
    (r'\b(gelule|gelules|gelu|gell|glle|gle|capsule|capsules|caps)\b', 'gelule'),
    (r'\b(sirop|sp|sir)\b', 'sirop'), (r'\b(suppositoire|suppositoires|supp|suppo)\b', 'supp'),
    (r'\b(suspension|susp)\b', 'susp'), (r'\b(collyre)\b', 'collyre'), (r'\b(creme|cr)\b', 'creme'), (r'\b(pommade|pom)\b', 'pommade'),
    (r'\b(gel)\b', 'gel'), (r'\b(poudre|pdre|pdr|pde|ppsb|pps|sachet|sachets|sach)\b', 'poudre'),
    (r'\b(solution|sol)\b', 'solution'), (r'\b(injectable|inj|amp|ampoule|ampoules)\b', 'inj'),
]


def form_class(text):
    t = plain(text)
    if 'effervescent' in t or re.search(r'\beff\b|\befferv', t):
        return 'cp_eff' if re.search(r'comprime|\bcp\b|\bcpr\b|\bcomp\b', t) else 'poudre_eff'
    if 'orodispersible' in t:
        return 'cp_orodisp'
    if re.search(r'solution buvable|\bsol buv|buvable', t) and not re.search(r'comprime|gelule|suspension', t):
        return 'solution'
    for pattern, name in FORM_RULES:
        if re.search(pattern, t):
            return name
    return None


# ---------------------------------------------------------------- strength / pack
UNIT_MG = {'mg': 1.0, 'g': 1000.0, 'mcg': 0.001, 'µg': 0.001, 'ug': 0.001, 'microgrammes': 0.001, 'microgramme': 0.001}


def num(text):
    return float(text.replace(',', '.').replace(' ', ''))


def strengths_registry(forme):
    """List of per-unit strengths in mg (or mg/ml for liquids) found in the registry form text."""
    t = plain(forme).replace(' mg', 'mg').replace(' g ', 'g ').replace('µ', 'u')
    out = []
    for m in re.finditer(r'(\d+(?:[.,]\d+)?)\s*(mg|g|mcg|ug)\s*/\s*(\d+(?:[.,]\d+)?)?\s*(ml|l)\b', t):
        vol = num(m.group(3)) if m.group(3) else 1.0
        vol *= 1000.0 if m.group(4) == 'l' else 1.0
        out.append(round(num(m.group(1)) * UNIT_MG[m.group(2)] / vol, 4))
    if out:
        return sorted(out)
    pct = re.search(r'(\d+(?:[.,]\d+)?)\s*%', t)
    if pct:
        return [round(num(pct.group(1)) * 10.0, 4)]            # 2.4 % = 24 mg/ml
    for m in re.finditer(r'(?<![\w.,/])(\d+(?:[.,]\d+)?)\s*(mg|g|mcg|ug)\b', t):
        out.append(round(num(m.group(1)) * UNIT_MG[m.group(2)], 4))
    return sorted(out)


def pack_registry(forme):
    """('units', n) for B/16 (boxes of units), ('ml', v) for F/60ML (bottles), else None."""
    t = plain(forme)
    m = re.search(r'\b[bs]\s*/\s*(\d+)\b', t)
    if m:
        return ('units', int(m.group(1)))
    m = re.search(r'\b(?:f|fl|flacon|tube|t)\s*/\s*(\d+(?:[.,]\d+)?)\s*(ml|g)\b', t)
    if m:
        return (m.group(2), num(m.group(1)))
    return None


def pack_french(label, form):
    t = plain(label)
    m = re.match(r'^(\d+)\s+\w[^,]*?de\s+(\d+)\s+', t)
    if m and re.search(r'plaquette|blister|sachet|ampoule|recipient|flacon', t[:40]):
        return ('units', int(m.group(1)) * int(m.group(2)))
    m = re.search(r'\bde\s+(\d+)\s+(?:comprime|gelule|capsule|suppositoire|sachet|ampoule|dose|patch|ovule)', t)
    if m:
        return ('units', int(m.group(1)))
    m = re.search(r'\bde\s+(\d+(?:[.,]\d+)?)\s*(ml|g)\b', t)
    if m and not re.match(r'^\d+\s', t):
        return (m.group(2), num(m.group(1)))
    m = re.match(r'^(\d+)\s+(?:flacon|tube|sachet|ampoule)', t)
    if m:
        return ('units', int(m.group(1)))
    return None


def strengths_french(compo_rows):
    """Per-unit strength of every active substance (SA): mg, or mg/ml when the reference is a volume."""
    out = []
    for dose, ref in compo_rows:
        d = plain(dose).replace('µ', 'u')
        m = re.match(r'^(\d+(?:[.,]\d+)?)\s*(mg|g|mcg|ug|microgrammes?)\b', d)
        if not m:
            return None
        unit = UNIT_MG.get(m.group(2).replace('microgrammes', 'mcg').replace('microgramme', 'mcg'))
        value = num(m.group(1)) * unit
        r = plain(ref)
        v = re.search(r'(\d+(?:[.,]\d+)?)\s*(ml|l)\b', r)
        if v:
            vol = num(v.group(1)) * (1000.0 if v.group(2) == 'l' else 1.0)
            value = value / vol
        out.append(round(value, 4))
    return sorted(out)


def close(a, b):
    return len(a) == len(b) and all(abs(x - y) <= max(1e-6, 0.002 * max(x, y)) for x, y in zip(a, b))


# ---------------------------------------------------------------- names
STOP = {'de', 'du', 'des', 'la', 'le', 'les', 'et', 'pour', 'en', 'a', 'au', 'aux', 'cp', 'sp', 'gel', 'inj', 'mg', 'g', 'ml', 'ui', 'ppsb', 'b', 'f', 'fl'}
SALTS = {'chlorhydrate', 'sodique', 'sodium', 'potassique', 'calcique', 'magnesium', 'maleate', 'mesilate', 'tartrate', 'sulfate', 'citrate', 'acetate',
         'phosphate', 'fumarate', 'besilate', 'succinate', 'hydrogenosulfate', 'monohydrate', 'dihydrate', 'trihydrate', 'anhydre', 'hemihydrate', 'base', 'de'}


def brand_tokens(name):
    t = plain(name)
    t = re.split(r'\s\d', t, maxsplit=1)[0]                       # before the first strength
    t = re.split(r',', t, maxsplit=1)[0]
    return frozenset(w for w in re.findall(r'[a-z]+', t) if w not in STOP and len(w) > 1)


def substance_key(name):
    words = [w for w in re.findall(r'[a-z]+', plain(name)) if w not in SALTS and len(w) > 2]
    return words[0] if words else None


def substances_registry(dci):
    parts = re.split(r'\s*(?:\+|/|;| et | associe| - )\s*', plain(dci))
    keys = sorted({k for k in (substance_key(p) for p in parts) if k})
    return keys


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('bdpm_dir')
    ap.add_argument('--registry', default='supabase/seed/repertoire_medicaments_mauritanie_mars2026.csv')
    ap.add_argument('--out', default='supabase/manual/barcodes_seed_bdpm.sql')
    args = ap.parse_args()
    d = Path(args.bdpm_dir)

    cis = {r[0]: r for r in read_table(d / 'CIS_bdpm.txt') if len(r) >= 7}
    cip = [r for r in read_table(d / 'CIS_CIP_bdpm.txt') if len(r) >= 7]
    compo = defaultdict(list)
    for r in read_table(d / 'CIS_COMPO_bdpm.txt'):
        if len(r) >= 7 and r[6].strip() == 'SA':
            compo[r[0]].append((r[3], r[4], r[5]))

    registry = []
    with open(args.registry, encoding='utf-8', newline='') as f:
        for row in csv.DictReader(f):
            registry.append(row)

    # index the registry by brand tokens
    by_brand = defaultdict(list)
    for r in registry:
        r['_brand'] = brand_tokens(r['nom'])
        r['_subs'] = substances_registry(r['dci'])
        r['_str'] = strengths_registry(r['forme']) or strengths_registry(r['nom'])
        r['_form'] = form_class(r['forme'])
        r['_pack'] = pack_registry(r['forme'])
        if r['_brand']:
            by_brand[r['_brand']].append(r)

    stats = Counter()
    matches = defaultdict(set)      # cip13 -> set of registry row n
    detail = {}
    for r in cip:
        cis_id, label, presentation_status, ean = r[0], r[2], r[3], r[6].strip()
        c = cis.get(cis_id)
        if not c:
            stats['no CIS line'] += 1
            continue
        if c[6].strip() != 'Commercialisée' or presentation_status.strip() != 'Présentation active':
            stats['not on sale'] += 1
            continue
        if not re.fullmatch(r'\d{13}', ean):
            stats['no CIP13'] += 1
            continue
        stats['presentations on sale'] += 1
        cands = by_brand.get(brand_tokens(c[1]))
        if not cands:
            stats['brand not in the registry'] += 1
            continue
        sa = compo.get(cis_id)
        if not sa:
            stats['no composition'] += 1
            continue
        f_subs = sorted({k for k in (substance_key(x[0]) for x in sa) if k})
        f_str = strengths_french([(x[1], x[2]) for x in sa])
        f_form = form_class(c[2] + ' ' + c[1].split(',')[-1])
        f_pack = pack_french(label, c[2])
        if f_str is None or f_form is None or f_pack is None:
            stats['French side not readable (strength, form or pack)'] += 1
            continue
        ok = [x for x in cands if x['_subs'] == f_subs and x['_str'] and close(x['_str'], f_str) and x['_form'] == f_form and x['_pack'] == f_pack]
        if len(ok) == 0:
            stats['brand known but substance / strength / form / pack differ'] += 1
        elif len(ok) > 1:
            stats['ambiguous (several registry lines)'] += 1
        else:
            matches[ean].add(ok[0]['n'])
            detail[ean] = (ok[0], c[1], label)
    # a code that points to two registry lines (two CIS with the same EAN is impossible; two lines identical) is dropped
    final = {ean: next(iter(ns)) for ean, ns in matches.items() if len(ns) == 1}
    # a registry line matched by several French boxes is fine (several packagings); a code is unique by construction
    stats['high-confidence matches'] = len(final)
    lines = {r['n']: r for r in registry}

    def q(text):
        return "'" + (text or '').replace("'", "''") + "'"

    rows = []
    for ean in sorted(final):
        r = lines[final[ean]]
        rows.append(f"  ({q(ean)}, {q(r['nom'])}, {q(r['dci'])}, {q(r['forme'])}, {q(detail[ean][1][:90])})")
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    header = f"""-- =============================================================================
-- Dawaï — barcodes_seed_bdpm.sql  (GENERATED by scripts/match_bdpm.py — do not edit by hand)
-- Source: BDPM (base-donnees-publique.medicaments.gouv.fr), matched against the national registry file
-- {Path(args.registry).name}. Only high-confidence matches (same brand, active substance(s), strength, form, pack size).
-- {len(rows)} codes. Paste in the SQL Editor AFTER 045_barcode_dictionary.sql. Safe to run twice (nothing is overwritten).
-- Each registry medicine is found by (name, active ingredient, form) as written in the registry; a line that matches
-- zero or several medicines of the database is skipped. An existing code (any state) is never touched.
-- =============================================================================
drop table if exists pg_temp.bdpm_seed;
create temp table bdpm_seed (code text, name text, dci text, form text, french text);
"""
    body = ''
    chunk = 500
    for i in range(0, len(rows), chunk):
        body += 'insert into bdpm_seed (code, name, dci, form, french) values\n' + ',\n'.join(rows[i:i + chunk]) + ';\n'
    footer = """
with found as (
  select s.code, s.french, m.id as medicine_id
  from bdpm_seed s
  join public.medicines m
    on private.plain(m.name) = private.plain(s.name)
   and private.plain(coalesce(m.dci, '')) = private.plain(s.dci)
   and private.plain(coalesce(m.form, '')) = private.plain(s.form)
  where m.verified
), unique_match as (
  select f.code, (array_agg(f.medicine_id))[1] as medicine_id, max(f.french) as french
  from found f group by f.code having count(distinct f.medicine_id) = 1
), inserted as (
  insert into private.barcode_codes (code, medicine_id, status, source, note)
  select u.code, u.medicine_id, 'official', 'bdpm', left('BDPM: ' || u.french, 300) from unique_match u
  where private.normalize_barcode(u.code) = u.code
  on conflict (code) do nothing
  returning code, medicine_id
), logged as (
  insert into private.barcode_log (code, action, medicine_id, details)
  select i.code, 'seed', i.medicine_id, '{"source":"bdpm"}'::jsonb from inserted i
  returning code
)
select
  (select count(*) from bdpm_seed) as codes_in_file,
  (select count(*) from unique_match) as medicine_found_once,
  (select count(*) from inserted) as codes_inserted,
  (select count(*) from bdpm_seed) - (select count(*) from unique_match) as skipped_no_or_several_medicines,
  (select count(*) from unique_match) - (select count(*) from inserted) as skipped_code_already_known;

drop table if exists pg_temp.bdpm_seed;
"""
    out.write_text(header + body + footer, encoding='utf-8')

    print('BDPM matching report')
    print('--------------------')
    for k in ['presentations on sale', 'not on sale', 'no CIS line', 'no CIP13', 'no composition',
              'brand not in the registry', 'French side not readable (strength, form or pack)',
              'brand known but substance / strength / form / pack differ', 'ambiguous (several registry lines)', 'high-confidence matches']:
        print(f'{stats[k]:7d}  {k}')
    print(f'registry lines: {len(registry)}; distinct registry lines reached: {len(set(final.values()))}')
    print(f'written: {out} ({len(rows)} codes)')
    print('-- 15 examples --')
    for ean in sorted(final)[:15]:
        r = lines[final[ean]]
        print(f"{ean}  FR: {detail[ean][1][:55]:55s} | MR: {r['nom']} / {r['forme']}")


if __name__ == '__main__':
    sys.exit(main())
