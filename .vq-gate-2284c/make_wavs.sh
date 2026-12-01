#!/bin/bash
# 14 latency WAVs (d01 warm-up + 13 timed) and 3 long WAVs for the live
# multi-window check, 16 kHz mono 16-bit, in /Users/Shared/vq-latency.
set -euo pipefail
out=/Users/Shared/vq-latency
mkdir -p "$out"
render() { say -v "$1" -o "$2" --data-format=LEI16@16000 "$3"; printf "%s\t%s\n" "$2" "$(afinfo "$2" | awk '/estimated duration/ {print $3}')"; }
i=0
while IFS='|' read -r voice text; do
  [[ -z "$text" ]] && continue
  i=$((i+1)); render "$voice" "$(printf "%s/d%02d.wav" "$out" "$i")" "$text"
done <<'EOF'
Samantha|Okay so this is the warm-up dictation, um, just to get everything going before we start measuring.
Fred|Remind me to call the dentist tomorrow morning about moving my appointment to Friday.
Samantha|Hey Priya, um, can you send me the slides from yesterday's meeting when you get a chance? Thanks.
Fred|The quarterly report is due on the fifteenth, so let's aim to have a first draft ready by the tenth.
Samantha|I think we should, uh, push the launch back a week. The onboarding flow still has a few rough edges and the support docs aren't finished yet, so it makes sense to wait.
Fred|Buy milk, eggs, bread and some coffee on the way home, and pick up the dry cleaning too.
Samantha|Let's meet at one PM, actually no, make it two PM, in the small conference room on the third floor.
Fred|So here's my plan for the weekend. On Saturday I want to clean the garage, then go for a long bike ride along the river, and in the evening we can have dinner with my parents. On Sunday I'm just going to relax and read.
Samantha|Thanks for the quick turnaround on the contract. I've reviewed the changes and everything looks good to me.
Fred|Please, um, double check the shipping address before you confirm the order, because last time it went to the old office.
Samantha|The new feature lets users export their data as a spreadsheet. It supports filtering by date range, and you can choose which columns to include. We'll ship it to beta users next Tuesday and collect feedback for two weeks before the general release.
Fred|Can you book a table for four at seven thirty on Saturday at the Italian place near the station?
Samantha|I wanted to follow up on our conversation from last week about the hiring plan. We agreed to open two engineering roles and one design role, and I'd like to get the job descriptions posted by the end of the month.
Fred|Note to self, the wifi password for the guest network changes every Monday, so check the admin page before visitors arrive.
EOF
render Samantha "$out/live1.wav" "Okay so I just checked the invoice for Rasmussen Logistics, that's invoice seven seven two three one, and the ticket zep forty four ten is assigned to Oyelaran Adebayo, so please follow up with them before Thursday and, um, copy the finance team on it."
render Fred "$out/live2.wav" "Can you send the Halvorsen account summary to Thirumalai Venkataraman? The purchase order is five five eight one two, and remind him that the renewal call moved to next Wednesday at three in the afternoon, so he should update the invite."
render Samantha "$out/live3.wav" "Quick note for the team. Kowalczyk Brandt confirmed order K B three zero nine one seven, and Siobhan Ni Fhaolain will sign the contract once legal is done, probably by the end of next week, so let's hold the shipment until then."
