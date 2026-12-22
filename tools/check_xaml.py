#!/usr/bin/env python3
"""Checks the app's XAML for mistakes WPF only reports at runtime (duplicate keys, resources used before or without their
definition, repeated names, names the script looks up that don't exist), and that the look stays in one place: outside the
style block nothing may write its own color, text size, corner or icon font."""
import re, sys, xml.etree.ElementTree as ET
src = open(sys.argv[1], encoding='utf-8-sig').read()
X = '{http://schemas.microsoft.com/winfx/2006/xaml}'; P = '{http://schemas.microsoft.com/winfx/2006/xaml/presentation}'
block = lambda n: re.search(r"\[xml\]\$" + n + r" = @'\n(.*?)\n'@", src, re.S).group(1)
errors, keys, names = [], set(), {}
def refs(el, own):
    for v in list(el.attrib.values()):
        for k in re.findall(r'\{(?:Static|Dynamic)Resource ([^}{]+)\}', v):
            if k.strip() not in keys: errors.append(f'{own}: resource "{k}" used before it is defined')
    for c in el: refs(c, own)
for child in ET.fromstring(block('styleXaml')):
    refs(child, 'style'); k = child.get(X + 'Key') or '{type}' + str(child.get('TargetType'))
    if k in keys: errors.append(f'duplicate resource key "{k}"')
    keys.add(k)
def walk(el, own, tmpl):
    tmpl = tmpl or el.tag.endswith('Template')
    n = el.get(X + 'Name')
    if n and not tmpl:
        if n in names: errors.append(f'x:Name "{n}" used twice')
        names[n] = 1
    for c in el: walk(c, own, tmpl)
for b in ('xaml', 'dlgXaml'):
    t = block(b); root = ET.fromstring(t); refs(root, b); walk(root, b, False)
    for bad, what in ((r'"#[0-9A-Fa-f]{6,8}"', 'a color'), (r'FontSize="[\d.]+"', 'a text size'), (r'CornerRadius="[\d.,]+"', 'a corner'), (r'FontFamily="[^{]', 'a font')):
        for m in re.findall(bad, t): errors.append(f'{b}: writes {what} of its own: {m}')
code = re.sub(r"\[xml\]\$\w+ = @'\n.*?\n'@", '', src, flags=re.S)
for m in re.findall(r"'#[0-9A-Fa-f]{6,8}'", code): errors.append(f'script: writes a color of its own: {m}')
for n in re.findall(r"'([A-Za-z0-9]+)'", re.search(r"foreach \(\$n in (.*?)\) \{", src, re.S).group(1)):
    if n not in names: errors.append(f'script looks up "{n}" but the XAML has no such x:Name')
if errors: print('\n'.join(sorted(set(errors)))); sys.exit(1)
print(f'XAML check passed ({len(keys)} shared values and styles, {len(names)} named elements, no one-off colors, sizes, corners or fonts)')
