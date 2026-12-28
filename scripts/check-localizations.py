import re
from pathlib import Path
import json
def load(file):
    rows=re.findall(r'^("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");$',file.read_text(),re.M)
    d=dict((json.loads(k),json.loads(v)) for k,v in rows)
    assert len(rows)==len(d) and all(d.values()),file
    return d
en,ru=(load(Path(f'Resources/{x}.lproj/Localizable.strings')) for x in ('en','ru'))
assert set(en)==set(ru)
for k in en: assert re.findall(r'%[@d]',en[k])==re.findall(r'%[@d]',ru[k]),k
for f in Path('Sources/WakeGlass').glob('*.swift'):
    for k in re.findall(r'(?:L|T|fmt|notify)\("([a-z][a-z.]+)"',f.read_text()):
        assert k in en or k in ['section.','rule.','shortcut.','icon.','origin.','stats.bin.'],(f,k)
print(f'{len(en)} matching English and Russian keys')
