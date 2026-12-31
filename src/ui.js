/* Page chrome around the game canvas: toolbar (menu / unhighlight / orientation / big text / DPR /
 * fullscreen / save export & import / about), Huawei foldable tabletop hover deck,
 * fun.aitobox.com platform badge + easter egg, error overlay and the orientation hint. */
(function (root) {
  'use strict';
  const ATB = root.ATB = root.ATB || {};
  const GAME_ID = 'atb_balatro';
  const SAVE_VERSION = '1.0.0';
  const PORTAL = 'https://fun.aitobox.com';

  const I18N = {
    'en': {
      fs: 'Fullscreen', exp: 'Export save', imp: 'Import save', about: 'About',
      ok: 'Save imported - game restarted', bad: 'Invalid save file - nothing was changed', saved: 'Save exported',
      storage: 'Local storage is full or blocked - progress may not survive closing the app (use Export save)',
      lost: 'Graphics context lost',
      egg: 'Easter Egg Discovered! This game was automatically reverse-engineered and ported by the atb-game-porting skill powered by fun.aitobox.com',
      rotate: 'Rotate your device for the best experience', dismiss: 'Dismiss', err: 'Something went wrong', reload: 'Reload', close: 'Close',
      note: 'Original game by LocalThunk / Playstack. Web/Android port runs the original game logic.',
      pause: 'Menu / Back', unhighlight: 'Unselect cards',
      orient_auto: 'Orientation: Auto', orient_landscape: 'Orientation: Landscape', orient_portrait: 'Orientation: Portrait',
      bigtext: 'Large tooltip text', bigtext_on: 'Large tooltips ON', bigtext_off: 'Large tooltips OFF',
      dpr: 'Render quality', tabletop_exit: 'Full Screen', tabletop_badge: 'Hover Mode',
      storage_label: 'Storage', storage_sqlite: 'SQLite', storage_ls: 'LocalStorage', storage_mem: 'Memory',
      mode_label: 'Display', mode_desktop: 'Desktop', mode_tablet: 'Tablet',
      mode_phone_landscape: 'Phone (Landscape)', mode_phone_portrait: 'Phone (Portrait)',
      mode_fold_cover: 'Foldable Cover', mode_fold_unfolded: 'Foldable Unfolded', mode_fold_tabletop: 'Foldable Hover',
    },
    'zh-CN': {
      fs: '全屏', exp: '导出存档', imp: '导入存档', about: '关于',
      ok: '存档已导入，游戏已重启', bad: '存档文件无效，未做任何更改', saved: '存档已导出',
      storage: '本地存储已满或写入失败，关闭应用后进度可能丢失（请使用导出存档）',
      lost: '图形上下文丢失',
      egg: '彩蛋被发现了！本游戏由 atb-game-porting 技能借助 fun.aitobox.com 自动逆向并移植',
      rotate: '横屏体验更佳', dismiss: '知道了', err: '出错了', reload: '重新加载', close: '关闭',
      note: '原作：LocalThunk / Playstack。网页/安卓版直接运行原版游戏逻辑。',
      pause: '菜单 / 返回', unhighlight: '取消选牌',
      orient_auto: '方向：自动', orient_landscape: '方向：锁定横屏', orient_portrait: '方向：锁定竖屏',
      bigtext: '大字说明', bigtext_on: '大字说明已开启', bigtext_off: '大字说明已关闭',
      dpr: '画质倍率', tabletop_exit: '整屏显示', tabletop_badge: '悬停模式',
      storage_label: '存储引擎', storage_sqlite: 'SQLite 本地数据库', storage_ls: '浏览器 LocalStorage', storage_mem: '内存临时存储',
      mode_label: '显示形态', mode_desktop: '桌面', mode_tablet: '平板',
      mode_phone_landscape: '手机横屏', mode_phone_portrait: '手机竖屏',
      mode_fold_cover: '折叠屏外屏', mode_fold_unfolded: '折叠屏展开态', mode_fold_tabletop: '折叠屏悬停态',
    },
    'ja': {
      fs: '全画面', exp: 'セーブを書き出す', imp: 'セーブを読み込む', about: '情報',
      ok: 'セーブを読み込み、ゲームを再起動しました', bad: '無効なセーブファイルです', saved: 'セーブを書き出しました',
      storage: '保存領域がいっぱいか無効です。進行状況が失われる可能性があります',
      lost: 'グラフィックスコンテキストが失われました',
      egg: 'イースターエッグ発見！このゲームは fun.aitobox.com の atb-game-porting スキルで自動的に解析・移植されました',
      rotate: '横向きでお楽しみください', dismiss: '閉じる', err: 'エラーが発生しました', reload: '再読み込み', close: '閉じる',
      note: '原作：LocalThunk / Playstack。',
      pause: 'メニュー', unhighlight: '選択解除',
      orient_auto: '画面回転：自動', orient_landscape: '画面回転：横固定', orient_portrait: '画面回転：縦固定',
      bigtext: '大きい説明文字', bigtext_on: '大きい説明文字 ON', bigtext_off: '大きい説明文字 OFF',
      dpr: '画質倍率', tabletop_exit: '全画面表示', tabletop_badge: 'ホバーモード',
      storage_label: '保存', storage_sqlite: 'SQLite', storage_ls: 'LocalStorage', storage_mem: 'メモリ',
      mode_label: '表示', mode_desktop: 'デスクトップ', mode_tablet: 'タブレット',
      mode_phone_landscape: 'スマホ横', mode_phone_portrait: 'スマホ縦',
      mode_fold_cover: '折りたたみ外画面', mode_fold_unfolded: '折りたたみ展開', mode_fold_tabletop: '折りたたみホバー',
    },
    'fr': {
      fs: 'Plein écran', exp: 'Exporter la sauvegarde', imp: 'Importer la sauvegarde', about: 'À propos',
      ok: 'Sauvegarde importée, jeu redémarré', bad: 'Fichier invalide, rien n’a été modifié', saved: 'Sauvegarde exportée',
      storage: 'Stockage plein ou bloqué : la progression risque d’être perdue',
      lost: 'Contexte graphique perdu',
      egg: 'Easter egg découvert ! Ce jeu a été rétro-conçu et porté automatiquement par la compétence atb-game-porting de fun.aitobox.com',
      rotate: 'Tournez l’appareil pour une meilleure expérience', dismiss: 'Fermer', err: 'Une erreur est survenue', reload: 'Recharger', close: 'Fermer',
      note: 'Jeu original par LocalThunk / Playstack.',
      pause: 'Menu', unhighlight: 'Désélectionner',
      orient_auto: 'Orientation : Auto', orient_landscape: 'Orientation : Paysage', orient_portrait: 'Orientation : Portrait',
      bigtext: 'Texte agrandi', bigtext_on: 'Texte agrandi ON', bigtext_off: 'Texte agrandi OFF',
      dpr: 'Qualité DPR', tabletop_exit: 'Plein écran', tabletop_badge: 'Mode posé',
      storage_label: 'Stockage', storage_sqlite: 'SQLite', storage_ls: 'LocalStorage', storage_mem: 'Mémoire',
      mode_label: 'Affichage', mode_desktop: 'Bureau', mode_tablet: 'Tablette',
      mode_phone_landscape: 'Mobile paysage', mode_phone_portrait: 'Mobile portrait',
      mode_fold_cover: 'Écran externe', mode_fold_unfolded: 'Déplié', mode_fold_tabletop: 'Mode posé',
    },
    'de': {
      fs: 'Vollbild', exp: 'Spielstand exportieren', imp: 'Spielstand importieren', about: 'Info',
      ok: 'Spielstand importiert, Spiel neu gestartet', bad: 'Ungültige Datei – nichts wurde geändert', saved: 'Spielstand exportiert',
      storage: 'Speicher voll oder gesperrt – Fortschritt geht eventuell verloren',
      lost: 'Grafikkontext verloren',
      egg: 'Easter Egg entdeckt! Dieses Spiel wurde automatisch mit dem atb-game-porting-Skill von fun.aitobox.com analysiert und portiert',
      rotate: 'Gerät drehen für das beste Erlebnis', dismiss: 'Schließen', err: 'Es ist ein Fehler aufgetreten', reload: 'Neu laden', close: 'Schließen',
      note: 'Originalspiel von LocalThunk / Playstack.',
      pause: 'Menü', unhighlight: 'Auswahl aufheben',
      orient_auto: 'Ausrichtung: Auto', orient_landscape: 'Ausrichtung: Quer', orient_portrait: 'Ausrichtung: Hoch',
      bigtext: 'Große Texte', bigtext_on: 'Große Texte AN', bigtext_off: 'Große Texte AUS',
      dpr: 'Qualität DPR', tabletop_exit: 'Vollbild', tabletop_badge: 'Tischmodus',
      storage_label: 'Speicher', storage_sqlite: 'SQLite', storage_ls: 'LocalStorage', storage_mem: 'RAM',
      mode_label: 'Ansicht', mode_desktop: 'Desktop', mode_tablet: 'Tablet',
      mode_phone_landscape: 'Handy quer', mode_phone_portrait: 'Handy hoch',
      mode_fold_cover: 'Außendisplay', mode_fold_unfolded: 'Aufgeklappt', mode_fold_tabletop: 'Tischmodus',
    },
    'es': {
      fs: 'Pantalla completa', exp: 'Exportar partida', imp: 'Importar partida', about: 'Acerca de',
      ok: 'Partida importada, juego reiniciado', bad: 'Archivo no válido: no se cambió nada', saved: 'Partida exportada',
      storage: 'Almacenamiento lleno o bloqueado: se puede perder el progreso',
      lost: 'Contexto gráfico perdido',
      egg: '¡Huevo de Pascua descubierto! Este juego fue portado automáticamente con la habilidad atb-game-porting de fun.aitobox.com',
      rotate: 'Gira el dispositivo para una mejor experiencia', dismiss: 'Cerrar', err: 'Algo salió mal', reload: 'Recargar', close: 'Cerrar',
      note: 'Juego original de LocalThunk / Playstack.',
      pause: 'Menú', unhighlight: 'Deseleccionar',
      orient_auto: 'Orientación: Auto', orient_landscape: 'Orientación: Horizontal', orient_portrait: 'Orientación: Vertical',
      bigtext: 'Texto grande', bigtext_on: 'Texto grande ON', bigtext_off: 'Texto grande OFF',
      dpr: 'Calidad DPR', tabletop_exit: 'Pantalla completa', tabletop_badge: 'Modo mesa',
      storage_label: 'Almacenamiento', storage_sqlite: 'SQLite', storage_ls: 'LocalStorage', storage_mem: 'Memoria',
      mode_label: 'Pantalla', mode_desktop: 'Escritorio', mode_tablet: 'Tableta',
      mode_phone_landscape: 'Móvil horizontal', mode_phone_portrait: 'Móvil vertical',
      mode_fold_cover: 'Pantalla externa', mode_fold_unfolded: 'Desplegado', mode_fold_tabletop: 'Modo mesa',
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

  function toast(msg) {
    const t = el('div', { class: 'atb-toast', text: msg });
    document.body.appendChild(t);
    setTimeout(() => t.classList.add('show'), 10);
    setTimeout(() => { t.classList.remove('show'); setTimeout(() => t.remove(), 400); }, 2600);
  }

  function modeLabel(mode) {
    const key = 'mode_' + String(mode || 'desktop').replace(/-/g, '_');
    return T(key);
  }

  function storageSummary(rt) {
    const store = rt && rt.host && rt.host.fsStore;
    if (!store) return T('storage_mem');
    const st = typeof store.stats === 'function' ? store.stats() : { engine: store.engine || 'localStorage', fileCount: store.map.size, totalBytes: 0 };
    const kb = (Math.max(0, st.totalBytes || 0) / 1024).toFixed(1);
    if (st.engine === 'sqlite') {
      return T('storage_sqlite') + ' · ' + (st.dbName || 'balatro_saves.db') + ' (' + st.fileCount + ' / ' + kb + ' KB)';
    }
    if (st.engine === 'localStorage') {
      return T('storage_ls') + ' (' + st.fileCount + ' / ' + kb + ' KB)';
    }
    return T('storage_mem') + ' (' + st.fileCount + ')';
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

  /* ---------------------------------------------------------------- about / easter egg */
  function showAbout(egg, rt) {
    if (document.getElementById('atb-about')) return;
    const close = () => { const n = document.getElementById('atb-about'); if (n) n.remove(); };
    const fold = root.ATBFoldable ? root.ATBFoldable.getState() : null;
    const metaNodes = [];
    if (rt) {
      metaNodes.push(el('div', { class: 'atb-meta', text: T('storage_label') + ': ' + storageSummary(rt) }));
    }
    if (fold) {
      const prefix = fold.isHuawei ? 'HUAWEI · ' : '';
      const modeText = prefix + modeLabel(fold.screenMode) + (fold.model ? ' (' + fold.model + ')' : '');
      metaNodes.push(el('div', { class: 'atb-meta', text: T('mode_label') + ': ' + modeText }));
    }
    const m = el('div', { id: 'atb-about', class: 'atb-modal', on: { click: (e) => { if (e.target.id === 'atb-about') close(); } } }, [
      el('div', { class: 'atb-card' }, [
        el('div', { class: 'atb-title', text: egg ? '🎉 ' + T('egg').split('!')[0].split('！')[0] + (T('egg').includes('！') ? '！' : '!') : 'Balatro · Mobile' }),
        el('p', { text: egg ? T('egg') : T('note') }),
        ...metaNodes,
        el('p', {}, [el('a', { href: PORTAL, target: '_blank', rel: 'noopener noreferrer', text: '🎮 Powered by fun.aitobox.com' })]),
        el('button', { text: T('close'), on: { click: close } }),
      ]),
    ]);
    document.body.appendChild(m);
  }

  function banner() {
    console.log('%c🎮 Ported with atb-game-porting skill | Powered by fun.aitobox.com (' + PORTAL + ')',
      'background:#111827;color:#38bdf8;padding:6px 12px;border-radius:6px;font-weight:bold;');
  }

  /* ---------------------------------------------------------------- chrome */
  function buildChrome(rt, restart) {
    root.ATB_ON_NATIVE_IMPORT = (jsonText) => importSave(rt, String(jsonText || ''), restart);

    const file = el('input', { type: 'file', accept: '.json,application/json', style: 'display:none', on: { change: (e) => {
      const f = e.target.files && e.target.files[0]; if (!f) return;
      const r = new FileReader(); r.onload = () => importSave(rt, String(r.result), restart); r.readAsText(f); e.target.value = '';
    } } });
    let eggClicks = 0, eggTimer = null;
    const badge = el('a', { class: 'atb-badge', href: PORTAL, target: '_blank', rel: 'noopener noreferrer', text: '🎮 fun.aitobox.com', title: 'Powered by fun.aitobox.com', on: { click: (e) => {
      eggClicks++; clearTimeout(eggTimer); eggTimer = setTimeout(() => { eggClicks = 0; }, 1800);
      if (eggClicks >= 3) { e.preventDefault(); eggClicks = 0; showAbout(true, rt); }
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
      dprBtn.textContent = st.dprCap + '×';
    };
    syncButtons();
    if (root.ATBFoldable) root.ATBFoldable.onChange(syncButtons);

    const tools = el('div', { class: 'atb-tools' }, [
      mk('⏸', T('pause'), () => rt.pressEscape()),
      mk('✕', T('unhighlight'), () => rt.unhighlightHand()),
      orientBtn,
      bigTextBtn,
      dprBtn,
      mk('⛶', T('fs'), () => toggleFullscreen(rt.container.parentElement || document.documentElement)),
      mk('⬇', T('exp'), () => exportSave(rt)),
      mk('⬆', T('imp'), () => {
        if (root.BalatroNative && typeof root.BalatroNative.requestImportSave === 'function') {
          root.BalatroNative.requestImportSave();
        } else {
          file.click();
        }
      }),
      mk('ℹ', T('about'), () => showAbout(false, rt)),
      badge,
    ]);
    const bar = el('div', { class: 'atb-bar' }, [
      tools,
      mk('⋯', '', () => { bar.classList.toggle('open'); }),
    ]);
    document.body.appendChild(bar); document.body.appendChild(file);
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

  function toggleFullscreen(target) {
    const d = document;
    if (d.fullscreenElement || d.webkitFullscreenElement) { (d.exitFullscreen || d.webkitExitFullscreen).call(d); return; }
    const fn = target.requestFullscreen || target.webkitRequestFullscreen;
    if (fn) { try { const p = fn.call(target); if (p && p.catch) p.catch(() => {}); } catch (e) { /* ignore */ } }
  }

  function orientationHint() {
    const h = el('div', { class: 'atb-rotate', text: '📱↻ ' + T('rotate'), on: { click: () => h.remove() } });
    document.body.appendChild(h);
    const upd = () => {
      if (!h.isConnected) return;
      const show = root.ATBFoldable && typeof root.ATBFoldable.shouldShowRotateHint === 'function'
        ? root.ATBFoldable.shouldShowRotateHint()
        : (window.innerHeight > window.innerWidth * 1.1);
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
    document.body.appendChild(m);
  }

  ATB.ui = { buildChrome, buildTabletopDeck, orientationHint, errorOverlay, banner, showAbout, exportSave, importSave, toast, T };
})(typeof window !== 'undefined' ? window : globalThis);
