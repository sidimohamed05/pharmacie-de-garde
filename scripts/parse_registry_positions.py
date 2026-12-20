#!/usr/bin/env python3
"""Dawaï — convert the Mauritanian national medicine registry PDF
(REPERTOIRE NATIONAL DES MEDICAMENTS ENREGISTRES) into a CSV.

FALLBACK, only for a PDF without tags (see parse_registry.py, which is exact): this one guesses
the columns from x-positions, and text that overflows a cell ends up in the next column.

Usage:  python3 parse_registry_positions.py <registry.pdf> <out.csv>
Needs:  pip install pdfplumber

Tested on the March 2026 edition (87 pages, 2811 rows). Column x-positions
(STARTS / BINS) come from that edition's layout: if a new edition changes the
layout, check them first (print the first runs of page 2). Rows whose text
overflowed a cell are flagged in the a_verifier column; prices are checked
against PGHT (price in foreign currency x rate).
"""
import pdfplumber, re, csv, sys
PDF, OUT = sys.argv[1], sys.argv[2]
STARTS=[161.2,235.1,376.1,448.3,492.2,546.1,593.1,647.0]
BINS=[('num_name',0,161),('dci',161,235),('form',235,300),('price',300,376),('holder',376,448),('source',448,492),('pght',492,546),('camec',546,593),('gros',593,647),('pharm',647,9999)]
def binof(x):
    for n,a,b in BINS:
        if a-0.5<=x<b-0.5: return n
def runs(page):
    out=[];cur=None
    for c in page.chars:
        if c['top']<145 and page.page_number==2: continue
        split = any(abs(c['x0']-s)<0.4 for s in STARTS)
        if cur and not split and abs(c['top']-cur['top'])<2 and -1<c['x0']-cur['x1']<6:
            cur['t']+=c['text']; cur['x1']=c['x1']
        else:
            if cur: out.append(cur)
            cur={'t':c['text'],'x0':c['x0'],'x1':c['x1'],'top':c['top']}
    if cur: out.append(cur)
    return out
rows=[];cur=None;expected=1
for p in pdfplumber.open(PDF).pages:
    rs=sorted(runs(p),key=lambda r:(round(r['top']),r['x0']))
    for r in rs:
        t=r['t']
        if 'REPERTOIRE NATIONAL' in t: continue
        b=binof(r['x0'])
        m=re.match(r'^(\d+)(.*)$',t) if b=='num_name' else None
        if m and r['x0']<80 and int(m.group(1)) in (expected,expected+1):
            if int(m.group(1))==expected+1: expected+=1  # skipped number (e.g. 1034)
            cur={k:'' for k,_,_ in BINS}; cur['n']=int(m.group(1)); cur['num_name']=m.group(2); rows.append(cur); expected=cur['n']+1
            continue
        if cur is None: continue
        cur[b]=(cur[b]+' '+t).strip() if cur[b] else t
RATE={'EUR':46.7,'USD':39.67}
out=[];bad=[]
for r in rows:
    name=r['num_name'].strip()
    form=r['form']; price=r['price']; holder=r['holder']; src=r['source']
    # source may be glued to pght / holder may contain source
    allright=' '.join([holder,src,r['pght'],r['camec'],r['gros'],r['pharm']])
    nums=[r['pght'],r['camec'],r['gros'],r['pharm']]
    m=re.search(r'(H\w*\s*[Mm]onopole|ors\s*monopole|Monopole)',holder+' '+src)
    source='Monopole' if m and not re.search(r'H|ors',m.group(1)) else ('Hors monopole' if m else src)
    holder=re.sub(r'\s*(H\w*\s*[Mm]onopole|ors\s*monopole|Monopole).*$','',holder).strip()
    # pght may be stuck in source
    ms=re.search(r'([\d.]+)\s*$',src)
    if (not r['pght']) and ms: nums[0]=ms.group(1)
    # price & currency: may sit in form or price bins
    blob=(form+' '+price).strip()
    mc=re.search(r'^(.*?)([\d.]*)\s*(EUR|USD)\s*$',blob)
    try: pght=float(nums[0])
    except: pght=None
    cur_=dv=None; form_clean=blob
    if mc:
        cur_=mc.group(3); head=mc.group(1)+mc.group(2)
        # choose split so price*rate ~ pght
        best=None
        digits=re.search(r'([\d.]+)$',head)
        if digits:
            d=digits.group(1)
            for i in range(len(d)):
                cand=d[i:]
                try: v=float(cand)
                except: continue
                if cand.startswith('0') and len(cand)>1 and cand[1]!='.': continue
                err=abs(v*RATE[cur_]-pght)/max(pght,1) if pght else 0
                if best is None or err<best[0]: best=(err,i,v)
            if best:
                dv=best[2]; form_clean=(head[:len(head)-len(d)]+d[:best[1]]).strip()
    rec=dict(n=r['n'],nom=name,dci=r['dci'],forme=form_clean,prix_devise=dv,devise=cur_,titulaire=holder,source=source,
             pght=nums[0],camec=nums[1],prix_grossiste=nums[2],prix_public_mru=nums[3])
    extra=[]
    for k in ['pght','camec','prix_grossiste','prix_public_mru']:
        m=re.match(r'^\s*([\d.]+)\s*(.*)$',rec[k] or '')
        if m:
            rec[k]=m.group(1)
            if m.group(2): extra.append(m.group(2))
        else:
            m=re.match(r'^(.*?)\s*([\d.]+)\s*$',rec[k] or '')
            if m: extra.append(m.group(1)); rec[k]=m.group(2)
    rec['a_verifier']='oui: texte coupé « '+' '.join(extra)+' »' if extra else ''
    try: float(rec['prix_public_mru'])
    except: bad.append(rec)
    out.append(rec)
with open(OUT,'w',newline='',encoding='utf-8') as f:
    w=csv.DictWriter(f,fieldnames=list(out[0].keys())); w.writeheader(); w.writerows(out)
print('rows',len(out),'bad',len(bad))
for b in bad[:5]: print(b)
