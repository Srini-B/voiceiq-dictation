// Fan the same curve into a ribbon that folds behind the examples.
const ribbon = document.querySelector('.ribbon g');
for (let i = 0; i < 64; i++) {
  const t = i / 63;
  const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  path.setAttribute('d', `M-50 ${300 - 180*t}
    C140 ${420 - 630*t} 195 ${-370 + 990*t} 370 ${225 + 74*t}
    C530 ${220 + 130*t} 670 170 740 240
    S960 ${100 + 280*t} 1080 ${258 - 36*t}
    C1230 ${620 - 890*t} 1320 ${460 - 190*t} 1500 ${70 + 236*t}`);
  ribbon.append(path);
}

// Relative energy in 104 equal intervals of each sample, normalized to 34px.
const peaks = {
  dictation: [3,19,31,28,21,20,29,27,28,29,26,10,15,26,25,23,21,22,15,3,3,19,31,28,11,20,32,32,25,22,13,20,16,24,25,23,25,23,19,3,8,17,22,14,11,10,3,3,3,3,3,3,3,3,22,30,24,11,21,24,23,27,27,29,28,26,7,4,26,23,4,7,15,19,17,13,10,3,3,3,3,3,3,29,34,21,28,31,32,25,9,12,31,20,27,5,9,16,10,5,16,18,13,3],
  meeting: [3,8,27,21,17,11,18,16,18,3,16,10,13,19,18,9,10,18,20,14,12,7,11,14,11,19,34,14,3,3,3,3,3,3,3,3,21,24,18,17,21,20,20,15,16,19,21,11,12,16,7,8,14,18,18,11,4,3,3,3,3,3,3,4,9,26,16,12,24,15,3,11,10,3,3,23,11,18,25,20,4,12,26,16,19,14,18,23,17,18,19,19,20,21,21,18,11,7,7,3,3,3,3,3]
};

const modes = document.querySelectorAll('.switch button');
for (const mode of modes) {
  const panel = document.getElementById(mode.getAttribute('aria-controls'));
  const audio = panel.querySelector('audio');
  panel.hidden = mode.getAttribute('aria-pressed') === 'false';
  mode.onclick = () => {
    if (!panel.hidden) return;
    for (const other of modes) {
      const target = document.getElementById(other.getAttribute('aria-controls'));
      other.setAttribute('aria-pressed', other === mode);
      target.hidden = other !== mode;
      if (target.hidden) {
        const previous = target.querySelector('audio');
        previous.pause();
        previous.currentTime = 0;
      }
    }
  };

  const player = document.createElement('div');
  player.className = 'player';
  player.innerHTML = '<button></button><div class="wave" aria-hidden="true"></div><span></span>';
  const [button, wave, clock] = player.children;
  const status = document.createElement('p');
  status.setAttribute('role', 'status');
  const bars = peaks[panel.id].map(height => {
    const bar = document.createElement('i');
    bar.style.height = `${height}px`;
    wave.append(bar);
    return bar;
  });
  function update() {
    button.classList.toggle('playing', !audio.paused);
    const label = `${audio.paused ? 'Play' : 'Pause'} ${panel.id} example`;
    if (button.getAttribute('aria-label') !== label) button.setAttribute('aria-label', label);
    const time = audio.ended ? 0 : audio.currentTime;
    const duration = Number.isFinite(audio.duration) ? audio.duration : 0;
    const seconds = time || !audio.paused ? Math.floor(time) : Math.round(duration);
    clock.textContent = `0:${String(seconds).padStart(2, '0')}`;
    const progress = duration ? time / duration : 0;
    bars.forEach((bar, i) => bar.classList.toggle('played', i < progress * bars.length));
  }
  function unavailable() {
    status.textContent = 'Audio unavailable. Try again or read the example below.';
    update();
  }
  button.onclick = () => {
    if (!audio.paused) return audio.pause();
    status.textContent = '';
    if (audio.error) audio.load();
    audio.play().catch(error => {
      if (error.name !== 'AbortError') unavailable();
    });
  };
  audio.onplay = () => {
    if (panel.hidden) {
      audio.pause();
      audio.currentTime = 0;
      return;
    }
    for (const other of document.querySelectorAll('.demo audio')) {
      if (other !== audio) other.pause();
    }
    status.textContent = '';
    update();
  };
  audio.onerror = unavailable;
  audio.ondurationchange = audio.ontimeupdate = audio.onpause = audio.onended = update;
  audio.controls = false;
  audio.after(player, status);
  if (audio.error) unavailable();
  else update();
}
document.querySelector('.demo').classList.add('enhanced');
