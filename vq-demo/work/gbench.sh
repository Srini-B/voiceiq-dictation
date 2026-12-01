#!/bin/bash
# Runs inside Ghostty (Accessibility + event posting). Benchmarks typing into
# a fresh TextEdit plain-text document, then into a fresh Chrome single-line input.
W=/Users/lobster/Documents/bbe/vq-demo/work
cd "$W"
printf '' > bench-te2.txt
open -a TextEdit bench-te2.txt; sleep 2.5
osascript -e 'tell application "System Events" to tell process "TextEdit" to perform action "AXRaise" of (first window whose name starts with "bench-te2")'
./typebench com.apple.TextEdit bench1000.txt bench-textedit.json
open -a "Google Chrome" 'data:text/html,<title>bench2</title><input id=i autofocus style="width:300px;font-size:18px">'
sleep 3
./typebench com.google.Chrome bench1000.txt bench-chrome.json
echo done > gbench.done
