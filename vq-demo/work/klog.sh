#!/bin/bash
# Print the VoiceiQ keyboard's session log (bridge.keyboardLog) entries at or after $1 (HH:MM:SS), verbatim.
G=~/Library/Developer/CoreSimulator/Devices/FD2CD427-8A05-4F0F-B295-8A5A09A8CB51/data/Containers/Shared/AppGroup/86E32A70-128A-4A7C-80A7-495D5D7C9FC2
python3 - "$G/Library/Preferences/group.io.blue.voiceiq.plist" "${1:-00:00:00}" <<'EOF'
import plistlib, sys
log = plistlib.load(open(sys.argv[1], "rb")).get("bridge.keyboardLog", [])
for line in log:
    if line[11:19] >= sys.argv[2]:
        print(line)
EOF
