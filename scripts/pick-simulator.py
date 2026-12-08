"""Prints the id of an iPhone simulator on the newest iOS installed.
Usage: xcrun simctl list devices available --json | python3 scripts/pick-simulator.py"""

import json
import sys

runtimes = json.load(sys.stdin)['devices']


def version(runtime):
    # e.g. com.apple.CoreSimulator.SimRuntime.iOS-26-5
    return [int(part) for part in runtime.rsplit('.iOS-', 1)[1].split('-')]


for runtime in sorted((r for r in runtimes if '.iOS-' in r), key=version, reverse=True):
    phones = [d for d in runtimes[runtime] if d['name'].startswith('iPhone')]
    if phones:
        print(phones[0]['udid'])
        break
else:
    sys.exit('no iPhone simulator found')
