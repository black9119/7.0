import re, sys

def del_method(path, names):
    src = open(path, encoding='utf-8').read()
    lines = src.split('\n')
    removed = []
    for name in names:
        pat = re.compile(r'^  (?:Future<[^>]*>|void|bool|int|String\??|double|Widget|Color|static [A-Za-z<>]+)[^\n{]*\b' + re.escape(name) + r'\(')
        start = None
        for i, l in enumerate(lines):
            if pat.match(l):
                start = i
                break
        if start is None:
            print('MISS', name); continue
        # include preceding doc comment lines
        s = start
        while s > 0 and (lines[s-1].strip().startswith('///') or lines[s-1].strip().startswith('//')):
            s -= 1
        depth = 0
        end = None
        for i in range(start, len(lines)):
            depth += lines[i].count('{') - lines[i].count('}')
            if depth == 0 and lines[i].strip() == '}':
                end = i
                break
        if end is None:
            print('NOMATCH_BRACE', name); continue
        # also drop one following blank line
        if end + 1 < len(lines) and lines[end+1].strip() == '':
            end += 1
        removed.append((s, end, name))
        del lines[s:end+1]
    open(path, 'w', encoding='utf-8').write('\n'.join(lines))
    for s, e, n in removed:
        print('REMOVED', n, s, e)

if __name__ == '__main__':
    del_method(sys.argv[1], sys.argv[2:])
