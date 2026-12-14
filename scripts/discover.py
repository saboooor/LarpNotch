#!/usr/bin/env python3
"""Inspect arm64e hosts and linked images, preferring extracted files."""
import argparse
from pathlib import Path
import re
import subprocess as sp

root = Path(__file__).resolve().parents[1]
cache, reports = root / 'cache', root / 'reports'
reports.mkdir(exist_ok=True)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--all-extracted', action='store_true', help='also scan unlinked private frameworks under cache')
args = parser.parse_args()
pattern = re.compile(
    r'centerHUD|inertPill|obstructionFrame|resting(Frame|CornerRadius)|aperture|dynamic.?island|live.?activit|jindo|notch|cutout|sensorhousing|'
    r'obstruction(size|topmargin)|auxiliarytop|safeareainsets|MGGetBoolAnswer|'
    r'(?<![a-z])OLED|isOLED|hasOLED|supportsOLED|feature_enabled_impl|ControlCenterFeatures?Enabled|'
    r'(compact|resting|pill).{0,45}(frame|size|bounds|radius|metrics|CGRect|CGSize)|'
    r'(frame|size|bounds|radius|metrics).{0,25}(compact|resting|pill)', re.I)
arch = ['-arch', 'arm64e']

def run(*cmd, data=None):
    return sp.check_output(cmd, input=data, text=True, errors='replace')

def scan(path, local, out):
    print('\n#', path, file=out)
    commands = [['dyld_info', *arch, '-exports', '-imports', '-section', '__TEXT', '__cstring',
                 '-section', '__DATA', '__objc_selrefs', '-section', '__DATA_CONST', '__objc_selrefs']]
    if local:
        commands = [['nm', *arch], ['strings', *arch], ['dyld_info', *arch, '-objc'],
                    ['dyld_info', *arch, '-section', '__DATA', '__objc_selrefs',
                     '-section', '__DATA_CONST', '__objc_selrefs']]
    for cmd in commands:
        raw = run(*cmd, str(path))
        if cmd[0] == 'nm' or '-exports' in cmd:
            raw = run('xcrun', 'swift-demangle', '--compact', data=raw)
        matches = [line.strip() for line in raw.splitlines() if pattern.search(line)]
        if matches:
            print('##', *cmd, file=out)
            print(*matches, sep='\n', file=out)

images = set()
with (reports / 'hosts.txt').open('w') as hosts:
    for name in ('ControlCenter', 'NotificationCenter', 'SystemUIServer', 'MenuBarAgent'):
        path = Path(f'/System/Library/CoreServices/{name}.app/Contents/MacOS/{name}')
        if not path.exists() and name == 'MenuBarAgent':
            continue
        links = run('otool', *arch, '-L', str(path))
        (reports / (name + '.links')).write_text(links)
        for line in links.splitlines()[1:]:
            image = line.strip().split(' (compatibility')[0]
            if '/PrivateFrameworks/' in image or '/ActivityKit.framework/' in image:
                images.add(image)
        scan(path, True, hosts)
if args.all_extracted:
    private = cache / 'System/Library/PrivateFrameworks'
    if not private.exists():
        parser.error('No extracted private frameworks')
    for bundle in private.rglob('*.framework'):
        for binary in [bundle / bundle.stem, *(bundle / 'Versions').glob('*/' + bundle.stem)]:
            if binary.is_file() and not binary.is_symlink() and 'Current' not in binary.parts:
                images.add('/' + str(binary.relative_to(cache)))
failures = []
with (reports / 'frameworks.txt').open('w') as output:
    for image in sorted(images):
        extracted = cache / image.lstrip('/')
        path = extracted if extracted.is_file() else Path(image)
        try:
            scan(path, path.is_file(), output)
        except sp.CalledProcessError as err:
            failures.append(image)
            print('ERROR', err, file=output)
print(len(images), 'images scanned,', len(failures), 'failures')
if failures:
    raise SystemExit('\n'.join(failures))
