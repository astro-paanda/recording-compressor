#!/usr/bin/env python3
"""Checks the app's XAML for mistakes WPF only reports at runtime: duplicate resource keys,
StaticResource used before (or without) its definition, and x:Name used twice."""
import re, sys, xml.etree.ElementTree as ET
src = open(sys.argv[1], encoding='utf-8-sig').read()
xaml = re.search(r"\[xml\]\$xaml = @'\n(.*?)\n'@", src, re.S).group(1)
X = '{http://schemas.microsoft.com/winfx/2006/xaml}'
root = ET.fromstring(xaml)
errors, names = [], {}
def walk(el, scopes, in_template=False):
    # a Resources element opens a dictionary whose keys must be unique; later siblings can use its keys
    if el.tag.endswith('.Resources'):
        keys = set(); scopes.append(keys)
        for child in el:
            k = child.get(X + 'Key')
            if k is None and child.tag.endswith('Style') and child.get('TargetType'): k = '{type}' + child.get('TargetType')
            if k in keys: errors.append(f'duplicate resource key "{k}"')
            walk(child, list(scopes), in_template)
            if k: keys.add(k)
        return
    tmpl = in_template or el.tag.endswith('Template')
    for attr, val in el.attrib.items():
        for m in re.finditer(r'\{StaticResource ([^}{]+)\}', val):
            key = m.group(1).strip()
            if not any(key in sc for sc in scopes): errors.append(f'StaticResource "{key}" used before it is defined')
        if attr == X + 'Name' and not tmpl:
            if val in names: errors.append(f'x:Name "{val}" used twice')
            names[val] = 1
    scopes = list(scopes)
    for child in el: walk(child, scopes, tmpl)
walk(root, [set()])
# every name the script looks up must exist
for n in re.findall(r"'([A-Za-z0-9]+)'", re.search(r"foreach \(\$n in (.*?)\) \{", src, re.S).group(1)):
    if n not in names: errors.append(f'script looks up "{n}" but the XAML has no such x:Name')
if errors:
    print('\n'.join(sorted(set(errors)))); sys.exit(1)
print(f'XAML check passed ({len(names)} named elements)')
