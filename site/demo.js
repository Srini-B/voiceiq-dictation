// Relative energy in 104 equal intervals of each sample, normalized to 34px.
const peaks = {
  dictation: [3,19,31,28,21,20,29,27,28,29,26,10,15,26,25,23,21,22,15,3,3,19,31,28,11,20,32,32,25,22,13,20,16,24,25,23,25,23,19,3,8,17,22,14,11,10,3,3,3,3,3,3,3,3,22,30,24,11,21,24,23,27,27,29,28,26,7,4,26,23,4,7,15,19,17,13,10,3,3,3,3,3,3,29,34,21,28,31,32,25,9,12,31,20,27,5,9,16,10,5,16,18,13,3],
  meeting: [3,8,27,21,17,11,18,16,18,3,16,10,13,19,18,9,10,18,20,14,12,7,11,14,11,19,34,14,3,3,3,3,3,3,3,3,21,24,18,17,21,20,20,15,16,19,21,11,12,16,7,8,14,18,18,11,4,3,3,3,3,3,3,4,9,26,16,12,24,15,3,11,10,3,3,23,11,18,25,20,4,12,26,16,19,14,18,23,17,18,19,19,20,21,21,18,11,7,7,3,3,3,3,3]
};

const clips = document.querySelectorAll('.scene audio');
for (const audio of clips) {
  const panel = audio.closest('article');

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
  let attempt = 0;
  function unavailable() {
    const failed = ++attempt;
    // Leave a rendered gap between identical live-region announcements.
    setTimeout(() => {
      if (failed === attempt && audio.paused) {
        status.textContent = 'Audio unavailable. Try again or read the example below.';
      }
    }, 120);
    update();
  }
  button.onclick = () => {
    if (!audio.paused) return audio.pause();
    const current = ++attempt;
    status.textContent = '';
    if (audio.error) audio.load();
    audio.play().catch(error => {
      if (current === attempt && error.name !== 'AbortError') unavailable();
    });
  };
  audio.onplay = () => {
    if (audio.paused) return;
    for (const other of clips) {
      if (other !== audio) other.pause();
    }
    status.textContent = '';
    update();
  };
  audio.onplaying = () => { attempt++; };
  audio.onerror = unavailable;
  audio.ondurationchange = audio.ontimeupdate = audio.onpause = audio.onended = update;
  audio.controls = false;
  audio.after(player, status);
  if (audio.error) unavailable();
  else update();
}
