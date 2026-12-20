#!/usr/bin/env python3
"""Dawaï — national medicine registry PDF (REPERTOIRE NATIONAL DES MEDICAMENTS ENREGISTRES) → CSV.

Usage:  python3 scripts/parse_registry.py <registry.pdf> <out.csv>
Needs:  pdfinfo (Ubuntu: package poppler-utils, installed by default). No Python package.
        About 2 to 3 minutes for 87 pages.

The PDF is exported from Excel with tags: every cell is stored whole. They are read as they are, so
text that overflows a column on the page is neither cut nor mixed with the next column.
If a new edition has no tags, use parse_registry_positions.py instead (less exact).

The a_verifier column says why a row needs a human: missing cell, unreadable number, price that does
not follow from the price in foreign currency, same medicine listed twice with different data.
"""
import collections
import csv
import re
import statistics
import subprocess
import sys
import unicodedata

COLUMNS = ['n', 'nom', 'dci', 'forme', 'prix_devise', 'devise', 'titulaire', 'source',
           'pght', 'camec', 'prix_grossiste', 'prix_public_mru']
NUMBERS = ['prix_devise', 'pght', 'camec', 'prix_grossiste', 'prix_public_mru']


def table_rows(struct_text):
    """Rows of the tagged tables: a list of cells (text) per TR."""
    rows = []
    for line in struct_text.splitlines():
        s = line.strip()
        if s == 'TR' or s.startswith('TR '):
            rows.append([])
        elif re.match(r'T[DH]( |$)', s) and rows:
            rows[-1].append([])
        elif len(s) > 1 and s[0] == '"' and s[-1] == '"' and rows and rows[-1]:
            rows[-1][-1].append(s[1:-1])
    return [[' '.join(' '.join(cell).split()) for cell in row] for row in rows]


def number(text):
    t = text.replace(' ', '').replace('\u202f', '').replace(',', '.')
    return float(t) if re.fullmatch(r'\d+(\.\d+)?', t) else None


def clean(text):
    t = unicodedata.normalize('NFD', text.lower())
    return ' '.join(''.join(c for c in t if not unicodedata.combining(c)).split())


def main(pdf, out):
    struct = subprocess.run(['pdfinfo', '-struct-text', pdf], capture_output=True, text=True, check=True).stdout
    rows, problems = [], []
    for cells in table_rows(struct):
        if not cells or not re.fullmatch(r'\d+', cells[0]):
            continue  # titles and headers
        if len(cells) != len(COLUMNS):
            problems.append(f'row {cells[0]}: {len(cells)} cells instead of {len(COLUMNS)}')
            continue
        row = dict(zip(COLUMNS, cells))
        notes = [f'{c} vide' for c in COLUMNS if not row[c]]
        for c in NUMBERS:
            value = number(row[c])
            if value is None and row[c]:
                notes.append(f'{c} illisible « {row[c]} »')
            row[c] = '' if value is None else f'{value:.4f}'.rstrip('0').rstrip('.')
            row['_' + c] = value
        if re.fullmatch(r'hors\s*monopole', clean(row['source'])):
            row['source'] = 'Hors monopole'
        elif clean(row['source']) == 'monopole':
            row['source'] = 'Monopole'
        else:
            notes.append(f"source inconnue « {row['source']} »")
        row['_notes'] = notes
        rows.append(row)
    if not rows:
        sys.exit('No table found: this PDF has no tags. Use parse_registry_positions.py.')

    # Exchange rate of the edition = the median of pght / foreign price, per currency.
    rates = collections.defaultdict(list)
    for r in rows:
        if r['_prix_devise'] and r['_pght']:
            rates[r['devise']].append(r['_pght'] / r['_prix_devise'])
    rates = {c: statistics.median(v) for c, v in rates.items()}
    for r in rows:
        if r['_prix_devise'] and r['_pght']:
            expected = r['_prix_devise'] * rates[r['devise']]
            if abs(expected - r['_pght']) > max(0.02 * expected, 1):
                r['_notes'].append(f"pght {r['pght']} incohérent avec {r['prix_devise']} {r['devise']}")
        if r['_prix_grossiste'] and r['_prix_public_mru'] and not (
                1.1 * r['_prix_grossiste'] - 1 < r['_prix_public_mru'] < 1.35 * r['_prix_grossiste'] + 1):
            r['_notes'].append('marge pharmacie inhabituelle')

    groups = collections.defaultdict(list)
    for r in rows:
        # The manufacturer counts: many generics have the same name from several laboratories.
        groups[clean(r['nom']), clean(r['forme']), clean(re.sub(r'[^\w]+', ' ', r['titulaire'])).strip()].append(r)
    for same in groups.values():
        if len({(clean(r['dci']), r['prix_public_mru'], clean(r['source'])) for r in same}) > 1:
            for r in same:
                r['_notes'].append('même nom, forme et titulaire que la ligne ' + ', '.join(o['n'] for o in same if o is not r))

    with open(out, 'w', newline='', encoding='utf-8') as f:
        w = csv.writer(f)
        w.writerow(COLUMNS + ['a_verifier'])
        for r in rows:
            w.writerow([r[c] for c in COLUMNS] + [' ; '.join(r['_notes'])])

    ns = [int(r['n']) for r in rows]
    print(f'{len(rows)} rows (n° {min(ns)} to {max(ns)}), {sum(bool(r["_notes"]) for r in rows)} to check')
    print('numbers missing:', sorted(set(range(min(ns), max(ns) + 1)) - set(ns)) or 'none',
          '| numbers repeated:', [n for n, c in collections.Counter(ns).items() if c > 1] or 'none')
    print('rates:', {c: round(v, 2) for c, v in rates.items()})
    for r in rows:
        if r['_notes']:
            print(' ', r['n'], r['nom'], '|', r['forme'], '|', ' ; '.join(r['_notes']))
    for p in problems:
        print('PROBLEM', p)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
