# Разбирает запись Engine/profile.c: python3 profile.py <файл без расширения> [файл игры .exe]
import bisect, collections, struct, sys
stem = sys.argv[1]
data = open(stem + '.bin', 'rb').read()
places = struct.unpack(f'<{len(data) // 8}Q', data)
modules, patches = [], []
for line in open(stem + '.txt', errors='replace'):
    kind, a, b, *rest = line.rstrip('\n').split(' ', 3)
    if kind == 'module': modules.append((int(a, 16), int(b, 16), rest[0].split('\\')[-1]))
    else: patches.append((int(b, 16), int(a, 16)))
patches.sort(); starts = [p[0] for p in patches]
where, hot = collections.Counter(), collections.defaultdict(collections.Counter)
for at in places:
    name = next((n for base, size, n in modules if base <= at < base + size), None)
    spot = at
    if not name and patches and starts[0] <= at < starts[-1] + 4096:
        origin = patches[bisect.bisect_right(starts, at) - 1][1]
        name, spot = 'перевод x87: ' + next((n for base, size, n in modules if base <= origin < base + size), '?'), origin
    if not name: name = 'Mac-часть' if at > 0xffffffff else 'прочее'
    where[name] += 1; hot[name][spot] += 1
total = len(places) or 1
print('замеров', len(places))
for name, count in where.most_common(14): print(f'{count * 100 / total:5.1f}%  {name}')
for name, _ in where.most_common(4):
    print(f'\n{name}:')
    for spot, count in hot[name].most_common(12): print(f'  {spot:#x} {count * 100 / total:.2f}%')
