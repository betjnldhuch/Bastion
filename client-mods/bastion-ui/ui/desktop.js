(() => {
  'use strict';
  const native = window.BastionNative;
  if (!native || native.platform !== 'pc' || !native.local) return;
  document.addEventListener('contextmenu', e => e.preventDefault(), true);
  const hud = document.getElementById('hud');
  const clock = document.createElement('span');
  clock.id = 'b-clock';
  hud.querySelector('.hd').after(clock);
  hud.classList.add('desktop');
  const root = document.createElement('div');
  root.id = 'b-desktop';
  root.innerHTML = `
    <div id="b-load" hidden>
      <div class="b-logo">BASTION<span> / ONLINE</span></div>
      <div class="b-start"><div class="b-kicker">SAN ANDREAS</div>
      <strong>Подключение к миру</strong><div class="b-line"></div>
      <span>Любая клавиша скроет заставку</span></div>
    </div>
    <div id="b-pause" hidden>
      <header><div class="b-logo">BASTION<span> / ONLINE</span></div>
        <nav><button data-tab="map">Карта</button><button data-tab="video">Графика</button><button data-tab="audio">Звук</button><button data-tab="keys">Управление</button><button data-tab="interface">Интерфейс</button><button data-tab="mods">Моды</button></nav>
        <button id="b-back">В игру <kbd>Esc</kbd></button>
      </header>
      <main>
        <section id="b-map">
          <div id="b-world"><img alt="Карта штата" draggable="false"><div id="b-points"></div><i id="b-me" hidden></i><i id="b-pin" hidden></i></div>
          <div class="b-compass">▲<br>С</div>
          <div id="b-zoom"><button title="Приблизить" id="b-in">+</button><button title="Отдалить" id="b-out">−</button>
            <button title="Показать весь штат" id="b-fit">⛶</button></div>
          <aside><div class="b-kicker">НАВИГАЦИЯ</div><h2>Сан-Андреас</h2>
            <div id="b-coords"></div><div id="b-distance"></div>
            <button id="b-find">Моя позиция</button><button id="b-clear" hidden>Убрать метку</button>
            <div><button id="b-pois" aria-pressed="true">Места на карте</button></div>
            <div id="b-hint" role="status"></div>
          </aside>
        </section>
        <section id="b-audio" hidden>
          <div class="b-kicker">ИГРА</div><h2>Звук</h2>
          <p id="b-mix-info"></p>
          <div class="b-sliders">
            <label>Общая громкость игры <output></output><input id="b-master" type="range" min="0" max="100"></label>
            <label>Эффекты и окружение <output></output><input id="b-effects" type="range" min="0" max="100"></label>
            <label>Музыка и радио <output></output><input id="b-radio" type="range" min="0" max="100"></label>
          </div>
          <button id="b-volume">Микшер громкости Windows</button>
        </section>
        <section id="b-mods" hidden>
          <div class="b-kicker">BASTION</div><h2>Игровые моды</h2>
          <div id="b-catalog"></div>
          <p id="b-empty">Установленных помощников пока нет.</p>
        </section>
        <section id="b-interface" hidden>
          <div class="b-kicker">ЭКРАН ИГРОКА</div><h2>Интерфейс</h2>
          <button id="b-hand">Кулак</button>
          <button id="b-watch">Часы</button>
          <label>Непрозрачность HUD <output></output><input id="b-opacity" type="range" min="40" max="100" step="5"></label>
          <label>Масштаб HUD <output></output><input id="b-scale" type="range" min="75" max="130" step="5"></label>
          <p>Видимость и непрозрачность применяются сразу. Масштаб меняется после сохранения.</p>
        </section>
        <section id="b-video" hidden>
          <div class="b-kicker">ИЗОБРАЖЕНИЕ</div><h2>Режим рендера</h2>
          <div id="b-modes">
            <button data-quality="0">Экономия<small>Без постобработки</small></button>
            <button data-quality="1">Авто<small>Подстройка под частоту кадров</small></button>
            <button data-quality="2">Ремастер<small>Цвет, контраст и детализация</small></button>
          </div>
          <p id="b-render"></p>
          <div class="b-sliders">
            <label>Яркость <output></output><input id="b-brightness" type="range" min="50" max="150"></label>
            <label>Контраст <output></output><input id="b-contrast" type="range" min="50" max="150"></label>
            <label>Насыщенность <output></output><input id="b-saturation" type="range" min="50" max="150"></label>
            <label>Резкость <output></output><input id="b-sharpness" type="range" min="0" max="100"></label>
          </div>
          <p id="b-grade-info"></p>
        </section>
        <section id="b-keys" hidden>
          <div class="b-kicker">МЫШЬ И КЛАВИАТУРА</div><h2>Управление</h2>
          <p id="b-help"></p>
          <label>Шаг колеса на карте <output></output><input id="b-wheel" type="range" min="5" max="75" step="5"></label>
          <label>Чувствительность мыши <output></output><input id="b-aim" type="range" min="25" max="250" step="5"></label>
          <div id="b-bindings"><div><h3>Пешком</h3></div><div><h3>За рулём</h3></div></div>
        </section>
      </main>
      <footer><button id="b-quit">Выйти из игры</button><span id="b-msg" role="status"></span><button id="b-reset">Сбросить</button><button id="b-apply">Сохранить</button></footer>
    </div>`;
  // Body is zoomed for legacy dialogs. Keep map coordinates in CEF pixels.
  document.documentElement.append(root);
  const el = id => root.querySelector('#b-' + id);
  const map = el('map'), world = el('world'), pause = el('pause');
  // Only trusted, bundled assistants may register here. No downloads or code from the server.
  const helpers = [];
  for (const {id,title,apply} of helpers) {
    const b = document.createElement('button');
    const key = 'bst-mod-'+id;
    b.textContent = title;
    const set = enabled => {
      try { apply(enabled); }
      catch { b.disabled = true; b.textContent = title+' · недоступен'; return; }
      b.setAttribute('aria-pressed', enabled);
      try { localStorage.setItem(key,enabled ? '1' : '0'); } catch {}
    };
    let restored = false;
    try { restored = localStorage.getItem(key) === '1'; } catch {}
    set(restored);
    b.onclick = () => set(b.getAttribute('aria-pressed') !== 'true');
    el('catalog').append(b);
  }
  el('empty').hidden = helpers.length !== 0;
  const labels = ['Вперёд','Назад','Влево','Вправо','Войти / выйти','Прыжок','Спринт','Присесть',
                  'Поворот влево','Поворот вправо','Газ','Тормоз','Сигнал','Ручник'];
  const codes = {Space:32, ArrowUp:1019, ArrowDown:1020, ArrowLeft:1021, ArrowRight:1022,
                 ShiftLeft:1046, ShiftRight:1047, ControlLeft:1049, ControlRight:1050};
  const names = {32:'Пробел',1019:'↑',1020:'↓',1021:'←',1022:'→',1046:'Лев. Shift',1047:'Пр. Shift',1048:'Shift',
                 1049:'Лев. Ctrl',1050:'Пр. Ctrl',1051:'Лев. Alt',1052:'Пр. Alt',1056:'—'};
  const keyName = n => names[n] || (n >= 33 && n < 127 ? String.fromCharCode(n) : n ? 'Код ' + n : '—');
  const buttons = [];
  const sliders = ['master','effects','radio','brightness','contrast','saturation','sharpness'];
  const initial = [100,100,100,100,100,100,55];
  const extraStart = 3 + labels.length;
  let audioEnabled = false, gradeEnabled = false;
  let tab, defaults, draft, saved, capture = -1, available, saving = false;
  let player = null, pin = null, drag = null, center = [.5,.5], zoom = 1, size = 1, follow = false;
  const points = el('points');
  let plottedSize = 0;
  function drawPoints() {
    if (points.hidden || size === plottedSize) return;
    plottedSize = size;
    const icons = document.createDocumentFragment(), cells = new Set();
    const spacing = Math.max(19, Math.min(28, size/58));
    points.style.setProperty('--icon',spacing+'px');
    el('hint').textContent = '';
    for (const [x,y,icon,name] of window.BastionMapPoints || []) {
      const u = (x+3000)/6000, v = (3000-y)/6000;
      const cell = Math.floor(u*size/spacing)+','+Math.floor(v*size/spacing);
      if (zoom < 10 && cells.has(cell)) continue;
      cells.add(cell);
      const img = document.createElement('img');
      img.src = 'icons/'+icon+'.png';
      img.alt = name;
      img.draggable = false;
      img.style.left = u*100+'%';
      img.style.top = v*100+'%';
      icons.append(img);
    }
    points.replaceChildren(icons);
  }
  points.onpointerover = e => { el('hint').textContent = e.target.alt || ''; };
  points.onpointerout = () => { el('hint').textContent = ''; };
  el('pois').onclick = () => {
    points.hidden = !points.hidden;
    el('pois').setAttribute('aria-pressed',!points.hidden);
    drawPoints();
  };
  function notice(msg) { el('msg').textContent = msg; }
  function draw() {
    if (map.hidden || pause.hidden) return;
    const w = map.clientWidth, h = map.clientHeight;
    size = Math.min(w,h) * zoom;
    if (follow && player) center = player.slice();
    center = center.map((v,i) => {
      const bound = Math.min(.5,(i ? h : w) / (size * 2));
      return Math.max(bound,Math.min(1-bound,v));
    });
    world.style.width = world.style.height = size + 'px';
    drawPoints();
    world.style.transform = 'translate(' + (w/2-center[0]*size) + 'px,' + (h/2-center[1]*size) + 'px)';
    for (const [id,pos] of [['me',player],['pin',pin]]) {
      el(id).hidden = !pos;
      if (pos) { el(id).style.left = pos[0]*100+'%'; el(id).style.top = pos[1]*100+'%'; }
    }
    el('find').disabled = !player;
    el('clear').hidden = !pin;
    el('distance').textContent = pin && player ? 'До метки по прямой  ·  ' +
        Math.round(Math.hypot(pin[0]-player[0],pin[1]-player[1])*6000)+' м' : '';
  }
  function changeZoom(factor, dx = 0, dy = 0) {
    follow = false;
    const before = zoom;
    zoom = Math.max(1, Math.min(10, zoom*factor));
    center = center.map((v,i) => v + (i ? dy : dx) * (1-before/zoom) / size);
    draw();
  }
  map.onwheel = e => {
    e.preventDefault();
    const r = map.getBoundingClientRect();
    const step = 1 + Number(el("wheel").value)/100;
    changeZoom(e.deltaY < 0 ? step : 1/step, e.clientX-r.left-r.width/2, e.clientY-r.top-r.height/2);
  };
  map.onpointerdown = e => {
    if (e.target.closest('button,aside')) return;
    if (e.button === 2) {
      const r = world.getBoundingClientRect();
      let p = [(e.clientX-r.left)/size,(e.clientY-r.top)/size];
      if (p.every(v => v>=0 && v<=1)) {
        pin = p;
        draw();
        native.local(5,Math.round(p[0]*6000-3000),String(Math.round(3000-p[1]*6000)));
      }
    } else if (e.button === 0) {
      map.setPointerCapture(e.pointerId);
      follow = false;
      drag = [e.clientX,e.clientY,...center];
    }
  };
  map.onpointermove = e => {
    if (!drag) return;
    center = [drag[2]+(drag[0]-e.clientX)/size,drag[3]+(drag[1]-e.clientY)/size];
    draw();
  };
  map.onlostpointercapture = map.onpointercancel = map.onpointerup = () => { drag = null; };
  el('in').onclick = () => changeZoom(1.25);
  el('out').onclick = () => changeZoom(.8);
  el('fit').onclick = () => { follow = false; zoom = 1; draw(); };
  el('find').onclick = () => { follow = true; zoom = Math.max(zoom,3); draw(); };
  el('clear').onclick = () => { pin = null; draw(); };
  addEventListener('resize',draw);
  function refresh() {
    const dirty = saved.join(' ') !== draft.join(' ');
    el('apply').disabled = !dirty || saving;
    el('reset').hidden = !['keys','video','interface','audio'].includes(tab) || (tab === 'audio' && !audioEnabled);
    el('apply').hidden = !dirty && (tab === 'map' || tab === 'mods');
    sliders.forEach((id,i) => {
      const input = el(id);
      input.value = draft[extraStart+i];
      input.previousElementSibling.textContent = input.value+'%';
      input.disabled = i < 3 ? !audioEnabled : (!gradeEnabled || !draft[0]);
    });
    el('grade-info').textContent = !gradeEnabled ? 'Обработка недоступна на этом устройстве.' :
      ['В режиме экономии цвет и резкость остаются исходными.',
       'В режиме «Авто» игра снижает нагрузку при падении FPS. Резкость применяется на высоком уровне качества.',
       'После сохранения настройки применятся к игровому миру. Цвет интерфейса останется прежним.'][draft[0]];
    root.querySelectorAll('[data-quality]').forEach(b => {
      b.setAttribute('aria-pressed', Number(b.dataset.quality) === draft[0]);
    });
    for (const [id,index] of [['aim',1],['scale',2]]) {
      el(id).value = draft[index];
      el(id).previousElementSibling.textContent = draft[index]+'%';
    }
    buttons.forEach((b,i) => {
      b.disabled = !available;
      b.setAttribute('aria-pressed', capture === i);
      b.textContent = capture === i ? 'Нажмите…' : keyName(draft[3+i] || defaults[i]);
    });
    notice(dirty ? 'Есть несохранённые изменения' : tab === 'map' ?
      'ЛКМ  ·  перемещение      Колесо  ·  масштаб      ПКМ  ·  метка или телепорт с /maptp' : 'Shift + Esc в игре откроет системное меню');
  }
  function select(name) {
    tab = name;
    capture = -1;
    root.querySelectorAll('[data-tab]').forEach(b => {
      const active = name === b.dataset.tab;
      b.setAttribute('aria-pressed',active);
      el(b.dataset.tab).hidden = !active;
    });
    refresh();
    draw();
  }
  root.querySelectorAll('[data-tab]').forEach(b => b.onclick = () => select(b.dataset.tab));
  root.querySelectorAll('[data-quality]').forEach(b => b.onclick = () => {
    draft[0] = Number(b.dataset.quality); refresh();
  });
  labels.forEach((name,i) => {
    const row = document.createElement('div'), b = document.createElement('button');
    row.append(name,b);
    b.setAttribute('aria-label',name);
    b.onclick = () => { capture = capture === i ? -1 : i; refresh(); };
    el('bindings').children[i<8 ? 0 : 1].append(row);
    buttons.push(b);
  });
  root.addEventListener('pointerdown', e => {
    if (capture >= 0 && e.target !== buttons[capture]) { capture = -1; refresh(); }
  });
  el('aim').oninput = () => { draft[1] = +el('aim').value; refresh(); };
  el('scale').oninput = () => { draft[2] = +el('scale').value; refresh(); };
  sliders.forEach((id,i) => el(id).oninput = () => {
    draft[extraStart+i] = Number(el(id).value);
    refresh();
  });
  function preference(id, fallback) {
    const input = el(id);
    input.value = fallback;
    try { input.value = localStorage.getItem('bst-'+id) || fallback; } catch {}
    input.oninput = () => {
      input.previousElementSibling.textContent = input.value + '%';
      if (id === 'opacity') hud.style.opacity = input.value/100;
      try { localStorage.setItem('bst-'+id,input.value); } catch {}
    };
    input.oninput();
  }
  preference('opacity',100);
  preference('wheel',25);
  el('reset').onclick = () => {
    if (tab === 'video') { draft[0] = 1; draft.splice(extraStart+3,4,...initial.slice(3)); }
    if (tab === 'audio' && audioEnabled) draft.splice(extraStart,3,...initial.slice(0,3));
    if (tab === 'interface') { draft[2] = 100; el('opacity').value = 100; el('opacity').oninput(); }
    if (tab === 'keys') {
      el('wheel').value = 25; el('wheel').oninput();
      draft[1] = 100; draft.fill(0,3,extraStart);
    }
    refresh();
  };
  el('apply').onclick = () => {
    capture = -1;
    saving = true;
    pause.inert = true;
    native.local(2,0,draft.join(' '));
  };
  el('volume').onclick = () => native.local(4,0,'');
  el('quit').onclick = () => {
    if (el('quit').textContent === 'Подтвердить выход') native.local(3,0,'');
    else {
      el('quit').textContent = 'Подтвердить выход';
      setTimeout(() => el('quit').textContent = 'Выйти из игры',3000);
    }
  };
  for (const [id,title] of [['hand','Кулак'],['watch','Часы']]) {
    const button = el(id);
    let active = true;
    try { active = localStorage.getItem('bst-'+id) !== 'off'; } catch {}
    function update() {
      button.textContent = title + (active ? ' · вкл' : ' · выкл');
      hud.classList.toggle('hide-'+id,!active);
    }
    button.onclick = () => {
      active = !active;
      try { localStorage.setItem('bst-'+id,active ? 'on' : 'off'); } catch {}
      update();
    };
    update();
  }
  el('back').onclick = () => native.local(1,0,'');
  addEventListener('keydown', e => {
    if (pause.hidden || saving) return;
    if (capture < 0 && e.key !== 'Escape') return;
    e.preventDefault();
    e.stopImmediatePropagation();
    if (e.repeat) return;
    if (e.key === 'Escape') {
      if (capture < 0) el('back').click();
      else { capture = -1; refresh(); }
      return;
    }
    const key = codes[e.code] || (/^(Key[A-Z]|Digit[0-9])$/.test(e.code) ? e.code.slice(-1).charCodeAt(0) : 0);
    if (!key || key === 84) { notice('Выберите букву кроме T, цифру, стрелку, Ctrl, Shift или пробел'); return; }
    const clash = labels.findIndex((_,j) => j !== capture && (capture === 4 || j === 4 || (j<8) === (capture<8))
                    && (draft[j+3] || defaults[j]) === key);
    if (clash >= 0) { notice('Клавиша занята  ·  '+labels[clash]); return; }
    draft[3+capture] = key === defaults[capture] ? 0 : key;
    capture = -1;
    refresh();
  },true);
  window.BastionDesk = {
    markerFailed() { notice('Метка осталась на карте. Нет соединения с сервером.'); },
    init(scale,loading) { hud.style.setProperty('--b-scale',scale/100); el('load').hidden = !loading; },
    loaded() { el('load').hidden = true; },
    status(minutes,wanted) {
      const pad = n => String(n).padStart(2,'0');
      clock.textContent = document.getElementById('h-clock')?.textContent || minutes < 0 ? '' : pad(Math.floor(minutes/60))+':'+pad(minutes%60);
      clock.dataset.stars = '★'.repeat(Math.max(0,Math.min(6,wanted)));
    },
    locate(x,y) {
      player = x === null ? null : [(x+3000)/6000,(3000-y)/6000];
      el('coords').textContent = player ? 'X  '+x+'     Y  '+y : 'Позиция недоступна';
      draw();
    },
    open(value,keys,controls,tier,audio) {
      el('quit').textContent = 'Выйти из игры';
      saved = value.split(' ').map(Number);
      if (saved.length === extraStart) saved.push(...initial);
      audioEnabled = !!audio;
      gradeEnabled = tier >= 0;
      el('mix-info').textContent = audioEnabled
        ? 'Громкость меняется только в игре после сохранения. Системный микшер доступен отдельно.'
        : 'Эта версия игры поддерживает только системный микшер.';
      draft = saved.slice();
      available = controls;
      defaults = keys;
      el('aim').disabled = !available;
      el('help').textContent = available ? 'Нажмите на клавишу и выберите новую. Esc отменяет назначение. T оставлена для чата.'
                                      : 'Эта версия игры не поддерживает переназначение.';
      el('render').textContent = tier < 0 ? 'Постобработка недоступна на этом устройстве.' :
         'При открытии карты  ·  '+['без обработки','цветокоррекция','цвет и чёткость'][tier];
      if (!world.firstElementChild.hasAttribute('src')) world.firstElementChild.src = 'atlas.png';
      pause.hidden = false;
      saving = pause.inert = false;
      zoom = 2.2;
      follow = true;
      select('map');
    },
    close() { pause.hidden = true; drag = null; capture = -1; },
    saved(ok) {
      saving = pause.inert = false;
      if (ok) { saved = draft.slice(); hud.style.setProperty('--b-scale',saved[2]/100); }
      refresh();
      notice(ok ? 'Настройки сохранены' : 'Не удалось сохранить. Проверьте назначения и доступ к player.ini');
    }
  };
  native.local(0,0,'');
})();
