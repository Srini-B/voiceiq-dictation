#!/bin/bash
# Helpers for driving the installed VoiceiQ with loopback speech.
# Speech is played into "Jump Desktop Microphone" (audiotoolbox index 1),
# which is set as the system default input.
W=/Users/lobster/Documents/bbe/vq-demo/work

speak() { ffmpeg -hide_banner -loglevel error -re -i "$1" -f audiotoolbox -audio_device_index 1 - ; }

dictate() { # $1 = wav
  open -g "voiceiq://start-hands-free"
  sleep "${LEAD:-1.5}"
  speak "$1"
  sleep 0.5
  open -g "voiceiq://stop"
}

type_text() { osascript -e "tell application \"System Events\" to keystroke \"$1\""; }

field_text() { # copy the focused field's text, then put the caret back at the end
  osascript -e 'tell application "System Events" to keystroke "a" using command down' \
            -e 'delay 0.3' -e 'tell application "System Events" to keystroke "c" using command down' \
            -e 'delay 0.3' -e 'tell application "System Events" to key code 125 using command down'
  sleep 0.3; pbpaste
}

shot() { screencapture -x "$W/$1.png"; }
