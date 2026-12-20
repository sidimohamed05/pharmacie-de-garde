# Messy stock files (v2.8a)

Rebuild: `python3 supabase/tests/fixtures/make_fixtures.py`. Prices, stocks and `611999…` barcodes are invented.

> Importing them changes the stock of the pharmacy you are signed in to: press **Undo** afterwards.
> New medicines and barcodes stay private to that pharmacy, but citizens see what it has in stock.

Expected with the initial catalog (003), nothing else having changed names or barcodes:

| File | Difficulties | Expected |
|---|---|---|
| `1_excel_titres_ligne5.xlsx` | 2 sheets, titles above, header on line 5, barcode as a number and as `6.119…E12`, rounded barcode `6,12E+12`, "Stock min" next to the stock, families, total | Sheet "Etat stock", header line 5, Désignation / Qté en stock / Code EAN. 11 lines: 4 confirmed, 4 suggestions (CLAMOXYL 500, AUGMENTAN, DOLIPRANE B/100 HOP, SPASFON), 2 new (FLAGYL 250MG: the catalog only has 500 mg; TESTOVITE), 1 error (VENTOLINE: no quantity). 4 lines ignored |
| `2_csv_point_virgule.csv` | `;`, Windows-1252, header on line 3 and repeated, CIP 7 digits, `1 250`, `14,00`, stock `-2`, `;` inside quotes | 9 lines: 5 confirmed (both AMLOR lines, added together: 35; KARDEGIC; LASILIX at 0; MOPRAL), 2 suggestions (GLUCOPHAGE 850, SMECTA ORANGE), 2 errors (`douze`, no name). 1 line ignored |
| `3_word_tableau.docx` | 2 tables (one per page), merged title cell, texts cut in pieces, Arabic digits `٢٠` | One table, header line 2. 6 lines: 5 confirmed, 1 suggestion (SRO) |
| `4_csv_sans_titres.csv` | no header, line numbers in the first column | Columns found from their content. 5 lines confirmed |
| `5_excel_arabe.xlsx` | Arabic titles, quantity first, Arabic digits | Header line 2. 3 lines: 2 confirmed, 1 new |
