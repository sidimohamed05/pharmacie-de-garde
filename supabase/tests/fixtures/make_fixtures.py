#!/usr/bin/env python3
"""Messy stock files for the smart import (v2.8a). Standard library only.

    python3 supabase/tests/fixtures/make_fixtures.py

The expected results are in README.md. The 611999… barcodes are invented.
"""
import zipfile
from pathlib import Path
from xml.sax.saxutils import escape

HERE = Path(__file__).parent
XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
PKG = 'http://schemas.openxmlformats.org/package/2006'


def ean(n):
    body = f'611999{n:06d}'
    total = sum(int(d) * (3 if i % 2 else 1) for i, d in enumerate(body))
    return body + str((10 - total % 10) % 10)


def write_zip(name, files):
    with zipfile.ZipFile(HERE / name, 'w', zipfile.ZIP_DEFLATED) as z:
        for path, text in files.items():
            # Fixed date: the same content always gives the same file.
            z.writestr(zipfile.ZipInfo(path, (2026, 1, 1, 0, 0, 0)), text, zipfile.ZIP_DEFLATED)


def xlsx(name, sheets):
    """sheets: [(title, {line: [cells]})]. int/float = number, Raw = number written as given."""
    def cell(ref, v):
        if v is None or v == '':
            return ''
        if isinstance(v, (int, float, Raw)):
            return f'<c r="{ref}"><v>{v}</v></c>'
        return f'<c r="{ref}" t="inlineStr"><is><t xml:space="preserve">{escape(v)}</t></is></c>'

    def sheet(lines):
        rows = ''.join(
            f'<row r="{n}">{"".join(cell(f"{chr(65 + i)}{n}", v) for i, v in enumerate(cells))}</row>'
            for n, cells in sorted(lines.items()))
        return f'{XML}<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>{rows}</sheetData></worksheet>'

    n = range(1, len(sheets) + 1)
    files = {
        '[Content_Types].xml': f'{XML}<Types xmlns="{PKG}/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        + ''.join(f'<Override PartName="/xl/worksheets/sheet{i}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>' for i in n) + '</Types>',
        '_rels/.rels': f'{XML}<Relationships xmlns="{PKG}/relationships"><Relationship Id="rId1" Type="{REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>',
        'xl/workbook.xml': f'{XML}<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="{REL}"><sheets>'
        + ''.join(f'<sheet name="{escape(t)}" sheetId="{i}" r:id="rId{i}"/>' for i, (t, _) in zip(n, sheets)) + '</sheets></workbook>',
        'xl/_rels/workbook.xml.rels': f'{XML}<Relationships xmlns="{PKG}/relationships">'
        + ''.join(f'<Relationship Id="rId{i}" Type="{REL}/worksheet" Target="worksheets/sheet{i}.xml"/>' for i in n) + '</Relationships>',
    }
    for i, (_, lines) in zip(n, sheets):
        files[f'xl/worksheets/sheet{i}.xml'] = sheet(lines)
    write_zip(name, files)


class Raw(str):
    """A number exactly as Excel writes it in the file."""


def docx(name, blocks):
    """blocks: str = paragraph, list = table of rows; a cell (text, span) covers several columns."""
    def par(t):
        # Word cuts a text into several runs when it is edited.
        cut = len(t) // 2
        return ''.join(['<w:p>', *(f'<w:r><w:t xml:space="preserve">{escape(x)}</w:t></w:r>' for x in (t[:cut], t[cut:])), '</w:p>'])

    def tc(c):
        text, span = c if isinstance(c, tuple) else (c, 1)
        return f'<w:tc><w:tcPr><w:gridSpan w:val="{span}"/></w:tcPr>{par(text)}</w:tc>'

    body = ''.join(par(b) if isinstance(b, str) else '<w:tbl>' + ''.join(f'<w:tr>{"".join(map(tc, r))}</w:tr>' for r in b) + '</w:tbl>' for b in blocks)
    write_zip(name, {
        '[Content_Types].xml': f'{XML}<Types xmlns="{PKG}/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
        '_rels/.rels': f'{XML}<Relationships xmlns="{PKG}/relationships"><Relationship Id="rId1" Type="{REL}/officeDocument" Target="word/document.xml"/></Relationships>',
        'word/document.xml': f'{XML}<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>{body}</w:body></w:document>',
    })


# 1. Excel exported by a pharmacy software: titles above, header on line 5, families, total, other sheets.
xlsx('1_excel_titres_ligne5.xlsx', [
    ('Fournisseurs', {1: ['Fournisseur', 'Téléphone'], 2: ['Grossiste A', '22 00 00 01'], 3: ['Grossiste B', '22 00 00 02']}),
    ('Etat stock', {
        1: ['PHARMACIE EXEMPLE — NOUAKCHOTT'],
        2: ['État du stock des produits au 31/12/2025'],
        5: ['N°', 'Code EAN', 'Désignation', 'Labo', 'PPV', 'Stock min', 'Qté en stock'],
        6: ['ANTALGIQUES'],
        7: [1, int(ean(1)), 'DOLIPRANE 1000MG CP B/8', 'Sanofi', 95.5, 10, 42],
        8: [2, '', 'Doliprane 500 mg cpr bte 16', 'Sanofi', 60, 10, 18],
        9: [3, Raw(f'{ean(2)[0]}.{ean(2)[1:]}E12'), 'EFFERALGAN 500MG CP EFF B/16', 'UPSA', 70, 10, 7],
        10: ['ANTIBIOTIQUES'],
        11: [4, '', 'AUGMENTIN 1G/125MG CPR BT 16', 'GSK', 310, 5, 12],
        12: [5, '', 'CLAMOXYL 500', 'GSK', 120, 5, 0],
        13: [6, '', 'AUGMENTAN 1G/125MG CP', 'GSK', 310, 5, 3],
        14: [7, '6,12E+12', 'FLAGYL 250MG CP B/20', 'Sanofi', 80, 5, '9 btes'],
        15: ['DIVERS'],
        16: [8, '', 'DOLIPRANE 1000MG CP B/100 HOP', 'Sanofi', 800, 1, 2],
        17: [9, int(ean(3)), 'TESTOVITE FIXTURE 10MG GEL B/30', 'Demo', 150, 5, 25],
        18: [10, '', 'VENTOLINE 100MCG SPRAY 200 DOSES', 'GSK', 220, 5, ''],
        19: [11, '', 'SPASFON', 'Teva', 110, 5, 15],
        20: ['', '', 'TOTAL GENERAL', '', '', '', 133],
    }),
])

# 2. CSV with semicolons, Windows-1252, decimal commas, 7-digit CIP codes, negative stock.
(HERE / '2_csv_point_virgule.csv').write_bytes('\r\n'.join([
    'Liste des articles;;;;;',
    ';;;;;',
    'Code CIP;LIBELLÉ PRODUIT;Forme;Prix Vente;Stock;Date péremption',
    '3595583;AMLOR 5MG;GÉLULE;145,50;30;06/2027',
    ';GLUCOPHAGE 850;CP;98,00;1 250;01/2028',
    ';LASILIX 40MG;CPR;55,25;-2;03/2026',
    ';KARDEGIC 75MG;SACHET;80,00;14,00;11/2026',
    ';"SMECTA 3G ; ORANGE";SACH;90,00;22;',
    ';AMLOR 5 MG B/30;GEL;145,50;5;09/2027',
    ';CIFLOX 500MG;CP;210,00;douze;',
    ';;CP;10,00;4;',
    'Code CIP;LIBELLÉ PRODUIT;Forme;Prix Vente;Stock;Date péremption',
    ';MOPRAL 20MG;GEL;175,00;8;',
]).encode('cp1252'))

# 3. Word: a paragraph, then one table per page.
docx('3_word_tableau.docx', [
    'Inventaire du dépôt — fait à la main',
    [[('INVENTAIRE DÉCEMBRE', 3)],
     ['Médicament', 'Dosage', 'Nbre'],
     ['Coartem cp', '20/120 mg', '16'],
     ['Nurofen enf susp buv', '100MG/5ML', '6'],
     ['Imodium gél.', '2 mg', '11']],
    'Page 2',
    [['Médicament', 'Dosage', 'Nbre'],
     ['Primperan cp', '10mg', '٢٠'],
     ['Célestène sol. buv.', '0,05%', '3'],
     ['SRO', '', '50']],
])

# 4. No title line at all, commas, UTF-8; first column = line numbers.
(HERE / '4_csv_sans_titres.csv').write_text('\n'.join([
    f'1,{ean(4)},DIAMICRON LM 60MG CP B/30,11',
    '2,,TARDYFERON 80MG CP B/30,4',
    '3,,CLARITYNE 10MG CPR,19',
    f'4,{ean(5)},BACTRIM FORTE 800/160MG CP B/10,7',
    f'5,{ean(6)},ADVIL 400MG CP B/14,23',
]) + '\n', encoding='utf-8')

# 5. Arabic titles and digits.
xlsx('5_excel_arabe.xlsx', [('المخزون', {
    2: ['الكميّة', 'الصنف', 'الجرعة', 'السعر', 'تاريخ الصلاحية'],
    3: ['١٢', 'Aspégic poudre', '1000 mg', '90', '2027-01'],
    4: ['٣', 'Toplexil sirop', '0,33 mg/ml', '130', '2026-09'],
    5: ['٤٠', 'دواء تجريبي للاختبار', '5 mg', '20', '2027-05'],
})])
