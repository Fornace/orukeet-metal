import json, re, sys, unicodedata, itertools
def norm(t):
    t = unicodedata.normalize('NFC', t).lower(); t = re.sub(r"[^\w'\s]", ' ', t); t = t.replace("'", "' ")
    return t.split()
def ed(r, h):
    d = list(range(len(h) + 1))
    for i, a in enumerate(r, 1):
        p, d[0] = d[0], i
        for j, b in enumerate(h, 1):
            p, d[j] = d[j], min(d[j] + 1, d[j-1] + 1, p + (a != b))
    return d[-1]
T = {f.split('/')[-1].replace('.json','').replace('long_',''): norm(json.load(open(f))['text']) for f in sys.argv[1:]}
names = list(T); print('words:', {n: len(T[n]) for n in names})
print(f"{'':12s}" + ''.join(f"{n:>12s}" for n in names))
for a in names: print(f"{a:12s}" + ''.join(f"{100*ed(T[a],T[b])/len(T[a]):11.1f}%" for b in names))
