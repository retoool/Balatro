/* Page chrome around the game canvas: toolbar (menu / unhighlight / smart orientation / big text / DPR /
 * fullscreen / save export & import), Huawei foldable tabletop hover deck, error overlay and orientation hint. */
(function (root) {
  'use strict';
  const ATB = root.ATB = root.ATB || {};
  const GAME_ID = 'atb_balatro';
  const SAVE_VERSION = '1.0.0';

  const I18N = {
    'en': {
      fs: 'Fullscreen', exp: 'Export save', imp: 'Import save',
      ok: 'Save imported - game restarted', bad: 'Invalid save file - nothing was changed', saved: 'Save exported',
      storage: 'Local storage is full or blocked - progress may not survive closing the app (use Export save)',
      lost: 'Graphics context lost',
      rotate: 'Rotate your device for the best experience', dismiss: 'Dismiss', err: 'Something went wrong', reload: 'Reload', close: 'Close',
      pause: 'Menu / Back', unhighlight: 'Unselect cards',
      orient_auto: 'Orientation: Smart Auto', orient_landscape: 'Orientation: Landscape', orient_portrait: 'Orientation: Portrait',
      bigtext: 'Large tooltip text', bigtext_on: 'Large tooltips ON', bigtext_off: 'Large tooltips OFF',
      mobile_layout: 'Mobile layout', mobile_layout_on: 'Mobile layout ON', mobile_layout_off: 'Mobile layout OFF (Desktop)',
      dpr: 'Render quality', tabletop_exit: 'Full Screen', tabletop_badge: 'Hover Mode',
    },
    'zh-CN': {
      fs: '全屏', exp: '导出存档', imp: '导入存档',
      ok: '存档已导入，游戏已重启', bad: '存档文件无效，未做任何更改', saved: '存档已导出',
      storage: '本地存储已满或写入失败，关闭应用后进度可能丢失（请使用导出存档）',
      lost: '图形上下文丢失',
      rotate: '横屏体验更佳', dismiss: '知道了', err: '出错了', reload: '重新加载', close: '关闭',
      pause: '菜单 / 返回', unhighlight: '取消选牌',
      orient_auto: '方向：自动检测（普通手机横屏/折叠屏自适应）', orient_landscape: '方向：锁定横屏', orient_portrait: '方向：锁定竖屏',
      bigtext: '大字说明', bigtext_on: '大字说明已开启', bigtext_off: '大字说明已关闭',
      mobile_layout: '移动布局', mobile_layout_on: '移动布局已开启', mobile_layout_off: '移动布局已关闭（桌面布局）',
      dpr: '画质倍率', tabletop_exit: '整屏显示', tabletop_badge: '悬停模式',
    },
    'ja': {
      fs: '全画面', exp: 'セーブを書き出す', imp: 'セーブを読み込む',
      ok: 'セーブを読み込み、ゲームを再起動しました', bad: '無効なセーブファイルです', saved: 'セーブを書き出しました',
      storage: '保存領域がいっぱいか無効です。進行状況が失われる可能性があります',
      lost: 'グラフィックスコンテキストが失われました',
      rotate: '横向きでお楽しみください', dismiss: '閉じる', err: 'エラーが発生しました', reload: '再読み込み', close: '閉じる',
      pause: 'メニュー', unhighlight: '選択解除',
      orient_auto: '画面回転：自動判定', orient_landscape: '画面回転：横固定', orient_portrait: '画面回転：縦固定',
      bigtext: '大きい説明文字', bigtext_on: '大きい説明文字 ON', bigtext_off: '大きい説明文字 OFF',
      mobile_layout: 'モバイルレイアウト', mobile_layout_on: 'モバイルレイアウト ON', mobile_layout_off: 'モバイルレイアウト OFF（デスクトップ）',
      dpr: '画質倍率', tabletop_exit: '全画面表示', tabletop_badge: 'ホバーモード',
    },
    'fr': {
      fs: 'Plein écran', exp: 'Exporter la sauvegarde', imp: 'Importer la sauvegarde',
      ok: 'Sauvegarde importée, jeu redémarré', bad: 'Fichier invalide, rien n’a été modifié', saved: 'Sauvegarde exportée',
      storage: 'Stockage plein ou bloqué : la progression risque d’être perdue',
      lost: 'Contexte graphique perdu',
      rotate: 'Tournez l’appareil pour une meilleure expérience', dismiss: 'Fermer', err: 'Une erreur est survenue', reload: 'Recharger', close: 'Fermer',
      pause: 'Menu', unhighlight: 'Désélectionner',
      orient_auto: 'Orientation : Auto intelligent', orient_landscape: 'Orientation : Paysage', orient_portrait: 'Orientation : Portrait',
      bigtext: 'Texte agrandi', bigtext_on: 'Texte agrandi ON', bigtext_off: 'Texte agrandi OFF',
      mobile_layout: 'Disposition mobile', mobile_layout_on: 'Disposition mobile ON', mobile_layout_off: 'Disposition mobile OFF (Bureau)',
      dpr: 'Qualité DPR', tabletop_exit: 'Plein écran', tabletop_badge: 'Mode posé',
    },
    'de': {
      fs: 'Vollbild', exp: 'Spielstand exportieren', imp: 'Spielstand importieren',
      ok: 'Spielstand importiert, Spiel neu gestartet', bad: 'Ungültige Datei – nichts wurde geändert', saved: 'Spielstand exportiert',
      storage: 'Speicher voll oder gesperrt – Fortschritt geht eventuell verloren',
      lost: 'Grafikkontext verloren',
      rotate: 'Gerät drehen für das beste Erlebnis', dismiss: 'Schließen', err: 'Es ist ein Fehler aufgetreten', reload: 'Neu laden', close: 'Schließen',
      pause: 'Menü', unhighlight: 'Auswahl aufheben',
      orient_auto: 'Ausrichtung: Smart Auto', orient_landscape: 'Ausrichtung: Quer', orient_portrait: 'Ausrichtung: Hoch',
      bigtext: 'Große Texte', bigtext_on: 'Große Texte AN', bigtext_off: 'Große Texte AUS',
      mobile_layout: 'Mobiles Layout', mobile_layout_on: 'Mobiles Layout AN', mobile_layout_off: 'Mobiles Layout AUS (Desktop)',
      dpr: 'Qualität DPR', tabletop_exit: 'Vollbild', tabletop_badge: 'Tischmodus',
    },
    'es': {
      fs: 'Pantalla completa', exp: 'Exportar partida', imp: 'Importar partida',
      ok: 'Partida importada, juego reiniciado', bad: 'Archivo no válido: no se cambió nada', saved: 'Partida exportada',
      storage: 'Almacenamiento lleno o bloqueado: se puede perder el progreso',
      lost: 'Contexto gráfico perdido',
      rotate: 'Gira el dispositivo para una mejor experiencia', dismiss: 'Cerrar', err: 'Algo salió mal', reload: 'Recargar', close: 'Cerrar',
      pause: 'Menú', unhighlight: 'Deseleccionar',
      orient_auto: 'Orientación: Auto inteligente', orient_landscape: 'Orientación: Horizontal', orient_portrait: 'Orientación: Vertical',
      bigtext: 'Texto grande', bigtext_on: 'Texto grande ON', bigtext_off: 'Texto grande OFF',
      mobile_layout: 'Diseño móvil', mobile_layout_on: 'Diseño móvil ON', mobile_layout_off: 'Diseño móvil OFF (Escritorio)',
      dpr: 'Calidad DPR', tabletop_exit: 'Pantalla completa', tabletop_badge: 'Modo mesa',
    },
  };

  function lang() {
    const n = (navigator.language || 'en').toLowerCase();
    if (n.startsWith('zh')) return 'zh-CN';
    for (const k of ['ja', 'fr', 'de', 'es']) if (n.startsWith(k)) return k;
    return 'en';
  }
  const T = (k) => (I18N[lang()] || I18N.en)[k] || I18N.en[k] || k;

  function el(tag, attrs, children) {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (k === 'text') e.textContent = v;
      else if (k === 'on') for (const [ev, fn] of Object.entries(v)) e.addEventListener(ev, fn);
      else e.setAttribute(k, v);
    }
    for (const c of children || []) e.appendChild(c);
    return e;
  }

  function mountRoot() {
    return document.getElementById('stage') || document.body;
  }

  function toast(msg) {
    const t = el('div', { class: 'atb-toast', text: msg });
    mountRoot().appendChild(t);
    setTimeout(() => t.classList.add('show'), 10);
    setTimeout(() => { t.classList.remove('show'); setTimeout(() => t.remove(), 400); }, 2600);
  }

  function shortStorageTag(rt) {
    const store = rt && rt.host && rt.host.fsStore;
    return (store && store.engine === 'sqlite') ? 'SQLite' : ((store && store.engine === 'localStorage') ? 'LocalStorage' : 'Memory');
  }

  /* ---------------------------------------------------------------- save export / import */
  function stamp() {
    const d = new Date(), p = (n) => String(n).padStart(2, '0');
    return d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + '_' + p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds());
  }

  function exportSave(rt) {
    const data = {};
    if (rt.host && rt.host.fsStore) for (const [k, v] of rt.host.fsStore.map.entries()) data[k] = v;
    const env = { game_id: GAME_ID, version: SAVE_VERSION, timestamp: new Date().toISOString(), data };
    const filename = GAME_ID + '_save_' + stamp() + '.json';
    const json = JSON.stringify(env);
    if (root.BalatroNative && typeof root.BalatroNative.exportSave === 'function') {
      try {
        root.BalatroNative.exportSave(filename, json);
        return;
      } catch (e) { /* fall through to browser download */ }
    }
    const blob = new Blob([json], { type: 'application/json' });
    const a = el('a', { href: URL.createObjectURL(blob), download: filename });
    document.body.appendChild(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 4000);
    toast(T('saved'));
  }

  /* Validate first, then replace the store atomically (SQLite transaction or backup rollback) and soft-restart the Lua VM. */
  function importSave(rt, text, restart) {
    let env;
    try { env = JSON.parse(text); } catch (e) { toast(T('bad')); return false; }
    if (!env || env.game_id !== GAME_ID || typeof env.data !== 'object' || env.data === null) { toast(T('bad')); return false; }
    for (const v of Object.values(env.data)) if (typeof v !== 'string') { toast(T('bad')); return false; }
    const store = rt.host.fsStore;
    if (typeof store.replaceAll === 'function') {
      if (!store.replaceAll(env.data)) { toast(T('bad')); return false; }
    } else {
      const backup = new Map(store.map);
      try {
        for (const k of Array.from(store.map.keys())) store.remove(k);
        for (const [k, v] of Object.entries(env.data)) store.set(k, v);
      } catch (e) {
        for (const k of Array.from(store.map.keys())) store.remove(k);
        for (const [k, v] of backup) store.set(k, v);
        toast(T('bad')); return false;
      }
    }
    toast(T('ok'));
    restart();
    return true;
  }

  function banner() {}

  /* ---------------------------------------------------------------- chrome */
  function buildChrome(rt, restart) {
    root.ATB_ON_NATIVE_IMPORT = (jsonText) => importSave(rt, String(jsonText || ''), restart);

    const file = el('input', { type: 'file', accept: '.json,application/json', style: 'display:none', on: { change: (e) => {
      const f = e.target.files && e.target.files[0]; if (!f) return;
      const r = new FileReader(); r.onload = () => importSave(rt, String(r.result), restart); r.readAsText(f); e.target.value = '';
    } } });
    const mk = (label, title, fn) => el('button', { class: 'atb-btn', text: label, title, 'aria-label': title, on: { click: fn } });

    const orientLabel = () => {
      const m = root.ATBFoldable ? root.ATBFoldable.state.orientationLock : 'auto';
      return T('orient_' + m);
    };
    const orientBtn = mk('↻', orientLabel(), () => {
      if (!root.ATBFoldable) return;
      const st = root.ATBFoldable.cycleOrientationLock();
      orientBtn.title = T('orient_' + st.orientationLock);
      orientBtn.setAttribute('aria-label', orientBtn.title);
      toast(orientBtn.title);
    });
    const bigTextBtn = mk('A+', T('bigtext'), () => {
      if (!root.ATBFoldable) return;
      const st = root.ATBFoldable.toggleMobileBigText();
      rt.setMobileUI(st.mobileBigText);
      bigTextBtn.classList.toggle('active', st.mobileBigText);
      toast(T(st.mobileBigText ? 'bigtext_on' : 'bigtext_off'));
    });
    const mobileLayoutBtn = mk('📱', T('mobile_layout'), () => {
      if (!root.ATBFoldable || typeof root.ATBFoldable.toggleMobileLayout !== 'function') return;
      const st = root.ATBFoldable.toggleMobileLayout();
      if (typeof rt.applyMobileLayout === 'function') rt.applyMobileLayout();
      mobileLayoutBtn.classList.toggle('active', !!st.mobileLayout);
      toast(T(st.mobileLayout ? 'mobile_layout_on' : 'mobile_layout_off'));
    });
    const dprBtn = mk('⚡', T('dpr'), () => {
      if (!root.ATBFoldable) return;
      const st = root.ATBFoldable.cycleDprCap();
      rt.fit(true);
      dprBtn.textContent = st.dprCap + '×';
      toast(T('dpr') + ': ' + st.dprCap + '×');
    });

    const syncButtons = () => {
      if (!root.ATBFoldable) return;
      const st = root.ATBFoldable.state;
      orientBtn.title = T('orient_' + st.orientationLock);
      orientBtn.setAttribute('aria-label', orientBtn.title);
      bigTextBtn.classList.toggle('active', !!st.mobileBigText);
      mobileLayoutBtn.classList.toggle('active', !!st.mobileLayout);
      dprBtn.textContent = st.dprCap + '×';
    };
    syncButtons();
    if (root.ATBFoldable) root.ATBFoldable.onChange(syncButtons);

    const fsBtn = mk('⛶', T('fs'), () => toggleFullscreen(document.documentElement));
    fsBtn.setAttribute('data-atb-fs-btn', '1');

    const tools = el('div', { class: 'atb-tools' }, [
      mk('⏸', T('pause'), () => rt.pressEscape()),
      mk('✕', T('unhighlight'), () => rt.unhighlightHand()),
      orientBtn,
      bigTextBtn,
      mobileLayoutBtn,
      dprBtn,
      fsBtn,
      mk('⬇', T('exp'), () => exportSave(rt)),
      mk('⬆', T('imp'), () => {
        if (root.BalatroNative && typeof root.BalatroNative.requestImportSave === 'function') {
          root.BalatroNative.requestImportSave();
        } else {
          file.click();
        }
      }),
    ]);
    const bar = el('div', { class: 'atb-bar' }, [
      tools,
      mk('⋯', '', () => { bar.classList.toggle('open'); }),
    ]);
    mountRoot().appendChild(bar); document.body.appendChild(file);
    setupAutoFullscreen(rt);
    return bar;
  }

  /* ---------------------------------------------------------------- Huawei foldable tabletop deck */
  function buildTabletopDeck(rt) {
    const existing = document.getElementById('tabletop-deck');
    if (existing) existing.remove();
    const stage = document.getElementById('stage') || document.body;
    const mkDeckBtn = (icon, label, fn) => el('button', { class: 'atb-deck-btn', on: { click: fn } }, [
      el('span', { class: 'atb-deck-icon', text: icon }),
      el('span', { class: 'atb-deck-label', text: label }),
    ]);
    const statusPill = el('div', { class: 'atb-deck-status', text: T('tabletop_badge') + ' · ' + shortStorageTag(rt) });
    const bigBtn = mkDeckBtn('A+', T('bigtext'), () => {
      if (!root.ATBFoldable) return;
      const st = root.ATBFoldable.toggleMobileBigText();
      rt.setMobileUI(st.mobileBigText);
      bigBtn.classList.toggle('active', st.mobileBigText);
      toast(T(st.mobileBigText ? 'bigtext_on' : 'bigtext_off'));
    });
    const deck = el('div', { id: 'tabletop-deck', class: 'atb-tabletop-deck', 'aria-label': T('tabletop_badge') }, [
      el('div', { class: 'atb-deck-grid' }, [
        mkDeckBtn('⏸', T('pause'), () => rt.pressEscape()),
        mkDeckBtn('✕', T('unhighlight'), () => rt.unhighlightHand()),
        bigBtn,
        mkDeckBtn('⛶', T('tabletop_exit'), () => {
          if (root.ATBFoldable) root.ATBFoldable.toggleTabletop();
        }),
      ]),
      statusPill,
    ]);
    const syncDeck = () => {
      statusPill.textContent = T('tabletop_badge') + ' · ' + shortStorageTag(rt);
      if (root.ATBFoldable) bigBtn.classList.toggle('active', !!root.ATBFoldable.state.mobileBigText);
    };
    syncDeck();
    if (root.ATBFoldable) root.ATBFoldable.onChange(syncDeck);
    stage.appendChild(deck);
    return deck;
  }

  let userExitedFs = false;

  function isFullscreen() {
    const d = document;
    return !!(d && (d.fullscreenElement || d.webkitFullscreenElement));
  }

  function requestFs(target) {
    const elTarget = target || (document && document.documentElement);
    if (!elTarget || isFullscreen()) return Promise.resolve(false);
    const fn = elTarget.requestFullscreen || elTarget.webkitRequestFullscreen;
    if (!fn) return Promise.resolve(false);
    const onGranted = () => {
      if (root.ATBFoldable && typeof root.ATBFoldable.setOrientationLock === 'function') {
        root.ATBFoldable.setOrientationLock(root.ATBFoldable.state.orientationLock);
      }
      return true;
    };
    try {
      const p = elTarget.requestFullscreen ? elTarget.requestFullscreen({ navigationUI: 'hide' }) : elTarget.webkitRequestFullscreen();
      if (p && typeof p.then === 'function') {
        return p.then(onGranted, () => false);
      }
      return Promise.resolve(onGranted());
    } catch (e) {
      try {
        const p2 = fn.call(elTarget);
        if (p2 && typeof p2.then === 'function') return p2.then(onGranted, () => false);
        return Promise.resolve(onGranted());
      } catch (err) {
        return Promise.resolve(false);
      }
    }
  }

  function toggleFullscreen(target) {
    const d = document;
    if (isFullscreen()) {
      userExitedFs = true;
      const exit = d.exitFullscreen || d.webkitExitFullscreen;
      if (exit) { try { const p = exit.call(d); if (p && typeof p.catch === 'function') p.catch(() => {}); } catch (e) { /* ignore */ } }
      return;
    }
    userExitedFs = false;
    requestFs(target || d.documentElement);
  }

  function setupAutoFullscreen(rt) {
    const st = root.ATBFoldable && root.ATBFoldable.state;
    if (!st || !st.isMobile || st.isNativeAndroid) return;
    const docEl = document && document.documentElement;
    if (!docEl || !(docEl.requestFullscreen || docEl.webkitRequestFullscreen)) return;

    let wasFs = isFullscreen();
    let attempts = 0;
    let inFlight = false;
    let bound = false;

    const removeListeners = () => {
      if (!bound || !root.removeEventListener) return;
      bound = false;
      root.removeEventListener('touchend', onGesture, true);
      root.removeEventListener('click', onGesture, true);
    };

    const onFsChange = () => {
      const nowFs = isFullscreen();
      if (wasFs && !nowFs) {
        userExitedFs = true;
        removeListeners();
      } else if (nowFs) {
        removeListeners();
      }
      wasFs = nowFs;
      if (root.ATBFoldable && typeof root.ATBFoldable.applyLayout === 'function') {
        root.ATBFoldable.applyLayout(true);
      }
      if (rt && typeof rt.fit === 'function') rt.fit(true);
    };

    const onGesture = (e) => {
      if (userExitedFs || isFullscreen()) { removeListeners(); return; }
      if (e && e.target && typeof e.target.closest === 'function' && e.target.closest('[data-atb-fs-btn]')) return;
      if (inFlight || attempts >= 4) return;
      inFlight = true;
      attempts++;
      requestFs(docEl).then((ok) => {
        inFlight = false;
        if (ok || isFullscreen() || attempts >= 4) {
          removeListeners();
          if (ok && rt && typeof rt.fit === 'function') rt.fit(true);
        }
      });
    };

    if (document.addEventListener) {
      document.addEventListener('fullscreenchange', onFsChange);
      document.addEventListener('webkitfullscreenchange', onFsChange);
    }

    // Attempt once on load (succeeds in permissive WebViews/kiosks); otherwise retry on first gesture.
    requestFs(docEl).then((ok) => {
      if (ok) {
        if (rt && typeof rt.fit === 'function') rt.fit(true);
        return;
      }
      if (!userExitedFs && !isFullscreen() && !bound && root.addEventListener) {
        bound = true;
        root.addEventListener('touchend', onGesture, { capture: true, passive: true });
        root.addEventListener('click', onGesture, { capture: true, passive: true });
      }
    });
  }

  function orientationHint() {
    const h = el('div', { class: 'atb-rotate', text: '📱↻ ' + T('rotate'), on: { click: () => h.remove() } });
    document.body.appendChild(h);
    const upd = () => {
      if (!h.isConnected) return;
      const show = root.ATBFoldable && typeof root.ATBFoldable.shouldShowRotateHint === 'function'
        ? root.ATBFoldable.shouldShowRotateHint()
        : false;
      h.style.display = show ? 'block' : 'none';
    };
    window.addEventListener('resize', upd);
    if (root.ATBFoldable && typeof root.ATBFoldable.onChange === 'function') root.ATBFoldable.onChange(upd);
    upd();
  }

  function errorOverlay(e) {
    const m = el('div', { class: 'atb-modal', style: 'background:#000d' }, [
      el('div', { class: 'atb-card' }, [
        el('div', { class: 'atb-title', text: '⚠ ' + T('err') }),
        el('pre', { text: String(e && e.message || e).slice(0, 1200) }),
        el('button', { text: T('reload'), on: { click: () => location.reload() } }),
      ]),
    ]);
    mountRoot().appendChild(m);
  }

  ATB.ui = { buildChrome, buildTabletopDeck, setupAutoFullscreen, orientationHint, errorOverlay, banner, exportSave, importSave, toast, T };
})(typeof window !== 'undefined' ? window : globalThis);
