"""Show a bounded diagnostic excerpt in the GitHub check summary."""
import sys

lines = sys.stdin.read().splitlines()
for i in range(0, len(lines), 20):
    message = '\n'.join(line[:480] for line in lines[i:i+20])
    print('::error::' + message.replace('%', '%25').replace('\n', '%0A'))
