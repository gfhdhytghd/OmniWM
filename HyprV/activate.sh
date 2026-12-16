#!/bin/bash
# Switch an existing HyprV installation only after the new app has permission.
set -euo pipefail
cd "$(dirname "$0")"
app="$HOME/Applications/OmniWM HyprV.app"
cfg="$HOME/.config/omniwm/init.luau"
dir="$HOME/.config/hyprv"
agent="$HOME/Library/LaunchAgents/app.hyprv.desktop.plist"
legacy="$HOME/Applications/HyprV Input.app"
cli="$app/Contents/MacOS/omniwmctl"
backup="$dir/before-integrated"
job="gui/$(id -u)/app.hyprv.desktop"
reload_agent() {
    launchctl bootout "$job" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$agent"
}
restore() {
    [[ -f "$backup/init.luau" ]] || return 1
    pkill -TERM -f "^$app/Contents/MacOS/OmniWM$" || true
    sleep 1
    rm -f "$dir/integrated"
    cp "$backup/init.luau" "$cfg"
    cp "$backup/reload" "$dir/reload"
    cp "$backup/agent.plist" "$agent"
    reload_agent
}
if [[ ${1:-} == restore ]]; then restore; exit; fi
[[ -x "$cli" && -f "$cfg" && -f "$agent" && ! -f "$dir/integrated" ]]
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
open -nWg --stdout "$temp/status" "$app" --args --hyprv-preflight
cat "$temp/status"
grep -q 'accessibility=true' "$temp/status" || exit 2
python3 migrate.py "$cfg" "$cli" "$temp/init.luau"
mkdir -p "$backup"
cp "$cfg" "$backup/init.luau"
cp "$dir/reload" "$backup/reload"
cp "$agent" "$backup/agent.plist"
trap 'trap - ERR; restore' ERR
pkill -TERM -f "^$legacy/Contents/MacOS/HyprV$" || true
pkill -TERM -f '^/Applications/OmniWM.app/Contents/MacOS/OmniWM$' || true
sleep 1
if pgrep -f '^/Applications/OmniWM.app/Contents/MacOS/OmniWM$' >/dev/null; then restore; exit 3; fi
cp "$temp/init.luau" "$cfg"
printf '%s\n' '#!/bin/zsh' 'touch "$HOME/.config/omniwm/init.luau"' > "$dir/reload"
rm -f "$dir/integrated-status"
touch "$dir/integrated"
plutil -replace ProgramArguments -json "$(python3 -c 'import json,sys;print(json.dumps(["/usr/bin/open","-gj",sys.argv[1]]))' "$app")" "$agent"
reload_agent
for i in {1..25}; do
    if grep -qs 'accessibility=1 mouse=1' "$dir/integrated-status" && "$cli" ping | grep -q pong; then
        cat "$dir/integrated-status"
        exit 0
    fi
    sleep 1
done
echo "Integrated input unavailable. Restoring the previous setup." >&2
restore
exit 4
