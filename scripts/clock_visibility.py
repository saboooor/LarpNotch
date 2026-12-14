#!/usr/bin/env python3
"""Correlate Clock timer scene creation and visibility without modifying MenuBarAgent."""
import argparse
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--start', required=True, help='local time, YYYY-MM-DD HH:MM:SS')
start = parser.parse_args().start
predicate = '''(process == "MenuBarAgent" AND
  (eventMessage CONTAINS "TimerActivityAttributes" OR
   eventMessage CONTAINS "creating FBScene for Live Activity" OR
   eventMessage CONTAINS "Scene foreground changed" OR
   eventMessage CONTAINS[c] "alert presentation" OR
   eventMessage CONTAINS "Received live activity descriptor states")) OR
  (process == "ClockAngel" AND eventMessage CONTAINS "Created scene liveactivity-")'''
lines = subprocess.check_output(['/usr/bin/log', 'show', '--start', start, '--style',
    'compact', '--info', '--debug', '--predicate', predicate], text=True).splitlines()
timers = set()
scenes = {}
for line in lines:
    if 'TimerActivityAttributes' in line:
        timers.update(re.findall(r'identifier: "([0-9A-F]{8})-', line))
for line in lines:
    scene = re.search(r'ComponentSceneID\((\w+)\): creating FBScene for Live Activity: (\w+), role: (\w+)', line)
    if scene and scene[2] in timers:
        scenes[scene[1]] = (scene[2], scene[3])
if not scenes:
    raise SystemExit('No matching timer scenes in the retained logs for this interval.')
for line in lines:
    time = line[:23]
    if 'Received live activity descriptor states' in line:
        for timer, state in re.findall(r'"(\w+): (\w+)"', line):
            if timer in timers:
                print(time, timer, state)
    alert = re.search(r'(Received alert presentation request for activity|Alert presentation finished for activity:) ([0-9A-F]{8})-', line)
    if alert and alert[2] in timers:
        print(time, alert[2], 'alert requested' if alert[1].startswith('Received') else 'alert presentation finished')
    created = re.search(r'Created scene liveactivity-(\w+)-', line)
    changed = re.search(r'ComponentSceneID\((\w+)\), role: (\w+), isForeground: (true|false)', line)
    if created and created[1] in scenes:
        print(time, *scenes[created[1]], 'created by ClockAngel')
    if changed and changed[1] in scenes:
        print(time, *scenes[changed[1]], 'isForeground=' + changed[3])
    elif changed and changed[2].startswith('SystemBanner') and changed[3] == 'true':
        print(time, changed[2], 'isForeground=true')
