# Builds Saber's offline dictionary from the WordNet database files.
#   python build_dictionary.py <wordnet dict folder> <output .gz>
# Each line is  word \t part of speech \t definition \t definition ...
#          or   word \t = \t base form   for irregular forms (ran -> run).
import gzip, os, sys
src, out = sys.argv[1], sys.argv[2]
MAX_SENSES = 8
POS = {'noun': 'n', 'verb': 'v', 'adj': 'a', 'adv': 'r'}
def rows(name):
    with open(os.path.join(src, name), encoding='utf-8', errors='replace') as f:
        for line in f:
            if not line.startswith(' '):
                yield line.rstrip('\n')
entries = []
for name, pos in POS.items():
    gloss = {}
    for line in rows('data.' + name):
        head, _, text = line.partition(' | ')
        gloss[head[:8]] = ' '.join(text.split())
    for line in rows('index.' + name):
        f = line.split()
        count = int(f[2]); pointers = int(f[3])
        tagged = int(f[5 + pointers])
        offsets = f[6 + pointers:][:count]
        word = f[0].replace('_', ' ').lower()
        entries.append((word, -tagged, pos, [gloss[o] for o in offsets[:MAX_SENSES]]))
    for line in rows(name + '.exc'):
        f = line.split()
        for base in f[1:]:
            if base != f[0]:
                entries.append((f[0].replace('_', ' '), 99, '=', [base.replace('_', ' ')]))
# sorted by bytes, so that the app can use a binary search
entries.sort(key=lambda e: (e[0].encode(), e[1], e[2]))
seen, lines = set(), []
for word, _, pos, texts in entries:
    line = '\t'.join([word, pos, *texts])
    if line not in seen:
        seen.add(line); lines.append(line)
data = ('\n'.join(lines) + '\n').encode()
with open(out, 'wb') as raw, gzip.GzipFile(filename='', fileobj=raw, mode='wb', compresslevel=9, mtime=0) as f:
    f.write(data)
print(len(lines), 'lines', len(data) // 1024, 'KB ->', os.path.getsize(out) // 1024, 'KB')
