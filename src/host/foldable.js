/* Mobile & Huawei foldable screen adaptation manager.
 * Detects screen posture (Mate X / X3 / X5 / X6 square inner screen, 21:9 cover screen,
 * Pocket / Mate XT tri-fold, tabletop hover mode), syncs native WindowInsets cutouts & hinge bounds
 * into CSS custom properties, automatically enables landscape for regular narrow phones while
 * keeping Huawei foldables free-orientation, and persists mobile display preferences. */
(function (root) {
  'use strict';

  const PREF_KEY = 'atb_mobile_prefs';
  const DPR_CHOICES = [1, 1.5, 2, 3];
  const ORIENT_CHOICES = ['auto', 'landscape', 'portrait'];
  const MOBILE_LAYOUT_CHOICES = ['auto', 'on', 'off'];
  const HUAWEI_FOLD_MODEL_RE = /(mate\s*x|pocket|pura\s*x|\b(tah|tet|pal|alt|icl|grl|vli|bal|lem|ver|tsp|psd)-)/i;

  function readPrefStorage() {
    try {
      if (root.BalatroNative && typeof root.BalatroNative.getPref === 'function') {
        const raw = root.BalatroNative.getPref(PREF_KEY);
        if (raw) return JSON.parse(raw);
      }
    } catch (e) { /* fallback to localStorage */ }
    try {
      if (root.localStorage) {
        const raw = root.localStorage.getItem(PREF_KEY);
        if (raw) return JSON.parse(raw);
      }
    } catch (e) { /* ignore */ }
    return {};
  }

  function writePrefStorage(prefs) {
    const raw = JSON.stringify(prefs);
    try {
      if (root.BalatroNative && typeof root.BalatroNative.setPref === 'function') {
        root.BalatroNative.setPref(PREF_KEY, raw);
      }
    } catch (e) { /* ignore */ }
    try {
      if (root.localStorage) root.localStorage.setItem(PREF_KEY, raw);
    } catch (e) { /* ignore */ }
  }

  function isHuaweiFoldableModel(manufacturer, model, ua) {
    const m = String(manufacturer || '');
    const d = String(model || '');
    const u = String(ua || '');
    const huaweiBrand = /HUAWEI|HONOR/i.test(m) || /HUAWEI|HarmonyOS|HMSCore|HONOR/i.test(u);
    if (!huaweiBrand) return false;
    return HUAWEI_FOLD_MODEL_RE.test(d) || HUAWEI_FOLD_MODEL_RE.test(u);
  }

  function detectBasicEnv() {
    const isNativeAndroid = !!root.BalatroNative;
    const ua = (root.navigator && root.navigator.userAgent) || '';
    const maxTouch = (root.navigator && root.navigator.maxTouchPoints) || 0;
    const isTouch = ('ontouchstart' in root) || maxTouch > 0;
    const sw = (root.screen && root.screen.width) || root.innerWidth || 1280;
    const sh = (root.screen && root.screen.height) || root.innerHeight || 720;
    const vw = root.innerWidth || (root.document && root.document.documentElement && root.document.documentElement.clientWidth) || sw;
    const vh = root.innerHeight || (root.document && root.document.documentElement && root.document.documentElement.clientHeight) || sh;
    const isMobile = isNativeAndroid
      || (isTouch && (Math.min(vw, vh) <= 1024 || Math.min(sw, sh) <= 1024))
      || /Android|iPhone|iPad|Mobile|HarmonyOS|HMSCore/i.test(ua);
    let manufacturer = '';
    let model = '';
    try {
      if (root.BalatroNative && typeof root.BalatroNative.getDeviceInfoJson === 'function') {
        const info = JSON.parse(root.BalatroNative.getDeviceInfoJson() || '{}');
        manufacturer = info.manufacturer || '';
        model = info.model || '';
      }
    } catch (e) { /* ignore */ }
    const isHuawei = /HUAWEI|HONOR/i.test(manufacturer) || /HUAWEI|HarmonyOS|HMSCore|HONOR/i.test(ua);
    return { isNativeAndroid, isTouch, isMobile, isHuawei, manufacturer, model, ua };
  }

  function normalizeInsets(raw) {
    const src = raw && typeof raw === 'object' ? raw : {};
    return {
      top: Math.max(0, Math.round(Number(src.top) || 0)),
      right: Math.max(0, Math.round(Number(src.right) || 0)),
      bottom: Math.max(0, Math.round(Number(src.bottom) || 0)),
      left: Math.max(0, Math.round(Number(src.left) || 0)),
    };
  }

  function normalizeHingeRect(raw) {
    if (!raw || typeof raw !== 'object') return null;
    const top = Math.max(0, Math.round(Number(raw.top) || 0));
    const bottom = Math.max(top, Math.round(Number(raw.bottom) || top));
    const left = Math.max(0, Math.round(Number(raw.left) || 0));
    const right = Math.max(left, Math.round(Number(raw.right) || left));
    const width = Math.max(0, Math.round(Number(raw.width) || (right - left)));
    const height = Math.max(0, Math.round(Number(raw.height) || (bottom - top)));
    return { left, top, right, bottom, width, height };
  }

  const baseEnv = detectBasicEnv();
  const savedPrefs = readPrefStorage() || {};

  const prefs = {
    tabletopEnabled: typeof savedPrefs.tabletopEnabled === 'boolean' ? savedPrefs.tabletopEnabled : true,
    orientationLock: ORIENT_CHOICES.includes(savedPrefs.orientationLock) ? savedPrefs.orientationLock : 'auto',
    dprUserSet: savedPrefs.dprUserSet === true,
    dprCap: (savedPrefs.dprUserSet === true && DPR_CHOICES.includes(savedPrefs.dprCap)) ? savedPrefs.dprCap : 3,
    mobileBigText: typeof savedPrefs.mobileBigText === 'boolean' ? savedPrefs.mobileBigText : baseEnv.isMobile,
    mobileLayoutMode: MOBILE_LAYOUT_CHOICES.includes(savedPrefs.mobileLayoutMode)
      ? savedPrefs.mobileLayoutMode
      : (root.ATB_MOBILE_PAGE ? 'on' : 'auto'),
  };

  const telemetry = {
    posture: 'NORMAL',             // NORMAL | FLAT | HALF_OPENED
    hingeOrientation: 'NONE',      // NONE | HORIZONTAL | VERTICAL
    hingeRect: null,
    insets: { top: 0, right: 0, bottom: 0, left: 0 },
    manufacturer: baseEnv.manufacturer,
    model: baseEnv.model,
  };

  const listeners = new Set();
  let currentState = null;
  let settleTimer = null;
  let initialized = false;
  let lastAppliedOrientation = null;
  let gestureRetryBound = false;

  function computeState() {
    const env = detectBasicEnv();
    const manufacturer = telemetry.manufacturer || env.manufacturer || '';
    const model = telemetry.model || env.model || '';
    const isHuawei = env.isHuawei || /HUAWEI|HONOR/i.test(manufacturer);
    const w = Math.max(1, Math.round(root.innerWidth || (root.document && root.document.documentElement && root.document.documentElement.clientWidth) || 1280));
    const h = Math.max(1, Math.round(root.innerHeight || (root.document && root.document.documentElement && root.document.documentElement.clientHeight) || 720));
    const minDim = Math.min(w, h);
    const ratio = w / h;
    const posture = telemetry.posture || 'NORMAL';
    const hingeOrientation = telemetry.hingeOrientation || 'NONE';
    const hingeRect = telemetry.hingeRect;

    let screenMode = 'desktop';
    if (
      posture === 'HALF_OPENED'
      && hingeOrientation === 'HORIZONTAL'
      && hingeRect
      && hingeRect.top >= 120
      && prefs.tabletopEnabled
    ) {
      screenMode = 'fold-tabletop';
    } else if (
      ((posture === 'FLAT' || posture === 'HALF_OPENED') && minDim >= 520)
      || (env.isMobile && minDim >= 520 && ratio >= 0.68 && ratio <= 1.50)
    ) {
      screenMode = 'fold-unfolded';
    } else if (env.isMobile && ratio < 0.52) {
      screenMode = 'fold-cover';
    } else if (env.isMobile && ratio < 0.85) {
      screenMode = 'phone-portrait';
    } else if (env.isMobile && minDim < 560) {
      screenMode = 'phone-landscape';
    } else if (env.isMobile) {
      screenMode = 'tablet';
    }

    const isFoldableDevice = (posture !== 'NORMAL')
      || screenMode === 'fold-unfolded'
      || screenMode === 'fold-tabletop'
      || (isHuawei && isHuaweiFoldableModel(manufacturer, model, env.ua));

    // Rotation-invariant: uses minDim (< 520), never w < h, so locking landscape never oscillates.
    const autoLandscapeRecommended = !!(
      env.isMobile
      && screenMode !== 'fold-unfolded'
      && screenMode !== 'fold-tabletop'
      && screenMode !== 'tablet'
      && !(isHuawei && isFoldableDevice)
      && minDim < 520
    );

    const cssRotatedLandscape = !!(
      !env.isNativeAndroid
      && ratio < 0.85
      && prefs.orientationLock !== 'portrait'
      && (autoLandscapeRecommended || prefs.orientationLock === 'landscape')
    );

    const mobileLayout = prefs.mobileLayoutMode === 'on'
      ? true
      : (prefs.mobileLayoutMode === 'off'
        ? false
        : !!(env.isMobile || (minDim <= 840 && ratio <= 1.25) || (h <= 640 && ratio > 1.80)));

    currentState = {
      isNativeAndroid: env.isNativeAndroid,
      isTouch: env.isTouch,
      isMobile: env.isMobile,
      mobileLayout,
      mobileLayoutMode: prefs.mobileLayoutMode,
      isHuawei,
      isFoldableDevice,
      autoLandscapeRecommended,
      cssRotatedLandscape,
      manufacturer,
      model,
      width: w,
      height: h,
      minDim,
      ratio,
      posture,
      hingeOrientation,
      hingeRect,
      insets: { ...telemetry.insets },
      screenMode,
      tabletopEnabled: prefs.tabletopEnabled,
      orientationLock: prefs.orientationLock,
      dprCap: Math.max(3, Math.max(1, root.devicePixelRatio || 1)),
      mobileBigText: mobileLayout,
    };
    return currentState;
  }

  function shouldShowRotateHint(st) {
    const s = st || currentState || computeState();
    if (s.cssRotatedLandscape) return false;
    return !!(
      s.autoLandscapeRecommended
      && s.orientationLock !== 'portrait'
      && s.ratio < 0.85
    );
  }

  function emit(st) {
    for (const fn of listeners) {
      try { fn(st); } catch (e) { /* keep other listeners alive */ }
    }
  }

  function tryBrowserOrientation(target) {
    try {
      const ori = root.screen && root.screen.orientation;
      if (!ori) return;
      if (target === 'auto') {
        if (typeof ori.unlock === 'function') ori.unlock();
      } else {
        const lockMode = target === 'portrait' ? 'portrait' : 'landscape';
        if (typeof ori.lock === 'function') {
          const p = ori.lock(lockMode);
          if (p && typeof p.catch === 'function') p.catch(() => {});
        }
      }
    } catch (e) { /* browsers often block orientation lock outside fullscreen/gesture */ }
  }

  function bindAutoLandscapeGestureRetry() {
    if (gestureRetryBound || !root.addEventListener) return;
    gestureRetryBound = true;
    const retry = () => {
      if (lastAppliedOrientation === 'auto-landscape') {
        tryBrowserOrientation('auto-landscape');
      }
      root.removeEventListener('pointerdown', retry, true);
      root.removeEventListener('touchstart', retry, true);
      gestureRetryBound = false;
    };
    root.addEventListener('pointerdown', retry, true);
    root.addEventListener('touchstart', retry, true);
  }

  function applyEffectiveOrientation(st, force) {
    const s = st || currentState || computeState();
    let target = 'auto';
    if (prefs.orientationLock === 'landscape') {
      target = 'landscape';
    } else if (prefs.orientationLock === 'portrait') {
      target = 'portrait';
    } else if (s.autoLandscapeRecommended) {
      target = 'auto-landscape';
    }

    if (!force && target === lastAppliedOrientation) return target;
    lastAppliedOrientation = target;

    if (root.BalatroNative && typeof root.BalatroNative.setOrientation === 'function') {
      try {
        root.BalatroNative.setOrientation(target);
        return target;
      } catch (e) { /* fallback to browser API */ }
    }

    tryBrowserOrientation(target);
    if (target === 'auto-landscape') bindAutoLandscapeGestureRetry();
    return target;
  }

  function applyLayout(notify = true) {
    const st = computeState();
    const docEl = root.document && root.document.documentElement;
    if (docEl) {
      docEl.dataset.screenMode = st.screenMode;
      docEl.dataset.posture = st.posture;
      docEl.dataset.hinge = st.hingeOrientation;
      docEl.dataset.mobile = st.isMobile ? '1' : '0';
      docEl.dataset.mobileLayout = st.mobileLayout ? '1' : '0';
      docEl.dataset.cssRotate = st.cssRotatedLandscape ? '1' : '0';
      docEl.dataset.huawei = st.isHuawei ? '1' : '0';
      docEl.dataset.foldable = st.isFoldableDevice ? '1' : '0';

      const style = docEl.style;
      style.setProperty('--atb-safe-top', st.insets.top + 'px');
      style.setProperty('--atb-safe-right', st.insets.right + 'px');
      style.setProperty('--atb-safe-bottom', st.insets.bottom + 'px');
      style.setProperty('--atb-safe-left', st.insets.left + 'px');

      if (st.screenMode === 'fold-tabletop' && st.hingeRect) {
        style.setProperty('--atb-hinge-top', st.hingeRect.top + 'px');
        style.setProperty('--atb-hinge-bottom', st.hingeRect.bottom + 'px');
        style.setProperty('--atb-hinge-height', st.hingeRect.height + 'px');
      } else {
        style.removeProperty('--atb-hinge-top');
        style.removeProperty('--atb-hinge-bottom');
        style.removeProperty('--atb-hinge-height');
      }
    }
    applyEffectiveOrientation(st, false);
    if (notify) emit(st);
    return st;
  }

  function setOrientationLock(mode) {
    const next = ORIENT_CHOICES.includes(mode) ? mode : 'auto';
    prefs.orientationLock = next;
    writePrefStorage(prefs);
    const st = applyLayout(true);
    applyEffectiveOrientation(st, true);
    return st;
  }

  function cycleOrientationLock() {
    const idx = ORIENT_CHOICES.indexOf(prefs.orientationLock);
    return setOrientationLock(ORIENT_CHOICES[(idx + 1) % ORIENT_CHOICES.length]);
  }

  function toggleTabletop() {
    prefs.tabletopEnabled = !prefs.tabletopEnabled;
    writePrefStorage(prefs);
    return applyLayout(true);
  }

  function cycleDprCap() {
    const idx = DPR_CHOICES.indexOf(prefs.dprCap);
    prefs.dprCap = DPR_CHOICES[(idx + 1) % DPR_CHOICES.length];
    prefs.dprUserSet = true;
    writePrefStorage(prefs);
    return applyLayout(true);
  }

  function toggleMobileBigText() {
    prefs.mobileBigText = !prefs.mobileBigText;
    writePrefStorage(prefs);
    return applyLayout(true);
  }

  function toggleMobileLayout() {
    const cur = (currentState || computeState()).mobileLayout;
    prefs.mobileLayoutMode = cur ? 'off' : 'on';
    writePrefStorage(prefs);
    return applyLayout(true);
  }

  function onFoldState(payload) {
    let data = payload;
    if (typeof payload === 'string') {
      try { data = JSON.parse(payload); } catch (e) { return; }
    }
    if (!data || typeof data !== 'object') return;
    if (typeof data.posture === 'string') telemetry.posture = data.posture;
    if (typeof data.hingeOrientation === 'string') telemetry.hingeOrientation = data.hingeOrientation;
    if ('hingeRect' in data) telemetry.hingeRect = normalizeHingeRect(data.hingeRect);
    if (data.insets) telemetry.insets = normalizeInsets(data.insets);
    if (typeof data.manufacturer === 'string') telemetry.manufacturer = data.manufacturer;
    if (typeof data.model === 'string') telemetry.model = data.model;

    const st = applyLayout(true);
    clearTimeout(settleTimer);
    settleTimer = setTimeout(() => { applyLayout(true); }, 160);
    return st;
  }

  function onChange(fn) {
    if (typeof fn !== 'function') return () => {};
    listeners.add(fn);
    return () => { listeners.delete(fn); };
  }

  function init() {
    if (initialized) return applyLayout(false);
    initialized = true;
    applyLayout(false);
    const onResize = () => {
      applyLayout(true);
      clearTimeout(settleTimer);
      settleTimer = setTimeout(() => { applyLayout(true); }, 160);
    };
    if (root.addEventListener) {
      root.addEventListener('resize', onResize);
      root.addEventListener('orientationchange', onResize);
    }
    return currentState;
  }

  const api = {
    init,
    prefs,
    get state() { return currentState || computeState(); },
    getState: () => currentState || computeState(),
    computeState,
    applyLayout,
    shouldShowRotateHint,
    isHuaweiFoldableModel,
    setOrientationLock,
    cycleOrientationLock,
    toggleTabletop,
    cycleDprCap,
    toggleMobileBigText,
    toggleMobileLayout,
    onFoldState,
    onChange,
  };

  root.ATBFoldable = api;
  root.ATB_ON_FOLD_STATE = onFoldState;
  computeState();
})(typeof window !== 'undefined' ? window : globalThis);
