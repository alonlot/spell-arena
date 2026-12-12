import json
import sys
d = sys.argv[1]
a = json.load(open(d + '/js.json')); b = json.load(open(d + '/gd.json'))
bad = 0
if len(a) != len(b):
    print('the GDScript side returned %d items for %d inputs' % (len(b), len(a)))
    sys.exit(1)
def cmp(x, y, p):
    global bad
    if isinstance(x, dict) and isinstance(y, dict):
        for k in set(x) | set(y):
            if k in ('incantation',): continue
            if k not in x or k not in y:
                if bad < 15: print('key', p, k, x.get(k), y.get(k))
                bad += 1; continue
            cmp(x[k], y[k], p + '.' + k)
    elif isinstance(x, list) and isinstance(y, list):
        if len(x) != len(y):
            if bad < 15: print('len', p, len(x), len(y))
            bad += 1; return
        for i, (u, v) in enumerate(zip(x, y)): cmp(u, v, p + '[%d]' % i)
    elif isinstance(x, (int, float)) and isinstance(y, (int, float)) and not isinstance(x, bool):
        if abs(x - y) > 1e-6 * max(1, abs(x)):
            if bad < 15: print('num', p, x, y)
            bad += 1
    elif x != y:
        if bad < 15: print('val', p, repr(x), repr(y))
        bad += 1
for i, (x, y) in enumerate(zip(a, b)): cmp(x, y, str(i))
print('items', len(a), 'mismatches', bad)
sys.exit(1 if bad else 0)
