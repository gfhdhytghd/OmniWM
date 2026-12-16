"""Prepare a copy of the existing HyprV Luau profile for the integrated app."""
from pathlib import Path
import sys

def migrate(text, cli):
    if '-- Raise the visible float layer' in text:
        start = text.index('-- Raise the visible float layer')
        end = text.index('local function capture(', start)
        text = text[:start] + text[end:]
    helper = str(Path.home() / 'Applications/HyprV Input.app/Contents/MacOS/HyprV')
    if text.count(helper) != 1:
        raise ValueError('Unexpected helper references. Check the current profile.')
    text = text.replace('"' + helper + '",name', '"' + str(cli) + '","hyprv",name')
    # The integrated panel controller places windows only when shown.
    text = text.replace('wm.on("window.active",panelEvent)', "")
    if helper in text:
        raise ValueError('Legacy helper still referenced')
    for direction in ("left", "right"):
        key = f'bind("Shift+{direction.title()} Arrow", c.'
        text = text.replace(key + "moveColumn(", key + "move(")
    return text

if __name__ == '__main__':
    source, cli, output = map(Path, sys.argv[1:])
    if source.resolve() == output.resolve():
        raise ValueError('Use a separate output file')
    output.write_text(migrate(source.read_text(), cli))
