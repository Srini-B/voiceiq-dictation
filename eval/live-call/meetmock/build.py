#!/usr/bin/env python3
"""Build a Meet-shaped mock call from AMI ES2004a: three guests' alone turns.

Writes, into OUT:
  far.ogg      the far side: 5 s of silence, then each turn is one guest's
               own headset while it holds the floor (others' words cover at
               most 5 % of the turn), 1.5 s apart
  truth.json   [{"name", "start", "end", "ami"}] in seconds of far.ogg
  index.html   a page shaped like Google Meet's grid (tiles with
               data-participant-id, span.notranslate, equalizer jsname=QgSmzd)
               that plays far.ogg and animates the speaking guest's equalizer
               every 100 ms during their turn, still otherwise.

Usage: build.py AMI_ZIP OUT A=h0.wav C=h2.wav D=h3.wav

AMI_ZIP is ami_public_manual_1.6.2.zip and the WAVs are ES2004a's headsets
(channel 0 is agent A, 2 is C, 3 is D), from groups.inf.ed.ac.uk/ami; see
README.md. AMI is CC BY 4.0.
"""
import html, json, os, re, subprocess, sys, zipfile

NAMES = ["Maya Patel", "Daniel Okafor", "Lena Fischer"]
MEETING = "ES2004a"
TURNS_EACH = 3
TURN_MIN, TURN_MAX = 3.0, 20.0
GAP, LEAD = 1.5, 5.0


def words(z, agent):
    xml = z.read(f"words/{MEETING}.{agent}.words.xml").decode()
    out = []
    for attrs, _ in re.findall(r"<w ([^>]*)>([^<]*)</w>", xml):
        s, e = re.search(r'starttime="([\d.]+)"', attrs), re.search(r'endtime="([\d.]+)"', attrs)
        if s and e and 'punc="true"' not in attrs:
            out.append((float(s.group(1)), float(e.group(1))))
    return out


def stretches(own, others):
    """Runs of own words (pauses under 2 s) with no other word within 0.5 s."""
    runs = []
    for s, e in own:
        if runs and s - runs[-1][1] < 2.0:
            runs[-1][1] = e
        else:
            runs.append([s, e])

    def clear(a, b):
        # Others' words (backchannels) may cover at most 5 % of the turn.
        return sum(max(0, min(b, y) - max(a, x)) for x, y in others) <= 0.05 * (b - a)

    out = []
    for a, b in runs:
        b = min(b, a + TURN_MAX)
        while b - a >= TURN_MIN and not clear(a, b):
            b -= 0.5
        if b - a >= TURN_MIN:
            out.append((a, b))
    return out


def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-v", "error", "-y", *args], check=True)


def main():
    zpath, out, pairs = sys.argv[1], sys.argv[2], sys.argv[3:]
    os.makedirs(out, exist_ok=True)
    z = zipfile.ZipFile(zpath)
    wavs = dict(p.split("=") for p in pairs)
    agents = list(wavs)
    all_words = {a: words(z, a) for a in "ABCD"}
    picks = {}
    for a in agents:
        others = [w for b in "ABCD" if b != a for w in all_words[b]]
        found = stretches(all_words[a], others)
        if not found:
            sys.exit(f"agent {a}: no clear turn")
        # The longest ones, up to TURNS_EACH, in meeting order.
        picks[a] = sorted(sorted(found, key=lambda r: r[0] - r[1])[:TURNS_EACH])
    truth, parts, t = [], [], LEAD
    order = [a for i in range(TURNS_EACH) for a in agents if i < len(picks[a])]
    for n, a in enumerate(order):
        s, e = picks[a].pop(0)
        clip = os.path.join(out, f"part{n}.wav")
        ffmpeg("-ss", f"{s:.2f}", "-t", f"{e - s:.2f}", "-i", wavs[a], "-ar", "48000", "-ac", "1", clip)
        parts.append(clip)
        truth.append({"name": NAMES[agents.index(a)], "start": round(t, 2), "end": round(t + e - s, 2), "ami": f"{a}@{s:.1f}"})
        t += e - s + GAP
    gap, lead, listing = (os.path.join(out, x) for x in ("gap.wav", "lead.wav", "list.txt"))
    ffmpeg("-f", "lavfi", "-i", "anullsrc=r=48000:cl=mono", "-t", str(GAP), "-c:a", "pcm_s16le", gap)
    ffmpeg("-f", "lavfi", "-i", "anullsrc=r=48000:cl=mono", "-t", str(LEAD), "-c:a", "pcm_s16le", lead)
    with open(listing, "w") as f:
        name = os.path.basename  # concat resolves entries next to the list
        f.write(f"file '{name(lead)}'\n" + "".join(f"file '{name(p)}'\nfile '{name(gap)}'\n" for p in parts))
    ffmpeg("-f", "concat", "-safe", "0", "-i", listing, "-c:a", "libopus", "-b:a", "64k", os.path.join(out, "far.ogg"))
    for p in parts + [gap, lead, listing]:
        os.remove(p)
    json.dump(truth, open(os.path.join(out, "truth.json"), "w"), indent=1)
    tiles = "\n".join(
        f'  <div data-participant-id="spaces/x/devices/{i + 2}"><div class="t"><span class="notranslate">{html.escape(n)}</span>'
        f'<div jsname="QgSmzd" class="idleE"></div></div></div>' for i, n in enumerate(NAMES))
    open(os.path.join(out, "index.html"), "w").write(TEMPLATE.replace("TILES", tiles).replace("TRUTH", json.dumps(truth)))
    print(json.dumps(truth, indent=1))


TEMPLATE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Meet - abc-defg-hij</title>
<style>
body{font-family:sans-serif;background:#202124;color:#fff;margin:0}
.grid{display:grid;grid-template-columns:1fr 1fr;gap:8px;padding:8px}
[data-participant-id]{background:#3c4043;height:200px;position:relative;border-radius:8px}
.notranslate{position:absolute;left:12px;bottom:10px}
[jsname=QgSmzd]{position:absolute;right:12px;top:12px;width:24px;height:24px}
.aXz1{background:#1a73e8}.bQy2{background:#8ab4f8}.cRw3{background:#4285f4}.idleE{background:#5f6368}
</style></head><body>
<div class="grid" role="main" aria-label="Meeting tiles">
  <div data-participant-id="spaces/x/devices/1" data-self-name="Owner"><div class="t"><span class="notranslate">You</span><div jsname="QgSmzd" class="idleE"></div></div></div>
TILES
</div>
<audio id="far" src="far.ogg" preload="auto"></audio>
<script>
const truth = TRUTH;
const churn = ["aXz1", "bQy2", "cRw3"];
const audio = document.getElementById("far");
// Chrome is launched with --autoplay-policy=no-user-gesture-required.
audio.play();
setInterval(() => {
  const now = audio.currentTime;
  const who = (truth.find(r => r.start <= now && now < r.end) || {}).name;
  for (const tile of document.querySelectorAll("[data-participant-id]")) {
    const name = tile.querySelector(".notranslate").textContent;
    const eq = tile.querySelector("[jsname=QgSmzd]");
    eq.className = !audio.paused && name === who ? churn[Math.floor(now * 10) % 3] : "idleE";
  }
}, 100);
</script></body></html>
"""

if __name__ == "__main__":
    main()
