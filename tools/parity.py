import json, sys
a = json.load(open(sys.argv[1])); b = json.load(open(sys.argv[2]))
same_text = same_words = 0; diffs = []; maxdt = 0
for x, y in zip(a['clips'], b['clips']):
    assert x['clip'] == y['clip']
    same_text += x['text'] == y['text']
    same_words += x['words'] == y['words']
    if x['text'] != y['text'] or x['words'] != y['words']:
        diffs.append((x['clip'].split('/')[-1], x['text'], y['text'],
                      [(p, q) for p, q in zip(x['words'], y['words']) if p != q][:4]))
    if len(x['words']) == len(y['words']):
        for p, q in zip(x['words'], y['words']):
            maxdt = max(maxdt, abs(p[1]-q[1]), abs(p[2]-q[2]))
n = len(a['clips'])
print(f"{sys.argv[1]} vs {sys.argv[2]}: text identical {same_text}/{n}, words+times identical {same_words}/{n}, max word-time diff {maxdt} ms")
for d in diffs: print(' ', d)
