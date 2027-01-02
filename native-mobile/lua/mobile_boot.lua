-- Native LÖVE 11.5 + LuaJIT Mobile Optimization & UX Layer for Balatro
-- Runs purely on native LÖVE (Android love-android 11.x / desktop simulation) with ZERO browser dependencies.

local M = {}

-- ---------------------------------------------------------------------------
-- CLI flags & platform detection
-- ---------------------------------------------------------------------------
local flags = {
  mobile = false,
  bench = false,
  bench_out = nil,
  shot_dir = nil,
  safe_insets = nil,
  fps_cap = nil,
  render_cap = nil,
  lang = nil,
  perf_hud = false,
  fold_posture = nil,
}

if type(arg) == 'table' then
  for i = 1, #arg do
    local a = tostring(arg[i] or '')
    if a == '--mobile' then flags.mobile = true
    elseif a == '--bench' then flags.bench = true; flags.mobile = true
    elseif a == '--perf-hud' then flags.perf_hud = true
    elseif a:sub(1, 12) == '--bench-out=' then flags.bench_out = a:sub(13)
    elseif a:sub(1, 11) == '--shot-dir=' then flags.shot_dir = a:sub(12)
    elseif a:sub(1, 14) == '--safe-insets=' then
      local l, r, t, b = a:sub(15):match('([%d%.]+),([%d%.]+),([%d%.]+),([%d%.]+)')
      if l then
        flags.safe_insets = {
          left = tonumber(l) or 0,
          right = tonumber(r) or 0,
          top = tonumber(t) or 0,
          bottom = tonumber(b) or 0,
        }
      end
    elseif a:sub(1, 10) == '--fps-cap=' then flags.fps_cap = tonumber(a:sub(11))
    elseif a:sub(1, 13) == '--render-cap=' then flags.render_cap = tonumber(a:sub(14))
    elseif a:sub(1, 7) == '--lang=' then flags.lang = a:sub(8)
    elseif a:sub(1, 15) == '--fold-posture=' then
      local p, o, t, b = a:sub(16):match('([^,]+),([^,]+),([%d%.]+),([%d%.]+)')
      if p then
        flags.fold_posture = {
          posture = p,
          orientation = o,
          top = tonumber(t) or 0,
          bottom = tonumber(b) or 0,
          separating = true,
          is_foldable = true,
          dismissed = false,
        }
      end
    end
  end
end

local OS_NAME = (love and love.system and love.system.getOS()) or 'Unknown'
local IS_ANDROID = (OS_NAME == 'Android')
local IS_IOS = (OS_NAME == 'iOS')
local IS_MOBILE_ENV = IS_ANDROID or IS_IOS or flags.mobile

M.flags = flags
M.IS_ANDROID = IS_ANDROID
M.IS_MOBILE_ENV = IS_MOBILE_ENV

-- Live telemetry shared with Perf HUD & mobile_bench.lua
M.stats = {
  fps = 0,
  frame_ms = 0,
  update_ms = 0,
  draw_ms = 0,
  bg_scale = 1,
  canvas_scale = 1,
  safe_left = 0,
  safe_right = 0,
  safe_top = 0,
  safe_bottom = 0,
  last_haptic_ms = 0,
  haptic_count = 0,
  two_finger_count = 0,
  long_press_count = 0,
  back_count = 0,
  swipe_play_count = 0,
  swipe_discard_count = 0,
  sell_guard_blocks = 0,
}

local function safe_call(obj, method, ...)
  if obj and type(obj[method]) == 'function' then
    return pcall(obj[method], obj, ...)
  end
  return false
end

-- ---------------------------------------------------------------------------
-- 1. Micro-haptics (Android native vibrator, rate-limited)
-- ---------------------------------------------------------------------------
local last_vibrate_time = -1
function M.haptic(duration_sec)
  if not IS_MOBILE_ENV then return end
  if G and G.SETTINGS and G.SETTINGS.mobile_haptics == false then return end
  local now = (love.timer and love.timer.getTime()) or 0
  if now - last_vibrate_time < 0.04 then return end
  last_vibrate_time = now
  local d = duration_sec or 0.012
  M.stats.haptic_count = M.stats.haptic_count + 1
  M.stats.last_haptic_ms = d * 1000
  if IS_ANDROID and love.system and type(love.system.vibrate) == 'function' then
    pcall(love.system.vibrate, d)
  end
end

-- ---------------------------------------------------------------------------
-- 2. Toast banner & Live Perf HUD (native crisp overlay after CRT pass)
-- ---------------------------------------------------------------------------
local toast_text = nil
local toast_until = 0
local perf_hud_on = flags.perf_hud
local overlay_font = nil
local hud_font = nil
local swipe_state = { active = false, sx = 0, sy = 0, cx = 0, cy = 0, t0 = 0, dir = nil, ready = false }
local pending_sell = { card = nil, time = -10 }

-- Foldable posture & native Tabletop Hover Control Deck state
M.fold = {
  posture = (flags.fold_posture and flags.fold_posture.posture) or 'NORMAL',
  orientation = (flags.fold_posture and flags.fold_posture.orientation) or 'NONE',
  left = 0,
  top = (flags.fold_posture and flags.fold_posture.top) or 0,
  right = 0,
  bottom = (flags.fold_posture and flags.fold_posture.bottom) or 0,
  separating = (flags.fold_posture and flags.fold_posture.separating) or false,
  is_foldable = (flags.fold_posture and flags.fold_posture.is_foldable) or false,
  dismissed = false,
}
M._tabletop_buttons = {}
M._tabletop_reenter_rect = nil
local tabletop_pressed_id = nil
local last_fold_poll = -1
local last_fold_modtime = -1

local function is_tabletop_active()
  if G and G.SETTINGS and G.SETTINGS.mobile_tabletop == false then return false end
  if M.fold.dismissed then return false end
  if M.fold.posture ~= 'HALF_OPENED' or M.fold.orientation ~= 'HORIZONTAL' then return false end
  local _, win_h = love.graphics.getDimensions()
  local top = tonumber(M.fold.top) or 0
  local bottom = tonumber(M.fold.bottom) or top
  return top >= 220 and (win_h - bottom) >= 180
end
M.is_tabletop_active = is_tabletop_active

local function get_game_viewport()
  local win_w, win_h = love.graphics.getDimensions()
  if is_tabletop_active() then
    local vh = math.max(220, math.min(win_h - 180, math.floor(M.fold.top)))
    return 0, 0, win_w, vh
  end
  return 0, 0, win_w, win_h
end
M.get_game_viewport = get_game_viewport

function M.set_fold_state(tbl)
  if type(tbl) ~= 'table' then return end
  local was_active = is_tabletop_active()
  local prev_top = M.fold.top
  if tbl.posture ~= nil then M.fold.posture = tostring(tbl.posture) end
  if tbl.orientation ~= nil then M.fold.orientation = tostring(tbl.orientation) end
  if tbl.left ~= nil then M.fold.left = tonumber(tbl.left) or 0 end
  if tbl.top ~= nil then M.fold.top = tonumber(tbl.top) or 0 end
  if tbl.right ~= nil then M.fold.right = tonumber(tbl.right) or 0 end
  if tbl.bottom ~= nil then M.fold.bottom = tonumber(tbl.bottom) or M.fold.top end
  if tbl.separating ~= nil then M.fold.separating = not not tbl.separating end
  if tbl.is_foldable ~= nil then M.fold.is_foldable = not not tbl.is_foldable end
  if tbl.dismissed ~= nil then M.fold.dismissed = not not tbl.dismissed end
  local now_active = is_tabletop_active()
  if was_active ~= now_active or (now_active and prev_top ~= M.fold.top) then
    if love.resize and love.graphics then
      love.resize(love.graphics.getDimensions())
    end
  end
end

local function poll_fold_state(now)
  if not IS_ANDROID or flags.fold_posture then return end
  if now - last_fold_poll < 0.25 then return end
  last_fold_poll = now
  if not (love.filesystem and love.filesystem.getInfo) then return end
  local info = love.filesystem.getInfo('fold_state.txt')
  if not info then return end
  local mt = info.modtime or 0
  if mt == last_fold_modtime then return end
  last_fold_modtime = mt
  local content = love.filesystem.read('fold_state.txt')
  if not content or content == '' then return end
  local parsed = {}
  for k, v in content:gmatch('([%w_]+)=([^\r\n]+)') do
    if k == 'posture' or k == 'orientation' then
      parsed[k] = v
    elseif k == 'separating' then
      parsed.separating = (v == '1' or v == 'true')
    elseif k == 'foldable' then
      parsed.is_foldable = (v == '1' or v == 'true')
    else
      parsed[k] = tonumber(v) or 0
    end
  end
  if parsed.posture and parsed.posture ~= 'HALF_OPENED' then
    parsed.dismissed = false
  end
  M.set_fold_state(parsed)
end

local function hit_rect(px, py, r)
  return r and px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h
end

local function trigger_tabletop_action(id)
  if not id then return end
  M.haptic((id == 'play' or id == 'discard') and 0.022 or 0.012)
  if id == 'play' then
    if G and G.FUNCS and G.FUNCS.play_cards_from_highlighted and G.hand and G.hand.highlighted and #G.hand.highlighted > 0 then
      G.FUNCS.play_cards_from_highlighted()
    end
  elseif id == 'discard' then
    if G and G.FUNCS and G.FUNCS.discard_cards_from_highlighted and G.hand and G.hand.highlighted and #G.hand.highlighted > 0 then
      G.FUNCS.discard_cards_from_highlighted()
    end
  elseif id == 'sort_rank' then
    if G and G.FUNCS and G.FUNCS.sort_hand_value then G.FUNCS.sort_hand_value() end
  elseif id == 'sort_suit' then
    if G and G.FUNCS and G.FUNCS.sort_hand_suit then G.FUNCS.sort_hand_suit() end
  elseif id == 'clear' then
    if G and G.CONTROLLER and G.CONTROLLER.queue_R_cursor_press then
      G.CONTROLLER:queue_R_cursor_press(0, 0)
    end
    if ATB_CLEAR_PINNED_TOOLTIP then ATB_CLEAR_PINNED_TOOLTIP() end
  elseif id == 'deck' then
    if G and G.FUNCS and G.FUNCS.deck_info then G.FUNCS.deck_info() end
  elseif id == 'options' then
    if G and G.FUNCS and G.FUNCS.options then G.FUNCS.options() end
  elseif id == 'fullscreen' then
    M.set_fold_state({ dismissed = true })
  end
end

local function get_overlay_font()
  if overlay_font then return overlay_font end
  local ok, f = pcall(love.graphics.newFont, 'resources/fonts/NotoSansSC-Bold.ttf', 20)
  if ok and f then overlay_font = f; return f end
  overlay_font = love.graphics.getFont()
  return overlay_font
end

local function get_hud_font()
  if hud_font then return hud_font end
  local ok, f = pcall(love.graphics.newFont, 'resources/fonts/m6x11plus.ttf', 18)
  if ok and f then hud_font = f; return f end
  hud_font = love.graphics.getFont()
  return hud_font
end

local function draw_tabletop_deck(w, h)
  M._tabletop_buttons = {}
  M._tabletop_reenter_rect = nil
  local lang = (G and G.SETTINGS and G.SETTINGS.language) or 'zh_CN'
  local is_zh = (lang == 'zh_CN' or lang == 'zh_TW')
  local hover_possible = (M.fold.posture == 'HALF_OPENED' and M.fold.orientation == 'HORIZONTAL'
    and (not G or not G.SETTINGS or G.SETTINGS.mobile_tabletop ~= false))

  -- Compact top-right re-enter pill when user dismissed tabletop into full-screen
  if not is_tabletop_active() then
    if hover_possible and M.fold.dismissed then
      local f = get_overlay_font()
      local prev_f = love.graphics.getFont()
      local label = is_zh and '折叠悬停' or 'Tabletop'
      love.graphics.push()
      love.graphics.origin()
      love.graphics.setShader()
      love.graphics.setFont(f)
      local tw, th = f:getWidth(label), f:getHeight()
      local bw, bh = tw + 26, th + 14
      local bx = w - bw - math.max(14, M.stats.safe_right + 12)
      local by = math.max(12, M.stats.safe_top + 10)
      M._tabletop_reenter_rect = { x = bx, y = by, w = bw, h = bh }
      love.graphics.setColor(0.08, 0.12, 0.18, 0.86)
      love.graphics.rectangle('fill', bx, by, bw, bh, bh * 0.5, bh * 0.5)
      love.graphics.setColor(0.35, 0.72, 1.0, 0.9)
      love.graphics.setLineWidth(1.6)
      love.graphics.rectangle('line', bx, by, bw, bh, bh * 0.5, bh * 0.5)
      love.graphics.setColor(1, 1, 1, 1)
      love.graphics.print(label, bx + 13, by + 7)
      love.graphics.setFont(prev_f)
      love.graphics.pop()
    end
    return
  end

  local hinge_top = math.max(220, math.floor(M.fold.top))
  local hinge_bot = math.max(hinge_top, math.min(h - 180, math.floor(M.fold.bottom)))
  local deck_y = hinge_bot
  local deck_h = h - deck_y
  local pad_x = math.max(20, M.stats.safe_left + 16)
  local inner_w = w - pad_x * 2
  local f = get_overlay_font()
  local prev_f = love.graphics.getFont()

  local hl_cnt = (G and G.hand and G.hand.highlighted and #G.hand.highlighted) or 0
  local cr = G and G.GAME and G.GAME.current_round
  local hands_left = (cr and cr.hands_left) or 0
  local discards_left = (cr and cr.discards_left) or 0
  local hand_info = cr and cr.current_hand
  local hand_name = (hand_info and hand_info.handname and hand_info.handname ~= '') and hand_info.handname or ''
  local chips_txt = (hand_info and hand_info.chip_text) or '0'
  local mult_txt = (hand_info and hand_info.mult_text) or '0'
  local can_play = (hl_cnt > 0 and hands_left > 0 and G and G.STATE == G.STATES.SELECTING_HAND)
  local can_discard = (hl_cnt > 0 and discards_left > 0 and G and G.STATE == G.STATES.SELECTING_HAND)

  love.graphics.push()
  love.graphics.origin()
  love.graphics.setShader()
  love.graphics.setFont(f)

  -- Hinge seam bar
  if hinge_bot > hinge_top then
    love.graphics.setColor(0.03, 0.04, 0.06, 1)
    love.graphics.rectangle('fill', 0, hinge_top, w, hinge_bot - hinge_top)
  end
  love.graphics.setColor(0.24, 0.32, 0.42, 0.9)
  love.graphics.rectangle('fill', w * 0.36, hinge_top + math.max(2, (hinge_bot - hinge_top) * 0.42), w * 0.28, 3, 2, 2)

  -- Lower deck backdrop
  love.graphics.setColor(0.075, 0.098, 0.13, 1)
  love.graphics.rectangle('fill', 0, deck_y, w, deck_h)
  love.graphics.setColor(0.22, 0.30, 0.40, 0.7)
  love.graphics.rectangle('fill', 0, deck_y, w, 2)

  -- Status strip
  local status_y = deck_y + 14
  local badge_label = is_zh and '折叠悬停' or 'Tabletop'
  local badge_w = f:getWidth(badge_label) + 26
  love.graphics.setColor(0.14, 0.28, 0.44, 0.95)
  love.graphics.rectangle('fill', pad_x, status_y, badge_w, 34, 17, 17)
  love.graphics.setColor(0.55, 0.85, 1.0, 1)
  love.graphics.print(badge_label, pad_x + 13, status_y + 5)

  local info_txt
  if hand_name ~= '' then
    info_txt = string.format('%s  %s x %s  |  %s %d/%d  %s %d',
      hand_name, chips_txt, mult_txt,
      is_zh and '剩余' or 'Left', hands_left, discards_left,
      is_zh and '已选' or 'Sel', hl_cnt)
  else
    info_txt = string.format('%s  %s %d  /  %s %d  |  %s %d',
      is_zh and '回合' or 'Round',
      is_zh and '出牌' or 'Play', hands_left,
      is_zh and '弃牌' or 'Disc', discards_left,
      is_zh and '已选' or 'Sel', hl_cnt)
  end
  love.graphics.setColor(0.92, 0.95, 0.98, 0.95)
  love.graphics.print(info_txt, pad_x + badge_w + 18, status_y + 5)

  local function draw_btn(id, x, y, bw, bh, label, r, g, b, enabled)
    local pressed = (tabletop_pressed_id == id)
    local py = pressed and (y + 3) or y
    local mult = enabled and (pressed and 0.82 or 1.0) or 0.42
    if enabled and not pressed then
      love.graphics.setColor(0, 0, 0, 0.42)
      love.graphics.rectangle('fill', x, y + 5, bw, bh, 14, 14)
    end
    love.graphics.setColor(r * mult, g * mult, b * mult, 1)
    love.graphics.rectangle('fill', x, py, bw, bh, 14, 14)
    love.graphics.setColor(1, 1, 1, enabled and 0.28 or 0.10)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', x, py, bw, bh, 14, 14)
    local tw, th = f:getWidth(label), f:getHeight()
    love.graphics.setColor(1, 1, 1, enabled and 1 or 0.52)
    love.graphics.print(label, x + (bw - tw) * 0.5, py + (bh - th) * 0.5)
    M._tabletop_buttons[#M._tabletop_buttons + 1] = { id = id, x = x, y = y, w = bw, h = bh, enabled = enabled }
  end

  local gap = 16
  local row1_y = status_y + 52
  local avail_h = math.max(120, deck_h - (row1_y - deck_y) - math.max(20, M.stats.safe_bottom + 14))
  local row1_h = math.floor(avail_h * 0.54)
  local row2_y = row1_y + row1_h + gap
  local row2_h = math.max(48, avail_h - row1_h - gap)

  -- Row 1: Large primary Play / Discard buttons
  local pri_w = (inner_w - gap) * 0.5
  draw_btn('play', pad_x, row1_y, pri_w, row1_h, is_zh and '出牌' or 'Play', 0.05, 0.52, 0.96, can_play)
  draw_btn('discard', pad_x + pri_w + gap, row1_y, pri_w, row1_h, is_zh and '弃牌' or 'Discard', 0.92, 0.26, 0.24, can_discard)

  -- Row 2: Utility controls
  local utils = {
    { 'sort_rank', is_zh and '点数' or 'Rank', 0.90, 0.56, 0.14, true },
    { 'sort_suit', is_zh and '花色' or 'Suit', 0.90, 0.56, 0.14, true },
    { 'clear', is_zh and '取消选牌' or 'Clear', 0.34, 0.40, 0.48, hl_cnt > 0 },
    { 'deck', is_zh and '牌组' or 'Deck', 0.14, 0.58, 0.56, true },
    { 'options', is_zh and '选项' or 'Menu', 0.72, 0.46, 0.18, true },
    { 'fullscreen', is_zh and '整屏' or 'Full', 0.24, 0.31, 0.42, true },
  }
  local u_gap = 12
  local u_w = (inner_w - u_gap * (#utils - 1)) / #utils
  for i = 1, #utils do
    local u = utils[i]
    draw_btn(u[1], pad_x + (i - 1) * (u_w + u_gap), row2_y, u_w, row2_h, u[2], u[3], u[4], u[5], u[6])
  end

  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.setFont(prev_f)
  love.graphics.pop()
end

local function set_perf_hud(v)
  perf_hud_on = not not v
  if G and G.SETTINGS then G.SETTINGS.mobile_perf_hud = perf_hud_on end
end

function M.show_toast(msg, duration_sec)
  toast_text = tostring(msg or '')
  toast_until = ((love.timer and love.timer.getTime()) or 0) + (duration_sec or 2.0)
end

local function draw_native_overlays()
  local w, h = love.graphics.getDimensions()
  local now = (love.timer and love.timer.getTime()) or 0

  -- Live Perf HUD (toggle via F3 or 3-finger tap)
  if perf_hud_on and love.graphics.getStats then
    local st = love.graphics.getStats()
    local f = get_hud_font()
    local prev_f = love.graphics.getFont()
    love.graphics.push()
    love.graphics.origin()
    love.graphics.setShader()
    love.graphics.setFont(f)
    local line1 = string.format('FPS %d (%.1fms) | upd %.2fms  drw %.2fms',
      math.floor(M.stats.fps + 0.5), M.stats.frame_ms, M.stats.update_ms, M.stats.draw_ms)
    local line2 = string.format('DC %d  CS %d  SH %d | tex %.0fMB  gc %.1fMB | scale %.2f/%.2f',
      st.drawcalls or 0, st.canvasswitches or 0, st.shaderswitches or 0,
      (st.texturememory or 0) / (1024 * 1024),
      collectgarbage('count') / 1024,
      M.stats.canvas_scale, M.stats.bg_scale)
    local x = math.max(12, M.stats.safe_left + 12)
    local y = math.max(10, M.stats.safe_top + 10)
    local bw = math.max(f:getWidth(line1), f:getWidth(line2)) + 16
    love.graphics.setColor(0, 0, 0, 0.62)
    love.graphics.rectangle('fill', x, y, bw, 42, 6, 6)
    love.graphics.setColor(0.45, 1.0, 0.55, 1)
    love.graphics.print(line1, x + 8, y + 4)
    love.graphics.setColor(0.92, 0.94, 0.98, 0.95)
    love.graphics.print(line2, x + 8, y + 22)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setFont(prev_f)
    love.graphics.pop()
  end

  -- Swipe-to-Play / Swipe-to-Discard floating pill with vector arrow
  if swipe_state.active and swipe_state.dir then
    local f = get_overlay_font()
    local prev_f = love.graphics.getFont()
    local is_play = (swipe_state.dir == 'play')
    local lang = (G and G.SETTINGS and G.SETTINGS.language) or 'zh_CN'
    local is_zh = (lang == 'zh_CN' or lang == 'zh_TW')
    local label = is_play
      and (is_zh and '上滑出牌' or 'Swipe Up: Play')
      or  (is_zh and '下滑弃牌' or 'Swipe Down: Discard')
    local ready = swipe_state.ready
    local dy = math.abs(swipe_state.cy - swipe_state.sy)
    local progress = math.min(1, dy / 95)

    love.graphics.push()
    love.graphics.origin()
    love.graphics.setShader()
    love.graphics.setFont(f)
    local tw = f:getWidth(label)
    local th = f:getHeight()
    local arrow_w = 18
    local gap = 10
    local pad_x, pad_y = 22, 11
    local bw = pad_x * 2 + arrow_w + gap + tw
    local bh = th + pad_y * 2
    local bx = (w - bw) * 0.5
    local shift_y = is_play and (-14 * progress) or (14 * progress)
    local by = h * 0.42 - bh * 0.5 + shift_y
    local alpha = 0.55 + 0.40 * progress

    -- Outer pill glow when threshold is reached
    if ready then
      love.graphics.setColor(1, 1, 1, 0.35)
      love.graphics.rectangle('fill', bx - 3, by - 3, bw + 6, bh + 6, bh * 0.5 + 3, bh * 0.5 + 3)
    end
    if is_play then
      love.graphics.setColor(0.08, 0.48, 0.96, alpha)
    else
      love.graphics.setColor(0.92, 0.25, 0.24, alpha)
    end
    love.graphics.rectangle('fill', bx, by, bw, bh, bh * 0.5, bh * 0.5)
    love.graphics.setColor(1, 1, 1, ready and 0.98 or 0.72)
    love.graphics.setLineWidth(ready and 2.5 or 1.5)
    love.graphics.rectangle('line', bx, by, bw, bh, bh * 0.5, bh * 0.5)

    -- Vector triangle arrow (avoids missing Unicode arrow glyphs)
    local ax = bx + pad_x + arrow_w * 0.5
    local ay = by + bh * 0.5
    love.graphics.setColor(1, 1, 1, ready and 1 or 0.85)
    if is_play then
      love.graphics.polygon('fill', ax, ay - 8, ax - 8, ay + 6, ax + 8, ay + 6)
    else
      love.graphics.polygon('fill', ax, ay + 8, ax - 8, ay - 6, ax + 8, ay - 6)
    end
    love.graphics.print(label, bx + pad_x + arrow_w + gap, by + pad_y)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setFont(prev_f)
    love.graphics.pop()
  end

  -- Double-back / confirmation toast banner
  if toast_text and now < toast_until then
    local f = get_overlay_font()
    local prev_f = love.graphics.getFont()
    love.graphics.push()
    love.graphics.origin()
    love.graphics.setShader()
    love.graphics.setFont(f)
    local tw = f:getWidth(toast_text)
    local th = f:getHeight()
    local pad_x, pad_y = 20, 10
    local bw, bh = tw + pad_x * 2, th + pad_y * 2
    local bx = (w - bw) * 0.5
    -- Position near upper-center so toasts never overlap hand cards or bottom Play/Discard buttons
    local by = math.max(24, math.max(M.stats.safe_top + 20, h * 0.14))
    local alpha = math.min(1, (toast_until - now) * 3)
    love.graphics.setColor(0.08, 0.1, 0.12, 0.86 * alpha)
    love.graphics.rectangle('fill', bx, by, bw, bh, 10, 10)
    love.graphics.setColor(1, 1, 1, alpha)
    love.graphics.print(toast_text, bx + pad_x, by + pad_y)
    love.graphics.setFont(prev_f)
    love.graphics.pop()
  end

  -- Foldable Tabletop Hover Control Deck / Re-enter pill
  draw_tabletop_deck(w, h)
end

-- ---------------------------------------------------------------------------
-- 3. Platform defaults & safe area helpers
-- ---------------------------------------------------------------------------
local function get_safe_insets()
  if flags.safe_insets then
    local ins = flags.safe_insets
    M.stats.safe_left = ins.left
    M.stats.safe_right = ins.right
    M.stats.safe_top = ins.top
    M.stats.safe_bottom = ins.bottom
    return ins.left, ins.right, ins.top, ins.bottom
  end
  local w, h = love.graphics.getDimensions()
  if love.window and type(love.window.getSafeArea) == 'function' then
    local ok, sx, sy, sw, sh = pcall(love.window.getSafeArea)
    if ok and sx and sy and sw and sh and sw > 0 and sh > 0 then
      local l = math.max(0, sx)
      local t = math.max(0, sy)
      local r = math.max(0, w - (sx + sw))
      local b = math.max(0, h - (sy + sh))
      M.stats.safe_left, M.stats.safe_right, M.stats.safe_top, M.stats.safe_bottom = l, r, t, b
      return l, r, t, b
    end
  end
  return 0, 0, 0, 0
end

local function is_mobile_mode()
  if IS_MOBILE_ENV then return true end
  local w = (G and G.__mob_win_w) or 0
  local h = (G and G.__mob_win_h) or 999
  if w > 0 and h > 0 then
    local ratio = w / h
    if h <= 640 and ratio > 1.80 then return true end
    if math.min(w, h) <= 840 and ratio <= 1.25 then return true end
  end
  return false
end

local function get_render_cap()
  if flags.render_cap ~= nil then return flags.render_cap end
  if G and G.SETTINGS and G.SETTINGS.mobile_render_cap ~= nil then
    return G.SETTINGS.mobile_render_cap
  end
  return IS_ANDROID and 960 or 0
end

local function detect_first_run_lang()
  if flags.lang and flags.lang ~= '' then return flags.lang end
  local env_lang = ((os.getenv('LANG') or '') .. ' ' .. (os.getenv('LC_ALL') or '')):lower()
  if env_lang:find('zh_tw') or env_lang:find('zh_hk') or env_lang:find('zh%-hant') then
    return 'zh_TW'
  elseif env_lang:find('zh') then
    return 'zh_CN'
  elseif env_lang:find('ja') then
    return 'ja'
  elseif env_lang:find('ko') then
    return 'ko'
  end
  return 'zh_CN'
end

-- Replace fengari/desktop busy-spin GC with a gentle incremental LuaJIT step
nuGC = function()
  collectgarbage('step', 8)
end

-- Responsive mobile loading screen (fixes pure-black bg, wrong getMode() size, and tiny 300x30 bar on Android)
do
  local boot_last_progress = 0
  local boot_logged_start = false
  local boot_logged_end = false
  local boot_title_font = nil
  local boot_pct_font = nil
  local boot_font_short = -1

  local function ensure_boot_fonts(short_edge)
    local key = math.max(320, math.floor(short_edge / 40) * 40)
    if boot_title_font and boot_pct_font and boot_font_short == key then
      return boot_title_font, boot_pct_font
    end
    boot_font_short = key
    local title_sz = math.max(28, math.min(96, math.floor(key * 0.095)))
    local pct_sz = math.max(14, math.min(34, math.floor(key * 0.032)))
    local ok_t, ft = pcall(love.graphics.newFont, 'resources/fonts/m6x11plus.ttf', title_sz)
    local ok_p, fp = pcall(love.graphics.newFont, 'resources/fonts/m6x11plus.ttf', pct_sz)
    boot_title_font = (ok_t and ft) or love.graphics.getFont()
    boot_pct_font = (ok_p and fp) or love.graphics.getFont()
    return boot_title_font, boot_pct_font
  end

  function boot_timer(_label, _next, progress)
    if not love.graphics or (love.graphics.isActive and not love.graphics.isActive()) then
      return
    end
    if type(progress) == 'number' then
      if progress > boot_last_progress then
        boot_last_progress = math.min(1, progress)
      end
    else
      boot_last_progress = math.min(0.95, boot_last_progress + 0.01)
    end
    local p = math.max(0, math.min(1, boot_last_progress))

    local w, h = love.graphics.getDimensions()
    if not w or not h or w <= 0 or h <= 0 then
      w, h = love.window.getMode()
    end
    w = math.max(1, w or 1280)
    h = math.max(1, h or 720)
    if not boot_logged_start and p <= 0.15 then
      boot_logged_start = true
      print(string.format('[BALATRO_BOOT] boot_timer p=%.2f win=%dx%d', p, w, h))
    elseif not boot_logged_end and p >= 0.85 then
      boot_logged_end = true
      print(string.format('[BALATRO_BOOT] boot_timer p=%.2f win=%dx%d', p, w, h))
    end

    local short_edge = math.min(w, h)
    local title_font, pct_font = ensure_boot_fonts(short_edge)
    if G then
      G.LOADING = G.LOADING or { font = pct_font }
    end

    local bar_w = math.floor(math.max(240, math.min(w * 0.46, 680)))
    local bar_h = math.floor(math.max(22, math.min(h * 0.042, 42)))
    local bar_x = math.floor((w - bar_w) * 0.5)
    local bar_y = math.floor(h * 0.54)
    local radius = math.max(6, math.floor(bar_h * 0.28))

    local lg = love.graphics
    lg.setCanvas()
    lg.push()
    lg.origin()
    lg.setScissor()
    lg.setShader()
    lg.clear(0.075, 0.105, 0.155, 1)

    -- Centered title
    local prev_font = lg.getFont()
    lg.setFont(title_font)
    local title = 'BALATRO'
    local tw = title_font:getWidth(title)
    local th = title_font:getHeight()
    local tx = math.floor((w - tw) * 0.5)
    local ty = math.floor(bar_y - th - math.max(24, bar_h * 1.1))
    lg.setColor(0, 0, 0, 0.45)
    lg.print(title, tx + 3, ty + 4)
    lg.setColor(0.95, 0.36, 0.33, 1)
    lg.print(title, tx, ty)

    -- Track background
    lg.setColor(0.04, 0.055, 0.085, 0.92)
    lg.rectangle('fill', bar_x, bar_y, bar_w, bar_h, radius, radius)

    -- Progress fill
    if p > 0 then
      local fill_w = math.max(radius * 2, math.floor(bar_w * p))
      if fill_w > bar_w then fill_w = bar_w end
      lg.setColor(0.22, 0.68, 0.98, 1)
      lg.rectangle('fill', bar_x, bar_y, fill_w, bar_h, radius, radius)
    end

    -- Outline
    lg.setColor(1, 1, 1, 0.92)
    lg.setLineWidth(math.max(2, math.floor(bar_h * 0.09)))
    lg.rectangle('line', bar_x, bar_y, bar_w, bar_h, radius, radius)

    -- Percentage label
    lg.setFont(pct_font)
    local pct_txt = string.format('%d%%', math.floor(p * 100 + 0.5))
    local pw = pct_font:getWidth(pct_txt)
    local ph = pct_font:getHeight()
    lg.setColor(0.92, 0.96, 1, 0.95)
    lg.print(pct_txt, math.floor((w - pw) * 0.5), math.floor(bar_y + bar_h + math.max(12, ph * 0.55)))

    lg.setFont(prev_font)
    lg.setColor(1, 1, 1, 1)
    lg.pop()
    lg.present()

    if G and G.ARGS and love.timer then
      G.ARGS.bt = love.timer.getTime()
    end
  end
end

local function ensure_tutorial_progress(settings)
  if not settings then return end
  if not settings.tutorial_complete then
    if type(settings.tutorial_progress) ~= 'table' then
      settings.tutorial_progress = {
        forced_shop = { 'j_joker', 'c_empress' },
        forced_voucher = 'v_grabber',
        forced_tags = { 'tag_handy', 'tag_garbage' },
        hold_parts = {},
        completed_parts = {},
      }
    else
      settings.tutorial_progress.hold_parts = settings.tutorial_progress.hold_parts or {}
      settings.tutorial_progress.completed_parts = settings.tutorial_progress.completed_parts or {}
    end
  end
end

-- Disable desktop-only flags on mobile
if G then
  if IS_MOBILE_ENV then
    G.F_QUIT_BUTTON = false
    G.F_VIDEO_SETTINGS = false
    G.F_DISCORD = false
    G.F_CRASH_REPORTS = false
    G.F_HTTP_SCORES = false
    G.F_NO_ACHIEVEMENTS = true
    G.F_ENABLE_PERF_OVERLAY = false
    G.F_VERBOSE = false
    G.F_SOUND_THREAD = true
    G.F_SAVE_TIMER = 5
    G.F_MOBILE_UI = true
    G.MIN_CLICK_DIST = 1.8
    G.COLLISION_BUFFER = 0.14
    G.HIGHLIGHT_H = 0.28 * (G.CARD_H or 2.751)
    G.FPS_CAP = flags.fps_cap or (flags.bench and 1000 or (G.SETTINGS.mobile_fps_cap or 60))
    G.SETTINGS.GRAPHICS.texture_scaling = 2
    if IS_MOBILE_ENV then
      G.SETTINGS.skip_splash = 'Yes'
      ensure_tutorial_progress(G.SETTINGS)
    end
    if IS_ANDROID and not G.SETTINGS.mobile_crt_v2_migrated then
      G.SETTINGS.GRAPHICS.crt = 0
      G.SETTINGS.GRAPHICS.bloom = 1
      G.SETTINGS.mobile_crt_v2_migrated = true
    end
    if G.SETTINGS.mobile_fps_cap == nil then G.SETTINGS.mobile_fps_cap = 60 end
    if G.SETTINGS.mobile_haptics == nil then G.SETTINGS.mobile_haptics = true end
    if G.SETTINGS.mobile_swipe_actions == nil then G.SETTINGS.mobile_swipe_actions = true end
    if G.SETTINGS.mobile_confirm_sell == nil then G.SETTINGS.mobile_confirm_sell = true end
    if G.SETTINGS.mobile_tabletop == nil then G.SETTINGS.mobile_tabletop = true end
    if G.SETTINGS.mobile_perf_hud == nil then G.SETTINGS.mobile_perf_hud = flags.perf_hud or false end
    if G.SETTINGS.mobile_render_cap == nil then G.SETTINGS.mobile_render_cap = IS_ANDROID and 960 or 0 end
    perf_hud_on = flags.perf_hud or (G.SETTINGS.mobile_perf_hud == true)
    if flags.bench then
      G.SETTINGS.skip_splash = 'Yes'
      G.SETTINGS.tutorial_complete = true
      G.SETTINGS.language = flags.lang or 'zh_CN'
      G.SETTINGS.GAMESPEED = 4
    elseif not (love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo('settings.jkr')) then
      G.SETTINGS.language = detect_first_run_lang()
    end
  end
end

-- Force 2x textures & safe first-run settings
if Game and type(Game.set_globals) == 'function' then
  local raw_set_globals = Game.set_globals
  function Game:set_globals()
    local ret = raw_set_globals(self)
    if IS_MOBILE_ENV then
      self.F_QUIT_BUTTON = false
      self.F_VIDEO_SETTINGS = false
      self.F_DISCORD = false
      self.F_CRASH_REPORTS = false
      self.F_HTTP_SCORES = false
      self.F_NO_ACHIEVEMENTS = true
      self.F_ENABLE_PERF_OVERLAY = false
      self.F_VERBOSE = false
      self.F_SOUND_THREAD = true
      self.F_SAVE_TIMER = 5
      self.F_MOBILE_UI = true
      self.SETTINGS.language = detect_first_run_lang()
      self.SETTINGS.GRAPHICS.texture_scaling = 2
      self.SETTINGS.skip_splash = 'Yes'
      ensure_tutorial_progress(self.SETTINGS)
      if IS_ANDROID and not self.SETTINGS.mobile_crt_v2_migrated then
        self.SETTINGS.GRAPHICS.crt = 0
        self.SETTINGS.GRAPHICS.bloom = 1
        self.SETTINGS.mobile_crt_v2_migrated = true
      end
      if self.SETTINGS.mobile_fps_cap == nil then self.SETTINGS.mobile_fps_cap = 60 end
      if self.SETTINGS.mobile_haptics == nil then self.SETTINGS.mobile_haptics = true end
      if self.SETTINGS.mobile_swipe_actions == nil then self.SETTINGS.mobile_swipe_actions = true end
      if self.SETTINGS.mobile_confirm_sell == nil then self.SETTINGS.mobile_confirm_sell = true end
      if self.SETTINGS.mobile_perf_hud == nil then self.SETTINGS.mobile_perf_hud = flags.perf_hud or false end
      if self.SETTINGS.mobile_render_cap == nil then self.SETTINGS.mobile_render_cap = IS_ANDROID and 960 or 0 end
      self.FPS_CAP = flags.fps_cap or (flags.bench and 1000 or (self.SETTINGS.mobile_fps_cap or 60))
    end
    return ret
  end
end

if Game and type(Game.main_menu) == 'function' then
  local raw_main_menu = Game.main_menu
  function Game:main_menu(...)
    ensure_tutorial_progress(self.SETTINGS)
    return raw_main_menu(self, ...)
  end
end

if Game and type(Game.set_language) == 'function' then
  local raw_set_language = Game.set_language
  function Game:set_language()
    if flags.lang and flags.lang ~= '' then
      self.SETTINGS.language = flags.lang
    elseif flags.bench then
      self.SETTINGS.language = 'zh_CN'
    end
    return raw_set_language(self)
  end
end

if Game and type(Game.set_render_settings) == 'function' then
  local raw_set_render = Game.set_render_settings
  function Game:set_render_settings()
    if self.SETTINGS and self.SETTINGS.GRAPHICS then
      self.SETTINGS.GRAPHICS.texture_scaling = 2
      if IS_ANDROID and not self.SETTINGS.mobile_crt_v2_migrated then
        self.SETTINGS.GRAPHICS.crt = 0
        self.SETTINGS.GRAPHICS.bloom = 1
        self.SETTINGS.mobile_crt_v2_migrated = true
      end
    end
    return raw_set_render(self)
  end
end

-- Protect Android / simulated mobile window mode from desktop updateMode()
if G and G.FUNCS and type(G.FUNCS.apply_window_changes) == 'function' then
  local raw_apply_win = G.FUNCS.apply_window_changes
  G.FUNCS.apply_window_changes = function(_initial)
    if not IS_MOBILE_ENV then
      return raw_apply_win(_initial)
    end
    G.SETTINGS.QUEUED_CHANGE = {}
    if _initial then
      if love.window and love.window.setVSync then
        pcall(love.window.setVSync, flags.bench and 0 or 1)
      end
      love.resize(love.graphics.getDimensions())
    else
      love.resize(love.graphics.getDimensions())
      if G.save_settings then pcall(G.save_settings, G) end
    end
  end
end

-- ---------------------------------------------------------------------------
-- 4. Native Android Lifecycle & Low-Memory Power Management
-- ---------------------------------------------------------------------------
local app_focused = true
local app_visible = true
local back_press_last = -10

local function force_save_all()
  if not G then return end
  if type(G.save_settings) == 'function' then pcall(G.save_settings, G) end
  if type(G.save_progress) == 'function' then pcall(G.save_progress, G) end
  if G.STAGE == (G.STAGES and G.STAGES.RUN) and type(G.save_run) == 'function' then
    pcall(G.save_run, G)
  end
end
M.force_save_all = force_save_all

function love.focus(f)
  app_focused = f
  if not f then
    force_save_all()
    if IS_MOBILE_ENV and love.audio then pcall(love.audio.pause) end
  else
    if IS_MOBILE_ENV and love.audio then pcall(love.audio.play) end
  end
end

function love.visible(v)
  app_visible = v
  if not v then
    force_save_all()
    if IS_MOBILE_ENV and love.audio then pcall(love.audio.pause) end
  else
    if IS_MOBILE_ENV and love.audio then pcall(love.audio.play) end
  end
end

function love.lowmemory()
  collectgarbage('collect')
end

-- Layered Android Back button handler
local function handle_back_key()
  M.stats.back_count = M.stats.back_count + 1
  if not G then return end
  -- 1. Close pinned card tooltip
  if G.__atb_pinned_card and ATB_CLEAR_PINNED_TOOLTIP then
    ATB_CLEAR_PINNED_TOOLTIP()
    M.haptic(0.010)
    return
  end
  -- 2. Close floating deck preview
  if G.deck_preview and G.FUNCS and G.FUNCS.atb_close_deck_preview then
    G.FUNCS.atb_close_deck_preview()
    M.haptic(0.010)
    return
  end
  -- 3. Close overlay menu
  if G.OVERLAY_MENU and G.FUNCS and G.FUNCS.exit_overlay_menu then
    G.FUNCS.exit_overlay_menu()
    M.haptic(0.012)
    return
  end
  -- 4. In active run -> open pause options menu
  if G.STATES and G.STATE ~= G.STATES.MENU and G.STATE ~= G.STATES.SPLASH
     and G.FUNCS and G.FUNCS.options then
    G.FUNCS.options()
    M.haptic(0.012)
    return
  end
  -- 5. On main menu -> double press within 2.0s exits cleanly
  local now = (love.timer and love.timer.getTime()) or 0
  if now - back_press_last <= 2.0 then
    force_save_all()
    love.event.quit(0)
  else
    back_press_last = now
    local lang = (G.SETTINGS and G.SETTINGS.language) or 'zh_CN'
    local msg = (lang == 'zh_CN' or lang == 'zh_TW') and '再按一次返回退出' or 'Press Back again to exit'
    M.show_toast(msg, 2.0)
  end
end

-- ---------------------------------------------------------------------------
-- 5. Native Mobile UI, Ergonomics, Tooltip Pinning & Foldable Layout
-- ---------------------------------------------------------------------------
do
  local MOBILE_CARD_SIZE_MULT = 1.07
  local MOBILE_CARD_VISUAL_SCALE = 1.04
  local DESKTOP_CARD_VISUAL_SCALE = 0.95
  local bypass_pin_guard = false

  local function sync_mobile_ergonomics(mobile_mode)
    if not G then return end
    local card_h = G.CARD_H or 2.751
    if mobile_mode then
      G.MIN_CLICK_DIST = 1.8
      G.COLLISION_BUFFER = 0.14
      G.HIGHLIGHT_H = 0.28 * card_h
      G.F_MOBILE_UI = true
    else
      G.MIN_CLICK_DIST = 0.9
      G.COLLISION_BUFFER = 0.05
      G.HIGHLIGHT_H = 0.2 * card_h
      G.F_MOBILE_UI = false
    end
  end

  local function sync_cards_scale(scale)
    if not G then return end
    local card_w = G.CARD_W or 2.0488
    local seen = {}
    local function apply_list(list)
      if type(list) ~= 'table' then return end
      for i = 1, #list do
        local c = list[i]
        if c and not seen[c] and c.T then
          local is_std = c.__mob_std_card or (c.T.w and c.T.w >= card_w * 0.95 and c.T.w <= card_w * 1.15)
          if is_std then
            seen[c] = true
            c.T.scale = scale
            if c.VT then c.VT.scale = scale end
          end
        end
      end
    end
    apply_list(G.playing_cards)
    if G.jokers then apply_list(G.jokers.cards) end
    if G.consumeables then apply_list(G.consumeables.cards) end
    if G.hand then apply_list(G.hand.cards) end
    if G.play then apply_list(G.play.cards) end
    if G.shop_jokers then apply_list(G.shop_jokers.cards) end
    if G.shop_vouchers then apply_list(G.shop_vouchers.cards) end
    if G.pack_cards then apply_list(G.pack_cards.cards) end
  end

  local function is_active_hand_state()
    return (not G.deck_preview) and G.STATES and (G.STATE == G.STATES.SELECTING_HAND or G.STATE == G.STATES.DRAW_TO_HAND)
  end

  local function get_hand_desired_h(mobile_mode)
    if not mobile_mode then return 0.95 * (G.CARD_H or 2.751) end
    -- Keep exact desktop height outside hand states so bmi/bm-anchored Blind Select & Round Eval align identically
    if is_active_hand_state() then
      return 1.12 * (G.CARD_H or 2.751)
    end
    return 0.95 * (G.CARD_H or 2.751)
  end

  local function get_hand_desired_y(mobile_mode)
    if not G or not G.hand or not G.hand.T then return 0 end
    if not mobile_mode then
      return G.TILE_H - G.hand.T.h
    end
    if is_active_hand_state() then
      local lift = is_tabletop_active() and 0.42 or 1.62
      return G.TILE_H - G.hand.T.h - lift
    end
    -- Preserve exact desktop baseline (G.TILE_H - 0.95 * G.CARD_H) so Shop / Blind Select / Round Eval / Packs align identically
    return G.TILE_H - 0.95 * G.CARD_H
  end

  local function sync_buttons_visibility()
    if not G or not G.buttons or not G.buttons.states then return end
    if is_mobile_mode() and (is_tabletop_active() or G.deck_preview) then
      G.buttons.states.visible = false
    elseif G.STATES and G.STATE == G.STATES.SELECTING_HAND and not G.deck_preview then
      G.buttons.states.visible = true
    end
  end

  function ATB_CLEAR_PINNED_TOOLTIP(except_card)
    if not G or not G.__atb_pinned_card then return end
    local prev = G.__atb_pinned_card
    if prev == except_card then return end
    G.__atb_pinned_card = nil
    prev.__mob_lp_pinned = nil
    bypass_pin_guard = true
    if not prev.REMOVED and type(prev.stop_hover) == 'function' then
      pcall(prev.stop_hover, prev)
    end
    bypass_pin_guard = false
  end

  function ATB_PIN_CARD_TOOLTIP(card)
    if not is_mobile_mode() or not card or card.REMOVED then return end
    if card.facing ~= 'front' or card.no_ui then return end
    if G and (card.area == G.deck or card.area == G.discard or G.debug_tooltip_toggle) then return end

    ATB_CLEAR_PINNED_TOOLTIP(card)
    G.__atb_pinned_card = card

    if card.children and card.children.h_popup then
      local popup = card.children.h_popup
      if card.align_h_popup and popup.alignment then
        local cfg = card:align_h_popup()
        if cfg then
          card.config.h_popup_config = cfg
          popup.alignment.type = cfg.type
          popup.alignment.offset = cfg.offset
          popup.alignment.prev_type = nil
          safe_call(popup, 'align_to_major')
        end
      end
    elseif Node and type(Node.hover) == 'function' then
      pcall(function()
        if card.generate_UIBox_ability_table then
          card.ability_UIBox_table = card:generate_UIBox_ability_table()
        end
        if G and G.UIDEF and G.UIDEF.card_h_popup then
          card.config.h_popup = G.UIDEF.card_h_popup(card)
        end
        if card.align_h_popup then
          card.config.h_popup_config = card:align_h_popup()
        end
        Node.hover(card)
      end)
    end
  end

  -- Enlarge standard gameplay cards slightly (leaving miniature view_deck & oversized boosters at native scale)
  if Card and type(Card.init) == 'function' then
    local raw_card_init = Card.init
    function Card:init(X, Y, W, H, card, center, params)
      local is_std_card = is_mobile_mode() and W and H and G and G.CARD_W and G.CARD_H
        and math.abs(W - G.CARD_W) < 0.05 and math.abs(H - G.CARD_H) < 0.05
      if is_std_card then
        W = W * MOBILE_CARD_SIZE_MULT
        H = H * MOBILE_CARD_SIZE_MULT
      end
      local ret = raw_card_init(self, X, Y, W, H, card, center, params)
      if is_mobile_mode() then
        self.click_timeout = 0.6
        if is_std_card then
          self.__mob_std_card = true
          self.T.scale = MOBILE_CARD_VISUAL_SCALE
          if self.VT then self.VT.scale = self.T.scale end
        end
      end
      return ret
    end
  end

  -- Enlarge Booster Pack CardArea height/width cleanly for mobile cards
  if CardArea and type(CardArea.init) == 'function' then
    local raw_cardarea_init = CardArea.init
    function CardArea:init(X, Y, W, H, config)
      if is_mobile_mode() and config and config.type == 'consumeable' and G and G.CARD_H and G.CARD_W
         and H and math.abs(H - 1.05 * G.CARD_H) < 0.05 then
        W = math.min(W * 1.08, 6.2 * G.CARD_W)
        H = 1.12 * G.CARD_H
        config.card_w = G.CARD_W * MOBILE_CARD_SIZE_MULT
      end
      return raw_cardarea_init(self, X, Y, W, H, config)
    end
  end

  -- Enlarge Shop CardAreas on mobile so enlarged cards clear borders & labels
  if G and G.UIDEF and type(G.UIDEF.shop) == 'function' then
    local raw_shop_uidef = G.UIDEF.shop
    G.UIDEF.shop = function(...)
      local ret = raw_shop_uidef(...)
      if is_mobile_mode() and G.CARD_W and G.CARD_H then
        if G.shop_jokers and G.shop_jokers.T then
          local jmax = (G.GAME and G.GAME.shop and G.GAME.shop.joker_max) or 2
          G.shop_jokers.card_w = G.CARD_W * MOBILE_CARD_SIZE_MULT
          G.shop_jokers.T.w = math.max(G.shop_jokers.T.w, jmax * 1.14 * G.CARD_W)
          G.shop_jokers.T.h = 1.12 * G.CARD_H
          safe_call(G.shop_jokers, 'hard_set_VT')
        end
        if G.shop_vouchers and G.shop_vouchers.T then
          G.shop_vouchers.T.h = 1.12 * G.CARD_H
          safe_call(G.shop_vouchers, 'hard_set_VT')
        end
        if G.shop_booster and G.shop_booster.T then
          G.shop_booster.T.h = math.max(G.shop_booster.T.h, 1.15 * G.CARD_H)
          safe_call(G.shop_booster, 'hard_set_VT')
        end
      end
      return ret
    end
  end

    -- Adjust Shop card price / buy / buy_and_use offsets for enlarged standard cards
  if type(create_shop_card_ui) == 'function' then
    local raw_create_shop_card_ui = create_shop_card_ui
    create_shop_card_ui = function(card, type_arg, area)
      local ret = raw_create_shop_card_ui(card, type_arg, area)
      if is_mobile_mode() and G and G.E_MANAGER and Event then
        G.E_MANAGER:add_event(Event({
          trigger = 'after',
          delay = 0.45,
          blocking = false,
          blockable = false,
          func = function()
            if card and not card.REMOVED and card.__mob_std_card and card.children then
              if card.children.price and card.children.price.alignment and card.children.price.alignment.offset then
                card.children.price.alignment.offset.y = 0.24
                card.children.price.alignment.prev_type = nil
                safe_call(card.children.price, 'align_to_major')
              end
              if card.children.buy_button and card.children.buy_button.alignment and card.children.buy_button.alignment.offset then
                card.children.buy_button.alignment.offset.y = -0.16
                card.children.buy_button.alignment.prev_type = nil
                safe_call(card.children.buy_button, 'align_to_major')
              end
              if card.children.buy_and_use_button and card.children.buy_and_use_button.alignment and card.children.buy_and_use_button.alignment.offset then
                card.children.buy_and_use_button.alignment.offset.x = -0.16
                card.children.buy_and_use_button.alignment.prev_type = nil
                safe_call(card.children.buy_and_use_button, 'align_to_major')
              end
            end
            return true
          end,
        }))
      end
      return ret
    end
  end

  -- Slightly lower G.shop on mobile so $ price tags always clear enlarged G.jokers bottom edge
  if Game and type(Game.update_shop) == 'function' then
    local raw_update_shop = Game.update_shop
    function Game:update_shop(dt)
      local was_complete = G.STATE_COMPLETE
      local ret = raw_update_shop(self, dt)
      if is_mobile_mode() and not was_complete and G.E_MANAGER and Event then
        G.E_MANAGER:add_event(Event({
          trigger = 'after',
          delay = 0.05,
          blocking = false,
          blockable = false,
          func = function()
            if G.STATE == G.STATES.SHOP and G.shop and G.shop.alignment and G.shop.alignment.offset
               and G.shop.alignment.offset.y < -5.05 then
              G.shop.alignment.offset.y = -4.95
            end
            return true
          end,
        }))
      end
      return ret
    end
  end

  -- Smart tooltip placement away from fingers and screen edges
  if Card and type(Card.align_h_popup) == 'function' then
    local raw_align_h_popup = Card.align_h_popup
    function Card:align_h_popup()
      if not is_mobile_mode() then
        return raw_align_h_popup(self)
      end
      local area = self.area
      local area_type = area and area.config and area.config.type
      local popup_direction, ox, oy = 'tm', 0, -0.45

      if (self.children and self.children.buy_button)
         or area_type == 'shop'
         or (G and area == G.pack_cards)
         or (area and area.config and area.config.view_deck) then
        if self.T and self.T.x < 7.5 then
          popup_direction, ox, oy = 'cr', 0.25, 0
        else
          popup_direction, ox, oy = 'cl', -0.25, 0
        end
      elseif G and area == G.hand then
        popup_direction, ox, oy = 'tm', 0, (self.highlighted and -0.35 or -0.40)
      elseif G and area == G.jokers then
        popup_direction, ox, oy = 'bm', 0, 0.35
      elseif (G and area == G.consumeables)
             or (self.T and G and G.CARD_H and self.T.y < G.CARD_H * 0.8) then
        if (G and area == G.consumeables) or (self.T and G and G.TILE_W and self.T.x > G.TILE_W * 0.55) then
          popup_direction, ox, oy = 'cl', -0.25, 0.25
        else
          popup_direction, ox, oy = 'bm', 0, 0.35
        end
      end

      return {
        major = (self.children and self.children.focused_ui) or self,
        parent = self,
        xy_bond = 'Strong',
        r_bond = 'Weak',
        wh_bond = 'Weak',
        offset = { x = ox, y = oy },
        type = popup_direction,
      }
    end
  end

  if Card and type(Card.highlight) == 'function' then
    local raw_card_highlight = Card.highlight
    function Card:highlight(is_highlighted)
      local ret = raw_card_highlight(self, is_highlighted)
      if is_mobile_mode() then
        if is_highlighted then
          if self.children and self.children.use_button and self.children.use_button.alignment then
            local al = self.children.use_button.alignment
            al.offset = al.offset or { x = 0, y = 0 }
            if G and (self.area == G.jokers or self.area == G.consumeables) then
              local unit_px = (G.TILESIZE and G.TILESCALE) and (G.TILESIZE * G.TILESCALE) or 1
              local vis_right = (G.__mob_win_w or 0) / math.max(1, unit_px) - ((G.ROOM and G.ROOM.T and G.ROOM.T.x) or 0)
              if vis_right > 0 and self.T and (self.T.x + self.T.w + 1.25 > vis_right) then
                al.type = 'cl'
                al.offset.x = 0.24
                al.offset.y = 0
              else
                al.offset.x = (self.ability and self.ability.consumeable and -0.1 or 0) - 0.26
                al.offset.y = 0
              end
              al.prev_type = nil
              safe_call(self.children.use_button, 'align_to_major')
            elseif G and self.area == G.pack_cards then
              al.offset.y = 0.78
              al.prev_type = nil
              safe_call(self.children.use_button, 'align_to_major')
            end
          end
          ATB_PIN_CARD_TOOLTIP(self)
          M.haptic(0.012)
        elseif G and G.__atb_pinned_card == self then
          ATB_CLEAR_PINNED_TOOLTIP()
        end
      end
      return ret
    end
  end

  if Card and type(Card.click) == 'function' then
    local raw_card_click = Card.click
    function Card:click()
      local ret = raw_card_click(self)
      if is_mobile_mode() and G and self.facing == 'front'
         and self.area ~= G.hand and self.area ~= G.deck and self.area ~= G.discard
         and not self.highlighted then
        if G.__atb_pinned_card == self then
          ATB_CLEAR_PINNED_TOOLTIP()
        else
          ATB_PIN_CARD_TOOLTIP(self)
          M.haptic(0.012)
        end
      end
      return ret
    end
  end

  if Card and type(Card.hover) == 'function' then
    local raw_card_hover = Card.hover
    function Card:hover()
      if is_mobile_mode() and self.children and self.children.h_popup then
        return
      end
      return raw_card_hover(self)
    end
  end

  if Card and type(Card.stop_hover) == 'function' then
    local raw_card_stop_hover = Card.stop_hover
    function Card:stop_hover()
      if not bypass_pin_guard and is_mobile_mode() and G and G.__atb_pinned_card == self
         and not self.REMOVED and not G.OVERLAY_MENU
         and (self.highlighted or self.__mob_lp_pinned or (self.area ~= G.hand and self.area ~= G.deck and self.area ~= G.discard)) then
        return
      end
      if G and G.__atb_pinned_card == self then
        G.__atb_pinned_card = nil
      end
      self.__mob_lp_pinned = nil
      return raw_card_stop_hover(self)
    end
  end

  if Card and type(Card.remove) == 'function' then
    local raw_card_remove = Card.remove
    function Card:remove()
      if G and G.__atb_pinned_card == self then
        ATB_CLEAR_PINNED_TOOLTIP()
      end
      return raw_card_remove(self)
    end
  end

  -- Haptics on Play / Discard
  if G and G.FUNCS then
    for _, fname in ipairs({ 'play_cards_from_highlighted', 'discard_cards_from_highlighted' }) do
      if type(G.FUNCS[fname]) == 'function' then
        local raw_fn = G.FUNCS[fname]
        G.FUNCS[fname] = function(...)
          M.haptic(0.022)
          return raw_fn(...)
        end
      end
    end

    -- Accidental-sell 2-tap protection on mobile
    if type(G.FUNCS.sell_card) == 'function' then
      local raw_sell_card = G.FUNCS.sell_card
      G.FUNCS.sell_card = function(e)
        if is_mobile_mode() and G.SETTINGS and G.SETTINGS.mobile_confirm_sell ~= false then
          local card = e and e.config and e.config.ref_table
          local now = (love.timer and love.timer.getTime()) or 0
          if pending_sell.card ~= card or (now - pending_sell.time) > 2.5 then
            pending_sell.card = card
            pending_sell.time = now
            M.stats.sell_guard_blocks = M.stats.sell_guard_blocks + 1
            local lang = (G.SETTINGS and G.SETTINGS.language) or 'zh_CN'
            local msg = (lang == 'zh_CN' or lang == 'zh_TW') and '再次点击确认出售' or 'Tap Sell again to confirm'
            M.show_toast(msg, 2.2)
            M.haptic(0.014)
            return
          end
          pending_sell.card = nil
          pending_sell.time = -10
        end
        M.haptic(0.020)
        return raw_sell_card(e)
      end
    end

    -- Mobile Settings tab callbacks
    G.FUNCS.mob_change_fps_cap = function(args)
      local map = { 60, 90, 120 }
      local cap = map[args and args.to_key or 1] or 60
      G.SETTINGS.mobile_fps_cap = cap
      if not flags.fps_cap and not flags.bench then G.FPS_CAP = cap end
      M.haptic(0.010)
      if G.save_settings then pcall(G.save_settings, G) end
    end

    G.FUNCS.mob_change_render_cap = function(args)
      local map = { 720, 960, 0 }
      local cap = map[args and args.to_key or 2]
      if cap == nil then cap = 960 end
      G.SETTINGS.mobile_render_cap = cap
      M.haptic(0.010)
      love.resize(love.graphics.getDimensions())
      if G.save_settings then pcall(G.save_settings, G) end
    end

    G.FUNCS.mob_toggle_haptics = function(val)
      if val then M.haptic(0.016) end
      if G.save_settings then pcall(G.save_settings, G) end
    end

    G.FUNCS.mob_toggle_perf_hud = function(val)
      set_perf_hud(val)
      if G.save_settings then pcall(G.save_settings, G) end
    end

    G.FUNCS.mob_toggle_tabletop = function(val)
      if not val then M.fold.dismissed = false end
      love.resize(love.graphics.getDimensions())
      if G.save_settings then pcall(G.save_settings, G) end
    end
  end

  -- -------------------------------------------------------------------------
  -- Per-Profile (P1 / P2 / P3) Save Export & Import (File SAF + Clipboard)
  -- -------------------------------------------------------------------------
  do
    local SAVE_FILE_NAMES = { 'profile.jkr', 'meta.jkr', 'save.jkr', 'unlock_notify.jkr' }
    local save_io_nonce = 0
    local last_save_io_poll = -1
    M._save_io_status = ''
    M._save_io_status_err = false

    local function utf8_from_cp(cp)
      if cp <= 0x7F then
        return string.char(cp)
      elseif cp <= 0x7FF then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + (cp % 0x40))
      elseif cp <= 0xFFFF then
        return string.char(
          0xE0 + math.floor(cp / 0x1000),
          0x80 + (math.floor(cp / 0x40) % 0x40),
          0x80 + (cp % 0x40)
        )
      elseif cp <= 0x10FFFF then
        return string.char(
          0xF0 + math.floor(cp / 0x40000),
          0x80 + (math.floor(cp / 0x1000) % 0x40),
          0x80 + (math.floor(cp / 0x40) % 0x40),
          0x80 + (cp % 0x40)
        )
      end
      return '?'
    end

    local function json_escape_str(s)
      s = tostring(s)
      s = s:gsub('\\', '\\\\')
        :gsub('"', '\\"')
        :gsub('\b', '\\b')
        :gsub('\f', '\\f')
        :gsub('\n', '\\n')
        :gsub('\r', '\\r')
        :gsub('\t', '\\t')
      s = s:gsub('[%z\1-\31]', function(c)
        return string.format('\\u%04x', string.byte(c))
      end)
      return '"' .. s .. '"'
    end

    local function json_encode(v)
      local tv = type(v)
      if v == nil then
        return 'null'
      elseif tv == 'boolean' then
        return v and 'true' or 'false'
      elseif tv == 'number' then
        if v ~= v or v == math.huge or v == -math.huge then return 'null' end
        return string.format('%.15g', v)
      elseif tv == 'string' then
        return json_escape_str(v)
      elseif tv == 'table' then
        local is_arr = true
        local max_i = 0
        local count = 0
        for k, _ in pairs(v) do
          count = count + 1
          if type(k) ~= 'number' or k < 1 or math.floor(k) ~= k then
            is_arr = false
            break
          end
          if k > max_i then max_i = k end
        end
        if is_arr and count > 0 and max_i == count then
          local parts = {}
          for i = 1, max_i do parts[i] = json_encode(v[i]) end
          return '[' .. table.concat(parts, ',') .. ']'
        end
        local parts = {}
        local idx = 0
        for k, val in pairs(v) do
          idx = idx + 1
          parts[idx] = json_escape_str(k) .. ':' .. json_encode(val)
        end
        return '{' .. table.concat(parts, ',') .. '}'
      end
      return 'null'
    end

    local function json_decode(str)
      if type(str) ~= 'string' then return nil, 'not a string' end
      local len = #str
      local pos = 1
      local function skip_ws()
        while pos <= len do
          local b = str:byte(pos)
          if b == 32 or b == 9 or b == 10 or b == 13 then pos = pos + 1 else break end
        end
      end
      local parse_val
      local function parse_str()
        pos = pos + 1 -- skip opening "
        local out = {}
        local oidx = 0
        local start = pos
        while pos <= len do
          local b = str:byte(pos)
          if b == 34 then -- "
            if pos > start then oidx = oidx + 1; out[oidx] = str:sub(start, pos - 1) end
            pos = pos + 1
            return table.concat(out)
          elseif b == 92 then -- \
            if pos > start then oidx = oidx + 1; out[oidx] = str:sub(start, pos - 1) end
            pos = pos + 1
            local esc = str:sub(pos, pos)
            if esc == '"' or esc == '\\' or esc == '/' then
              oidx = oidx + 1; out[oidx] = esc
            elseif esc == 'b' then oidx = oidx + 1; out[oidx] = '\b'
            elseif esc == 'f' then oidx = oidx + 1; out[oidx] = '\f'
            elseif esc == 'n' then oidx = oidx + 1; out[oidx] = '\n'
            elseif esc == 'r' then oidx = oidx + 1; out[oidx] = '\r'
            elseif esc == 't' then oidx = oidx + 1; out[oidx] = '\t'
            elseif esc == 'u' then
              local hex = str:sub(pos + 1, pos + 4)
              local cp = tonumber(hex, 16)
              if not cp then return nil, 'bad unicode escape' end
              pos = pos + 4
              if cp >= 0xD800 and cp <= 0xDBFF and str:sub(pos + 1, pos + 2) == '\\u' then
                local low = tonumber(str:sub(pos + 3, pos + 6), 16)
                if low and low >= 0xDC00 and low <= 0xDFFF then
                  cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                  pos = pos + 6
                end
              end
              oidx = oidx + 1; out[oidx] = utf8_from_cp(cp)
            else
              return nil, 'invalid escape'
            end
            pos = pos + 1
            start = pos
          else
            pos = pos + 1
          end
        end
        return nil, 'unterminated string'
      end
      local function parse_num()
        local s = str:match('^-?%d+%.?%d*[eE]?[+-]?%d*', pos)
        if not s or #s == 0 then return nil, 'invalid number' end
        local n = tonumber(s)
        if not n then return nil, 'invalid number' end
        pos = pos + #s
        return n
      end
      local function parse_arr()
        pos = pos + 1
        local arr = {}
        local idx = 0
        skip_ws()
        if str:byte(pos) == 93 then pos = pos + 1; return arr end
        while pos <= len do
          local v, err = parse_val()
          if err then return nil, err end
          idx = idx + 1; arr[idx] = v
          skip_ws()
          local ch = str:byte(pos)
          if ch == 44 then pos = pos + 1
          elseif ch == 93 then pos = pos + 1; return arr
          else return nil, 'expected , or ]' end
        end
        return nil, 'unterminated array'
      end
      local function parse_obj()
        pos = pos + 1
        local obj = {}
        skip_ws()
        if str:byte(pos) == 125 then pos = pos + 1; return obj end
        while pos <= len do
          skip_ws()
          if str:byte(pos) ~= 34 then return nil, 'expected string key' end
          local k, kerr = parse_str()
          if kerr then return nil, kerr end
          skip_ws()
          if str:byte(pos) ~= 58 then return nil, 'expected :' end
          pos = pos + 1
          local v, verr = parse_val()
          if verr then return nil, verr end
          obj[k] = v
          skip_ws()
          local ch = str:byte(pos)
          if ch == 44 then pos = pos + 1
          elseif ch == 125 then pos = pos + 1; return obj
          else return nil, 'expected , or }' end
        end
        return nil, 'unterminated object'
      end
      parse_val = function()
        skip_ws()
        local b = str:byte(pos)
        if b == 34 then return parse_str()
        elseif b == 123 then return parse_obj()
        elseif b == 91 then return parse_arr()
        elseif b == 116 and str:sub(pos, pos + 3) == 'true' then pos = pos + 4; return true
        elseif b == 102 and str:sub(pos, pos + 4) == 'false' then pos = pos + 5; return false
        elseif b == 110 and str:sub(pos, pos + 3) == 'null' then pos = pos + 4; return nil
        elseif b == 45 or (b and b >= 48 and b <= 57) then return parse_num()
        end
        return nil, 'unexpected token at ' .. pos
      end
      local val, err = parse_val()
      if err then return nil, err end
      return val, nil
    end

    local function is_valid_slot(slot)
      return type(slot) == 'number' and (slot == 1 or slot == 2 or slot == 3)
    end

    local function decode_jkr_to_table(raw_bytes)
      if type(raw_bytes) ~= 'string' or #raw_bytes == 0 then return nil, nil, 'empty file' end
      local lua_str = raw_bytes
      local compressed = raw_bytes
      if lua_str:sub(1, 6) ~= 'return' then
        local ok_d, dec = pcall(love.data.decompress, 'string', 'deflate', raw_bytes)
        if not ok_d or type(dec) ~= 'string' then
          return nil, nil, 'deflate decompress failed'
        end
        lua_str = dec
      else
        compressed = love.data.compress('string', 'deflate', raw_bytes, 1)
      end
      if lua_str:sub(1, 6) ~= 'return' then
        return nil, nil, 'missing return header'
      end
      local ok_u, tbl = pcall(STR_UNPACK, lua_str)
      if not ok_u or type(tbl) ~= 'table' then
        return nil, nil, 'invalid lua table'
      end
      return tbl, compressed, nil
    end

    function M.get_profile_summary(slot)
      slot = tonumber(slot) or 1
      if not is_valid_slot(slot) then return { slot = slot, exists = false } end
      local prefix = slot .. '/'
      local has_prof = love.filesystem.getInfo(prefix .. 'profile.jkr') ~= nil
      local has_meta = love.filesystem.getInfo(prefix .. 'meta.jkr') ~= nil
      local has_run = love.filesystem.getInfo(prefix .. 'save.jkr') ~= nil
      local exists = has_prof or has_meta or has_run
      local summary = {
        slot = slot,
        exists = exists,
        name = 'P' .. slot,
        wins = 0,
        losses = 0,
        hands = 0,
        has_run = has_run,
        has_meta = has_meta,
      }
      if has_prof then
        local raw = love.filesystem.read(prefix .. 'profile.jkr')
        local tbl = raw and decode_jkr_to_table(raw) or nil
        if tbl then
          if type(tbl.name) == 'string' and tbl.name ~= '' then summary.name = tbl.name end
          if tbl.career_stats then
            summary.wins = tonumber(tbl.career_stats.c_wins) or 0
            summary.losses = tonumber(tbl.career_stats.c_losses) or 0
            summary.hands = tonumber(tbl.career_stats.c_hands_played) or 0
          end
        end
      elseif G and G.PROFILES and G.PROFILES[slot] and G.PROFILES[slot].career_stats and slot == (G.SETTINGS and G.SETTINGS.profile) then
        summary.exists = true
        summary.wins = tonumber(G.PROFILES[slot].career_stats.c_wins) or 0
        summary.losses = tonumber(G.PROFILES[slot].career_stats.c_losses) or 0
        summary.hands = tonumber(G.PROFILES[slot].career_stats.c_hands_played) or 0
      end
      return summary
    end

    function M.export_profile_json(slot)
      slot = tonumber(slot)
      if not is_valid_slot(slot) then return nil, 'invalid slot' end
      if G and G.PROFILES and G.PROFILES[slot] and slot == (G.SETTINGS and G.SETTINGS.profile) and type(compress_and_save) == 'function' then
        if not love.filesystem.getInfo(tostring(slot)) then
          love.filesystem.createDirectory(tostring(slot))
        end
        pcall(compress_and_save, slot .. '/profile.jkr', G.PROFILES[slot])
      end
      local prefix = slot .. '/'
      local files = {}
      local count = 0
      for i = 1, #SAVE_FILE_NAMES do
        local fname = SAVE_FILE_NAMES[i]
        local path = prefix .. fname
        if love.filesystem.getInfo(path) then
          local raw = love.filesystem.read(path)
          if type(raw) == 'string' and #raw > 0 then
            files[fname] = love.data.encode('string', 'base64', raw)
            count = count + 1
          end
        end
      end
      if count == 0 then return nil, 'empty' end
      local summary = M.get_profile_summary(slot)
      local payload = {
        format = 'balatro_profile_v1',
        version = 1,
        slot = slot,
        source = IS_ANDROID and 'android' or 'desktop',
        profile_name = summary.name or ('P' .. slot),
        exported_at = os.date('!%Y-%m-%dT%H:%M:%SZ'),
        stats = {
          name = summary.name,
          c_wins = summary.wins,
          c_losses = summary.losses,
          c_hands_played = summary.hands,
          has_active_run = summary.has_run,
        },
        files = files,
      }
      return json_encode(payload), summary
    end

    local function profile_has_progress(prof_tbl, slot)
      if type(prof_tbl) == 'table' and type(prof_tbl.career_stats) == 'table' then
        local cs = prof_tbl.career_stats
        if (tonumber(cs.c_hands_played) or 0) > 0
           or (tonumber(cs.c_rounds) or 0) > 0
           or (tonumber(cs.c_wins) or 0) > 0
           or (tonumber(cs.c_losses) or 0) > 0 then
          return true
        end
      end
      if slot and love.filesystem and love.filesystem.getInfo then
        if love.filesystem.getInfo(tostring(slot) .. '/save.jkr') then
          return true
        end
      end
      return false
    end

    local function sync_tutorial_complete_for_progress(has_prog)
      if not has_prog or not G or not G.SETTINGS then return end
      local changed = (not G.SETTINGS.tutorial_complete)
      G.SETTINGS.tutorial_complete = true
      G.SETTINGS.tutorial_progress = nil
      if G.MAIN_MENU_UI and type(G.MAIN_MENU_UI.get_UIE_by_ID) == 'function' then
        local play_btn = G.MAIN_MENU_UI:get_UIE_by_ID('main_menu_play')
        if play_btn and play_btn.config and play_btn.config.button == 'start_run' then
          play_btn.config.button = 'setup_run'
        end
      end
      if changed and type(G.save_settings) == 'function' then
        pcall(G.save_settings, G)
      end
    end

    function M.import_profile_json(slot, json_text)
      slot = tonumber(slot)
      if not is_valid_slot(slot) then return false, 'invalid slot' end
      if type(json_text) ~= 'string' or #json_text == 0 then return false, 'empty input' end
      local trimmed = json_text:match('^%s*(.-)%s*$')
      if not trimmed or trimmed:sub(1, 1) ~= '{' then return false, 'not json' end

      local obj, jerr = json_decode(trimmed)
      if not obj or type(obj) ~= 'table' then return false, 'bad json: ' .. tostring(jerr) end

      local raw_files = {}
      if obj.format == 'balatro_profile_v1' and type(obj.files) == 'table' then
        for i = 1, #SAVE_FILE_NAMES do
          local fname = SAVE_FILE_NAMES[i]
          local b64 = obj.files[fname]
          if type(b64) == 'string' and #b64 > 0 then
            local ok_b, decoded = pcall(love.data.decode, 'string', 'base64', b64)
            if not ok_b or type(decoded) ~= 'string' then
              return false, 'bad base64 in ' .. fname
            end
            raw_files[fname] = decoded
          end
        end
      elseif obj.game_id == 'balatro' and type(obj.data) == 'table' then
        -- Legacy main-branch web export format compatibility
        local src_slot = nil
        local preferred = tonumber(obj.slot)
        local candidates = is_valid_slot(preferred) and { preferred, 1, 2, 3 } or { 1, 2, 3 }
        for ci = 1, #candidates do
          local cs = candidates[ci]
          if type(obj.data[cs .. '/profile.jkr']) == 'string' or type(obj.data[cs .. '/meta.jkr']) == 'string' then
            src_slot = cs
            break
          end
        end
        if not src_slot then return false, 'no profile data in web save' end
        for i = 1, #SAVE_FILE_NAMES do
          local fname = SAVE_FILE_NAMES[i]
          local v = obj.data[src_slot .. '/' .. fname]
          if type(v) == 'string' and #v > 0 then
            raw_files[fname] = v
          end
        end
      else
        return false, 'unsupported save format'
      end

      if not raw_files['profile.jkr'] and not raw_files['meta.jkr'] then
        return false, 'missing profile.jkr/meta.jkr'
      end

      -- Strict validation before writing anything
      local validated = {}
      local decoded_prof = nil
      for i = 1, #SAVE_FILE_NAMES do
        local fname = SAVE_FILE_NAMES[i]
        local raw = raw_files[fname]
        if raw then
          if fname == 'unlock_notify.jkr' then
            validated[fname] = raw
          else
            local tbl, comp, derr = decode_jkr_to_table(raw)
            if not tbl or not comp then
              return false, fname .. ': ' .. tostring(derr)
            end
            validated[fname] = comp
            if fname == 'profile.jkr' then decoded_prof = tbl end
          end
        end
      end

      -- Write validated files into target slot
      local dir = tostring(slot)
      if not love.filesystem.getInfo(dir) then
        love.filesystem.createDirectory(dir)
      end
      for fname, bytes in pairs(validated) do
        local ok_w, err_w = love.filesystem.write(dir .. '/' .. fname, bytes)
        if not ok_w then return false, 'write failed: ' .. tostring(err_w) end
      end
      -- Prevent stale active run bleed if imported bundle has no save.jkr
      if not validated['save.jkr'] and love.filesystem.getInfo(dir .. '/save.jkr') then
        pcall(love.filesystem.remove, dir .. '/save.jkr')
      end

      -- Live reload target profile
      if G and G.PROFILES then
        local active = (G.SETTINGS and G.SETTINGS.profile) or 1
        if decoded_prof then
          G.PROFILES[slot] = decoded_prof
        end
        if slot == active then
          G.SAVED_GAME = nil
          G.DISCOVER_TALLIES = nil
          G.PROGRESS = nil
          G.PROFILES[slot] = {}
          if type(G.load_profile) == 'function' then pcall(G.load_profile, G, slot) end
          if type(G.init_item_prototypes) == 'function' then pcall(G.init_item_prototypes, G) end
          if G.STAGE == (G.STAGES and G.STAGES.RUN) and type(G.delete_run) == 'function' and type(G.main_menu) == 'function' then
            pcall(G.delete_run, G)
            pcall(G.main_menu, G)
          end
        end
      end

      -- Auto-skip beginner tutorial when importing a progressed save or active run
      local has_prog = (validated['save.jkr'] ~= nil) or profile_has_progress(decoded_prof, slot)
      sync_tutorial_complete_for_progress(has_prog)

      local s = M.get_profile_summary(slot)
      local info = string.format('P%d (%dW/%dL%s)', slot, s.wins, s.losses, s.has_run and ', run' or '')
      return true, info
    end

    if Game and type(Game.load_profile) == 'function' then
      local raw_load_profile = Game.load_profile
      function Game:load_profile(_profile, ...)
        local ret = raw_load_profile(self, _profile, ...)
        local slot = _profile or (self.SETTINGS and self.SETTINGS.profile) or 1
        local p = self.PROFILES and self.PROFILES[slot]
        if profile_has_progress(p, slot) then
          sync_tutorial_complete_for_progress(true)
        end
        return ret
      end
    end

    local function set_io_status(msg, is_err)
      M._save_io_status = msg or ''
      M._save_io_status_err = not not is_err
    end

    local function refresh_save_transfer_modal()
      if G and G.OVERLAY_MENU and G.FUNCS and G.FUNCS.mob_open_save_transfer then
        G.FUNCS.mob_open_save_transfer({ keep_status = true })
      end
    end

    function M.request_export_profile(slot, mode)
      local is_zh = ((G and G.SETTINGS and G.SETTINGS.language) == 'zh_CN' or (G and G.SETTINGS and G.SETTINGS.language) == 'zh_TW')
      local json_str, info = M.export_profile_json(slot)
      if not json_str then
        set_io_status(is_zh and ('P' .. tostring(slot) .. ' 是空存档，无法导出') or ('P' .. tostring(slot) .. ' is empty'), true)
        refresh_save_transfer_modal()
        return false
      end
      if mode == 'clipboard' then
        if love.system and love.system.setClipboardText then
          love.system.setClipboardText(json_str)
        end
        set_io_status(is_zh and ('P' .. slot .. ' 已复制到剪贴板 (' .. #json_str .. 'B)') or ('P' .. slot .. ' copied (' .. #json_str .. 'B)'), false)
        M.haptic(0.016)
        refresh_save_transfer_modal()
        return true
      end
      local fname = string.format('balatro_P%d_%s.json', slot, os.date('%Y%m%d_%H%M%S'))
      if IS_ANDROID then
        save_io_nonce = save_io_nonce + 1
        local ok_d = love.filesystem.write('save_io_export_data.json', json_str)
        local req = string.format('action=export\nslot=%d\nid=%d\nfilename=%s\n', slot, save_io_nonce, fname)
        local ok_r = love.filesystem.write('save_io_req.txt', req)
        if ok_d and ok_r then
          set_io_status(is_zh and ('正在打开系统保存对话框 (P' .. slot .. ')...') or ('Opening Save dialog (P' .. slot .. ')...'), false)
        else
          set_io_status(is_zh and '写入导出请求失败' or 'Export request write failed', true)
        end
      else
        if not love.filesystem.getInfo('exports') then love.filesystem.createDirectory('exports') end
        local p1 = 'exports/' .. fname
        local p2 = string.format('exports/balatro_P%d.json', slot)
        local ok1 = love.filesystem.write(p1, json_str)
        love.filesystem.write(p2, json_str)
        if ok1 then
          set_io_status(is_zh and ('已导出 ' .. p2) or ('Exported ' .. p2), false)
        else
          set_io_status(is_zh and '写入导出文件失败' or 'Failed writing export file', true)
        end
      end
      M.haptic(0.016)
      refresh_save_transfer_modal()
      return true
    end

    function M.request_import_profile(slot, mode)
      local is_zh = ((G and G.SETTINGS and G.SETTINGS.language) == 'zh_CN' or (G and G.SETTINGS and G.SETTINGS.language) == 'zh_TW')
      if mode == 'clipboard' then
        local txt = (love.system and love.system.getClipboardText) and love.system.getClipboardText() or ''
        local ok, msg = M.import_profile_json(slot, txt)
        if ok then
          set_io_status(is_zh and ('P' .. slot .. ' 导入成功: ' .. tostring(msg)) or ('Imported ' .. tostring(msg)), false)
        else
          set_io_status(is_zh and ('P' .. slot .. ' 导入失败: ' .. tostring(msg)) or ('Import failed: ' .. tostring(msg)), true)
        end
        M.haptic(ok and 0.020 or 0.010)
        refresh_save_transfer_modal()
        return ok
      end
      if IS_ANDROID then
        save_io_nonce = save_io_nonce + 1
        local req = string.format('action=import\nslot=%d\nid=%d\nfilename=balatro_P%d.json\n', slot, save_io_nonce, slot)
        local ok_r = love.filesystem.write('save_io_req.txt', req)
        if ok_r then
          set_io_status(is_zh and ('请选择 P' .. slot .. ' 存档 JSON 文件...') or ('Choose JSON file for P' .. slot .. '...'), false)
        else
          set_io_status(is_zh and '打开导入选择器失败' or 'Failed launching file picker', true)
        end
        M.haptic(0.016)
        refresh_save_transfer_modal()
        return ok_r
      else
        local candidates = {
          string.format('exports/import_P%d.json', slot),
          string.format('exports/balatro_P%d.json', slot),
        }
        local txt = nil
        for i = 1, #candidates do
          if love.filesystem.getInfo(candidates[i]) then
            txt = love.filesystem.read(candidates[i])
            if txt and #txt > 0 then break end
          end
        end
        if not txt or #txt == 0 then
          set_io_status(is_zh and ('未找到 exports/balatro_P' .. slot .. '.json') or ('Missing exports/balatro_P' .. slot .. '.json'), true)
          refresh_save_transfer_modal()
          return false
        end
        local ok, msg = M.import_profile_json(slot, txt)
        if ok then
          set_io_status(is_zh and ('P' .. slot .. ' 导入成功: ' .. tostring(msg)) or ('Imported ' .. tostring(msg)), false)
        else
          set_io_status(is_zh and ('P' .. slot .. ' 导入失败: ' .. tostring(msg)) or ('Import failed: ' .. tostring(msg)), true)
        end
        refresh_save_transfer_modal()
        return ok
      end
    end

    function M.poll_save_io_result(now)
      if not IS_ANDROID then return end
      if now - last_save_io_poll < 0.25 then return end
      last_save_io_poll = now
      if not love.filesystem.getInfo('save_io_res.txt') then return end
      local txt = love.filesystem.read('save_io_res.txt')
      pcall(love.filesystem.remove, 'save_io_res.txt')
      if type(txt) ~= 'string' or #txt == 0 then return end
      local kv = {}
      for line in txt:gmatch('[^\r\n]+') do
        local k, v = line:match('^([%w_]+)%s*=%s*(.*)$')
        if k then kv[k] = v end
      end
      local status = kv.status or 'error'
      local action = kv.action or ''
      local slot = tonumber(kv.slot) or 1
      local is_zh = ((G and G.SETTINGS and G.SETTINGS.language) == 'zh_CN' or (G and G.SETTINGS and G.SETTINGS.language) == 'zh_TW')
      if status == 'cancel' then
        set_io_status(is_zh and '已取消操作' or 'Cancelled', false)
      elseif status ~= 'ok' then
        set_io_status((is_zh and '操作失败: ' or 'Failed: ') .. tostring(kv.message or status), true)
      elseif action == 'export' then
        set_io_status(is_zh and ('P' .. slot .. ' 导出完成！') or ('P' .. slot .. ' exported!'), false)
      elseif action == 'import' then
        local data = love.filesystem.read('save_io_import_data.json')
        pcall(love.filesystem.remove, 'save_io_import_data.json')
        local ok, msg = M.import_profile_json(slot, data or '')
        if ok then
          set_io_status(is_zh and ('P' .. slot .. ' 导入成功: ' .. tostring(msg)) or ('Imported ' .. tostring(msg)), false)
        else
          set_io_status(is_zh and ('P' .. slot .. ' 导入失败: ' .. tostring(msg)) or ('Import failed: ' .. tostring(msg)), true)
        end
      end
      refresh_save_transfer_modal()
    end

    local function build_save_transfer_box()
      local lang = (G and G.SETTINGS and G.SETTINGS.language) or 'zh_CN'
      local is_zh = (lang == 'zh_CN' or lang == 'zh_TW')
      local active_slot = (G and G.SETTINGS and G.SETTINGS.profile) or 1
      local rows = {}
      rows[#rows + 1] = {
        n = G.UIT.R,
        config = { align = 'cm', padding = 0.08 },
        nodes = {
          { n = G.UIT.T, config = { text = is_zh and '配置导入 / 导出 (P1 / P2 / P3)' or 'Profile Save Transfer (P1 / P2 / P3)', scale = 0.48, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
        },
      }
      if M._save_io_status and M._save_io_status ~= '' then
        rows[#rows + 1] = {
          n = G.UIT.R,
          config = { align = 'cm', padding = 0.06, r = 0.08, colour = M._save_io_status_err and G.C.RED or G.C.GREEN, minw = 7.4 },
          nodes = {
            { n = G.UIT.T, config = { text = M._save_io_status, scale = 0.34, colour = G.C.WHITE, shadow = true } },
          },
        }
      end
      for slot = 1, 3 do
        local s = M.get_profile_summary(slot)
        local tag_txt = (slot == active_slot) and (is_zh and ('P' .. slot .. ' 当前') or ('P' .. slot .. ' *')) or ('P' .. slot)
        local detail_txt
        if s.exists then
          detail_txt = is_zh
            and string.format('%d胜/%d负%s', s.wins, s.losses, s.has_run and '·续局' or '')
            or string.format('%dW/%dL%s', s.wins, s.losses, s.has_run and '·Run' or '')
        else
          detail_txt = is_zh and '空存档' or 'Empty'
        end
        rows[#rows + 1] = {
          n = G.UIT.R,
          config = { align = 'cm', padding = 0.07, r = 0.1, colour = (slot == active_slot) and G.C.UI.BACKGROUND_LIGHT or G.C.BLACK, emboss = 0.04, minw = 8.4 },
          nodes = {
            {
              n = G.UIT.C,
              config = { align = 'cl', padding = 0.05, minw = 2.65 },
              nodes = {
                { n = G.UIT.R, config = { align = 'cl' }, nodes = { { n = G.UIT.T, config = { text = tag_txt, scale = 0.42, colour = (slot == active_slot) and G.C.GOLD or G.C.WHITE, shadow = true } } } },
                { n = G.UIT.R, config = { align = 'cl' }, nodes = { { n = G.UIT.T, config = { text = detail_txt, scale = 0.30, colour = G.C.UI.TEXT_LIGHT } } } },
              },
            },
            UIBox_button({ col = true, button = 'mob_save_export_file', ref_table = { slot = slot }, label = { is_zh and '导出' or 'Export' }, colour = G.C.BLUE, scale = 0.34, minw = 1.25, minh = 0.62 }),
            { n = G.UIT.C, config = { align = 'cm', minw = 0.12 }, nodes = {} },
            UIBox_button({ col = true, button = 'mob_save_import_file', ref_table = { slot = slot }, label = { is_zh and '导入' or 'Import' }, colour = G.C.ORANGE, scale = 0.34, minw = 1.25, minh = 0.62 }),
            { n = G.UIT.C, config = { align = 'cm', minw = 0.12 }, nodes = {} },
            UIBox_button({ col = true, button = 'mob_save_export_clip', ref_table = { slot = slot }, label = { is_zh and '复制' or 'Copy' }, colour = G.C.GREEN, scale = 0.34, minw = 1.20, minh = 0.62 }),
            { n = G.UIT.C, config = { align = 'cm', minw = 0.12 }, nodes = {} },
            UIBox_button({ col = true, button = 'mob_save_import_clip', ref_table = { slot = slot }, label = { is_zh and '粘贴' or 'Paste' }, colour = G.C.PURPLE, scale = 0.34, minw = 1.20, minh = 0.62 }),
          },
        }
      end
      rows[#rows + 1] = {
        n = G.UIT.R,
        config = { align = 'cm', padding = 0.05 },
        nodes = {
          { n = G.UIT.T, config = { text = is_zh and '提示：支持导入 Steam 导出的 balatro_steam_P1.json' or 'Tip: Compatible with balatro_steam_P*.json', scale = 0.28, colour = G.C.UI.TEXT_INACTIVE } },
        },
      }
      return create_UIBox_generic_options({
        back_func = 'options',
        contents = rows,
      })
    end

    if G and G.FUNCS then
      G.FUNCS.mob_open_save_transfer = function(args)
        if not (args and args.keep_status) then set_io_status('', false) end
        G.SETTINGS.paused = true
        G.FUNCS.overlay_menu({ definition = build_save_transfer_box() })
      end
      G.FUNCS.mob_save_export_file = function(e)
        local slot = e and e.config and e.config.ref_table and e.config.ref_table.slot or 1
        M.request_export_profile(slot, 'file')
      end
      G.FUNCS.mob_save_import_file = function(e)
        local slot = e and e.config and e.config.ref_table and e.config.ref_table.slot or 1
        M.request_import_profile(slot, 'file')
      end
      G.FUNCS.mob_save_export_clip = function(e)
        local slot = e and e.config and e.config.ref_table and e.config.ref_table.slot or 1
        M.request_export_profile(slot, 'clipboard')
      end
      G.FUNCS.mob_save_import_clip = function(e)
        local slot = e and e.config and e.config.ref_table and e.config.ref_table.slot or 1
        M.request_import_profile(slot, 'clipboard')
      end
    end

    -- Inject 「配置导入/导出」 entry into Balatro's native 选项 (Options) modal
    if type(create_UIBox_options) == 'function' then
      local raw_create_options = create_UIBox_options
      create_UIBox_options = function(...)
        local is_zh = ((G and G.SETTINGS and G.SETTINGS.language) == 'zh_CN' or (G and G.SETTINGS and G.SETTINGS.language) == 'zh_TW')
        local current_seed = nil
        local restart = nil
        local main_menu = nil
        local your_collection = nil
        local credits = nil
        if G.E_MANAGER then
          G.E_MANAGER:add_event(Event({
            blockable = false,
            func = function()
              G.REFRESH_ALERTS = true
              return true
            end,
          }))
        end
        if G.STAGE == G.STAGES.RUN then
          restart = UIBox_button{ id = 'restart_button', label = { localize('b_start_new_run') }, button = 'setup_run', minw = 5 }
          main_menu = UIBox_button{ label = { localize('b_main_menu') }, button = 'go_to_menu', minw = 5 }
          your_collection = UIBox_button{ label = { localize('b_collection') }, button = 'your_collection', minw = 5, id = 'your_collection' }
          if G.GAME and G.GAME.seeded then
            current_seed = {
              n = G.UIT.R,
              config = { align = 'cm', padding = 0.05 },
              nodes = {
                { n = G.UIT.C, config = { align = 'cm', padding = 0 }, nodes = { { n = G.UIT.T, config = { text = localize('b_seed') .. ': ', scale = 0.4, colour = G.C.WHITE } } } },
                { n = G.UIT.C, config = { align = 'cm', padding = 0, minh = 0.8 }, nodes = { { n = G.UIT.R, config = { align = 'cm', r = 0.1, colour = G.C.RED, minw = 1.8, minh = 0.5, padding = 0.1, emboss = 0.05 }, nodes = { { n = G.UIT.T, config = { text = tostring(G.GAME.pseudorandom.seed), scale = 0.43, colour = G.C.UI.TEXT_LIGHT, shadow = true } } } } } },
                UIBox_button({ col = true, button = 'copy_seed', label = { localize('b_copy') }, colour = G.C.BLUE, scale = 0.3, minw = 1.3, minh = 0.5 }),
              },
            }
          end
        end
        if G.STAGE == G.STAGES.MAIN_MENU then
          credits = UIBox_button{ label = { localize('b_credits') }, button = 'show_credits', minw = 5 }
        end
        local settings = UIBox_button({ button = 'settings', label = { localize('b_settings') }, minw = 5, focus_args = { snap_to = true } })
        local save_transfer = UIBox_button({ button = 'mob_open_save_transfer', label = { is_zh and '配置导入/导出' or 'Save Import / Export' }, minw = 5, colour = G.C.BLUE })
        local high_scores = UIBox_button{ label = { localize('b_stats') }, button = 'high_scores', minw = 5 }
        local customize = UIBox_button{ label = { localize('b_customize_deck') }, button = 'customize_deck', minw = 5 }
        local ok_ui, built = pcall(create_UIBox_generic_options, {
          contents = {
            settings,
            save_transfer,
            current_seed,
            restart,
            main_menu,
            high_scores,
            your_collection,
            customize,
            credits,
          },
        })
        if ok_ui and built then return built end
        return raw_create_options(...)
      end
    end
  end

  -- Add dedicated 「移动 / Mobile」 tab inside Balatro's native Settings modal
  if type(create_UIBox_settings) == 'function' and G and G.UIDEF and type(G.UIDEF.settings_tab) == 'function' then
    local raw_settings_tab = G.UIDEF.settings_tab
    G.UIDEF.settings_tab = function(tab)
      if tab == 'Mobile' then
        local lang = (G.SETTINGS and G.SETTINGS.language) or 'zh_CN'
        local is_zh = (lang == 'zh_CN' or lang == 'zh_TW')
        local fps_val = G.SETTINGS.mobile_fps_cap or 60
        local fps_idx = (fps_val == 120 and 3) or (fps_val == 90 and 2) or 1
        local rcap_val = G.SETTINGS.mobile_render_cap
        if rcap_val == nil then rcap_val = IS_ANDROID and 960 or 0 end
        local rcap_idx = (rcap_val == 720 and 1) or (rcap_val == 0 and 3) or 2
        local quality_opts = is_zh and { '低 720P', '均衡 960P', '高清' } or { '720P', '960P', 'Native' }

        return {
          n = G.UIT.ROOT,
          config = { align = 'cm', padding = 0.05, colour = G.C.CLEAR },
          nodes = {
            create_option_cycle({
              w = 4.2, scale = 0.8,
              label = is_zh and 'FPS 上限' or 'FPS Cap',
              options = { '60 FPS', '90 FPS', '120 FPS' },
              opt_callback = 'mob_change_fps_cap',
              current_option = fps_idx,
            }),
            create_option_cycle({
              w = 4.2, scale = 0.8,
              label = is_zh and '画质模式' or 'Render Quality',
              options = quality_opts,
              opt_callback = 'mob_change_render_cap',
              current_option = rcap_idx,
            }),
            create_toggle({
              label = is_zh and '滑动出牌/弃牌' or 'Swipe Play / Discard',
              ref_table = G.SETTINGS,
              ref_value = 'mobile_swipe_actions',
            }),
            create_toggle({
              label = is_zh and '出售保护' or 'Confirm Sell',
              ref_table = G.SETTINGS,
              ref_value = 'mobile_confirm_sell',
            }),
            create_toggle({
              label = is_zh and '触觉震动' or 'Haptics',
              ref_table = G.SETTINGS,
              ref_value = 'mobile_haptics',
              callback = G.FUNCS.mob_toggle_haptics,
            }),
            create_toggle({
              label = is_zh and '折叠悬停' or 'Tabletop Hover',
              ref_table = G.SETTINGS,
              ref_value = 'mobile_tabletop',
              callback = G.FUNCS.mob_toggle_tabletop,
            }),
            create_toggle({
              label = is_zh and '显示性能信息' or 'Performance HUD',
              ref_table = G.SETTINGS,
              ref_value = 'mobile_perf_hud',
              callback = G.FUNCS.mob_toggle_perf_hud,
            }),
          },
        }
      end
      return raw_settings_tab(tab)
    end

    local raw_create_settings = create_UIBox_settings
    create_UIBox_settings = function(...)
      if not is_mobile_mode() then
        return raw_create_settings(...)
      end
      local lang = (G.SETTINGS and G.SETTINGS.language) or 'zh_CN'
      local is_zh = (lang == 'zh_CN' or lang == 'zh_TW')
      local tabs = {
        { label = localize('b_set_game'), chosen = true, tab_definition_function = G.UIDEF.settings_tab, tab_definition_function_args = 'Game' },
        { label = localize('b_set_graphics'), tab_definition_function = G.UIDEF.settings_tab, tab_definition_function_args = 'Graphics' },
        { label = localize('b_set_audio'), tab_definition_function = G.UIDEF.settings_tab, tab_definition_function_args = 'Audio' },
        { label = is_zh and '移动' or 'Mobile', tab_definition_function = G.UIDEF.settings_tab, tab_definition_function_args = 'Mobile' },
      }
      return create_UIBox_generic_options({
        back_func = 'options',
        contents = {
          create_tabs({ tabs = tabs, tab_h = 7.05, tab_alignment = 'tm', snap_to_nav = true }),
        },
      })
    end
  end

  local function point_in_box(px, py, obj, pad)
    local denom = (G and G.TILESCALE and G.TILESIZE) and (G.TILESCALE * G.TILESIZE) or 0
    local b = obj and (obj.VT or obj.T)
    if not px or not py or denom <= 0 or not b or not b.w or not b.h or b.w <= 0 or b.h <= 0 then
      return false
    end
    local ox = (obj.container and obj.container ~= obj and obj.container.T and obj.container.T.x) or 0
    local oy = (obj.container and obj.container ~= obj and obj.container.T and obj.container.T.y) or 0
    local wx = px / denom - ox
    local wy = py / denom - oy
    local p = pad or 0.15
    return wx >= b.x - p and wx <= b.x + b.w + p and wy >= b.y - p and wy <= b.y + b.h + p
  end

  local function find_card_at(px, py)
    if not G or not px or not py then return nil end
    -- Use explicit numeric loop: G.pack_cards/shop_* are nil outside shop/packs, so ipairs() stops at index 1!
    local areas = { G.pack_cards, G.shop_jokers, G.shop_vouchers, G.shop_booster, G.consumeables, G.jokers, G.hand }
    for a = 1, 7 do
      local area = areas[a]
      if area and area.cards then
        for i = #area.cards, 1, -1 do
          local card = area.cards[i]
          if card and not card.REMOVED and point_in_box(px, py, card, 0.08) then
            return card
          end
        end
      end
    end
    return nil
  end
  M._find_card_at = find_card_at

  M._is_point_on_deck = function(px, py)
    if not G or not G.deck or not px or not py then return false end
    if G.OVERLAY_MENU or (G.STAGES and G.STAGE ~= G.STAGES.RUN) then return false end
    return point_in_box(px, py, G.deck, 0.22)
  end

  local function is_target_on_card_or_actions(target, px, py, card)
    if not card then return false end
    if target == card then return true end
    if target and target.config and target.config.ref_table == card then return true end
    local ch = card.children
    if ch then
      for _, key in ipairs({ 'use_button', 'buy_button', 'buy_and_use_button' }) do
        local btn = ch[key]
        if btn and (target == btn or point_in_box(px, py, btn, 0.14)) then
          return true
        end
      end
    end
    return false
  end

  if Controller and type(Controller.L_cursor_press) == 'function' then
    local raw_L_press = Controller.L_cursor_press
    function Controller:L_cursor_press(x, y)
      local px = x or (self.cursor_position and self.cursor_position.x)
      local py = y or (self.cursor_position and self.cursor_position.y)

      -- Ensure explicit touch press coordinates are authoritative (never overwritten by stale love.mouse.getPosition())
      if is_mobile_mode() and x and y and G and G.TILESCALE and G.TILESIZE then
        local denom = G.TILESCALE * G.TILESIZE
        if denom > 0 and G.CURSOR and G.CURSOR.T then
          self.cursor_position.x = x
          self.cursor_position.y = y
          G.CURSOR.T.x = x / denom
          G.CURSOR.T.y = y / denom
          safe_call(self, 'get_cursor_collision', G.CURSOR.T)
          safe_call(self, 'set_cursor_hover')
        end
      end

      -- Tap dimmed backdrop outside full deck modal to close immediately
      if is_mobile_mode() and G and G.VIEWING_DECK and G.OVERLAY_MENU and G.OVERLAY_MENU.UIRoot
         and G.FUNCS and type(G.FUNCS.exit_overlay_menu) == 'function' then
        local root = G.OVERLAY_MENU.UIRoot
        local box = root.children and root.children[1]
        if box and (box.VT or box.T) and not point_in_box(px, py, box, 0.15) then
          ATB_CLEAR_PINNED_TOOLTIP()
          G.FUNCS.exit_overlay_menu()
          M.haptic(0.010)
          return
        end
      end

      local ret = raw_L_press(self, x, y)
      if self.cursor_down and (not self.cursor_down.target or not self.cursor_down.target.states) then
        self.cursor_down.target = nil
        self.cursor_down.handled = true
      end
      local target = self.cursor_down and self.cursor_down.target

      if is_mobile_mode() and G and G.deck_preview and not G.OVERLAY_MENU then
        local on_deck = (target == G.deck) or (target and target.area == G.deck) or point_in_box(px, py, G.deck, 0.2)
        local on_preview = point_in_box(px, py, G.deck_preview, 0.15)
        if not on_deck and not on_preview and G.FUNCS and type(G.FUNCS.atb_close_deck_preview) == 'function' then
          G.FUNCS.atb_close_deck_preview()
        end
      end

      if is_mobile_mode() and G and not G.OVERLAY_MENU then
        if G.__atb_pinned_card and not is_target_on_card_or_actions(target, px, py, G.__atb_pinned_card) then
          ATB_CLEAR_PINNED_TOOLTIP()
        end
        for _, area in ipairs({ G.jokers, G.consumeables }) do
          if area and area.highlighted and #area.highlighted > 0 then
            local keep = false
            for i = 1, #area.highlighted do
              if is_target_on_card_or_actions(target, px, py, area.highlighted[i]) then
                keep = true
                break
              end
            end
            if not keep and target and target.area == area then
              keep = true
            end
            if not keep and type(area.unhighlight_all) == 'function' then
              pcall(area.unhighlight_all, area)
            end
          end
        end
      end
      return ret
    end
  end

  -- Defense-in-depth: never let nil/removed controller targets crash engine/controller.lua:322
  if Controller and type(Controller.update) == 'function' then
    local raw_controller_update = Controller.update
    function Controller:update(dt)
      if self.cursor_down and not self.cursor_down.handled
         and (not self.cursor_down.target or not self.cursor_down.target.states or self.cursor_down.target.REMOVED) then
        self.cursor_down.target = nil
        self.cursor_down.handled = true
      end
      if self.clicked and not self.clicked.handled
         and (not self.clicked.target or self.clicked.target.REMOVED) then
        self.clicked.target = nil
        self.clicked.handled = true
      end
      if self.dragging and self.dragging.target
         and (self.dragging.target.REMOVED or not self.dragging.target.states) then
        self.dragging.target = nil
      end
      return raw_controller_update(self, dt)
    end
  end

  -- Suppress desktop hover deck popup on mobile; single tap toggles hands-free preview
  if Game and type(Game.update_selecting_hand) == 'function' then
    local raw_update_selecting_hand = Game.update_selecting_hand
    function Game:update_selecting_hand(dt)
      if not is_mobile_mode() then
        return raw_update_selecting_hand(self, dt)
      end
      local top_card = self.deck and self.deck.cards and self.deck.cards[1]
      local card_collide = top_card and top_card.states and top_card.states.collide
      local saved_collide = card_collide and card_collide.is
      if card_collide then card_collide.is = false end
      local ok, ret = pcall(raw_update_selecting_hand, self, dt)
      if card_collide then card_collide.is = saved_collide end
      if not ok then error(ret) end
      if G and G.OVERLAY_MENU and self.deck_preview and G.FUNCS and G.FUNCS.atb_close_deck_preview then
        G.FUNCS.atb_close_deck_preview()
      end
      return ret
    end
  end

  if G and G.FUNCS and type(G.FUNCS.deck_info) == 'function' then
    local raw_deck_info = G.FUNCS.deck_info

    G.FUNCS.atb_close_deck_preview = function()
      if G.deck_preview then
        safe_call(G.deck_preview, 'remove')
        G.deck_preview = nil
      end
      sync_buttons_visibility()
    end

    G.FUNCS.atb_open_deck_preview = function()
      if G.deck_preview then return end
      if G.OVERLAY_MENU or (G.STAGES and G.STAGE ~= G.STAGES.RUN) then return end
      ATB_CLEAR_PINNED_TOOLTIP()
      if G.UIDEF and G.UIDEF.deck_preview then
        local unit_px = (G.TILESIZE and G.TILESCALE) and (G.TILESIZE * G.TILESCALE) or 1
        local vis_w = (G.__mob_win_w or 0) / math.max(1, unit_px)
        local wide_mobile = vis_w > 22.8
        G.deck_preview = UIBox{
          definition = G.UIDEF.deck_preview(),
          config = {
            align = 'cm',
            offset = { x = wide_mobile and 1.6 or 0, y = -1.1 },
            major = G.ROOM_ATTACH,
            bond = 'Weak',
          },
        }
        M.haptic(0.010)
      end
    end

    G.FUNCS.atb_open_full_deck = function(e)
      ATB_CLEAR_PINNED_TOOLTIP()
      G.FUNCS.atb_close_deck_preview()
      return raw_deck_info(e)
    end

    -- Original Balatro UX: single tap on deck opens full deck modal directly (long-press opens basic preview)
    G.FUNCS.deck_info = function(e)
      if not is_mobile_mode() then
        return raw_deck_info(e)
      end
      ATB_CLEAR_PINNED_TOOLTIP()
      G.FUNCS.atb_close_deck_preview()
      M.haptic(0.012)
      return raw_deck_info(e)
    end
  end

  if G and G.UIDEF and type(G.UIDEF.deck_preview) == 'function' then
    local raw_deck_preview = G.UIDEF.deck_preview
    G.UIDEF.deck_preview = function(args)
      return raw_deck_preview(args)
    end
  end

  if G and G.UIDEF and type(G.UIDEF.deck_info) == 'function' then
    local raw_deck_info_uidef = G.UIDEF.deck_info
    G.UIDEF.deck_info = function(_show_remaining)
      if not is_mobile_mode() then
        return raw_deck_info_uidef(_show_remaining)
      end
      return create_UIBox_generic_options({
        padding = 0.12,
        contents = {
          create_tabs({
            tabs = _show_remaining and {
              { label = localize('b_remaining'), chosen = true, tab_definition_function = G.UIDEF.view_deck, tab_definition_function_args = true },
              { label = localize('b_full_deck'), tab_definition_function = G.UIDEF.view_deck },
            } or {
              { label = localize('b_full_deck'), chosen = true, tab_definition_function = G.UIDEF.view_deck },
            },
            tab_h = 6.2,
            snap_to_nav = true,
          }),
        },
      })
    end
  end

  if G and G.UIDEF and type(G.UIDEF.view_deck) == 'function' then
    local raw_view_deck = G.UIDEF.view_deck
    G.UIDEF.view_deck = function(unplayed_only)
      if not is_mobile_mode() then
        return raw_view_deck(unplayed_only)
      end

      local unit_px = (G.TILESIZE and G.TILESCALE) and (G.TILESIZE * G.TILESCALE) or 1
      local vis_w = (G.__mob_win_w or 0) / math.max(1, unit_px)
      local wide_mobile = vis_w > 22.8
      local row_w = (wide_mobile and 8.2 or 6.8) * G.CARD_W
      local card_scale = wide_mobile and 0.78 or 0.74
      local row_h = (wide_mobile and 0.68 or 0.64) * G.CARD_H

      local deck_tables = {}
      remove_nils(G.playing_cards)
      G.VIEWING_DECK = true
      table.sort(G.playing_cards, function(a, b) return a:get_nominal('suit') > b:get_nominal('suit') end)
      local SUITS = { Spades = {}, Hearts = {}, Clubs = {}, Diamonds = {} }
      local suit_map = { 'Spades', 'Hearts', 'Clubs', 'Diamonds' }
      for _, v in ipairs(G.playing_cards) do
        if v.base and v.base.suit and SUITS[v.base.suit] then
          table.insert(SUITS[v.base.suit], v)
        end
      end
      for j = 1, 4 do
        local suit_cards = SUITS[suit_map[j]]
        if suit_cards[1] then
          local view_deck = CardArea(
            G.ROOM.T.x + 0.2 * G.ROOM.T.w / 2, G.ROOM.T.h,
            row_w, row_h,
            { card_limit = #suit_cards, type = 'title', view_deck = true, highlight_limit = 0, card_w = G.CARD_W * card_scale, draw_layers = { 'card' } }
          )
          table.insert(deck_tables, {
            n = G.UIT.R, config = { align = 'cm', padding = 0 }, nodes = {
              { n = G.UIT.O, config = { object = view_deck } },
            },
          })
          for i = 1, #suit_cards do
            local sc = suit_cards[i]
            if sc then
              local greyed = nil
              if unplayed_only and not ((sc.area and sc.area == G.deck) or (sc.ability and sc.ability.wheel_flipped)) then
                greyed = true
              end
              local copy = copy_card(sc, nil, card_scale)
              copy.greyed = greyed
              copy.T.x = view_deck.T.x + view_deck.T.w / 2
              copy.T.y = view_deck.T.y
              copy:hard_set_T()
              view_deck:emplace(copy)
            end
          end
        end
      end

      local flip_col = G.C.WHITE
      local suit_tallies = { Spades = 0, Hearts = 0, Clubs = 0, Diamonds = 0 }
      local mod_suit_tallies = { Spades = 0, Hearts = 0, Clubs = 0, Diamonds = 0 }
      local rank_tallies = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
      local mod_rank_tallies = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
      local rank_name_mapping = { 2, 3, 4, 5, 6, 7, 8, 9, 10, 'J', 'Q', 'K', 'A' }
      local face_tally, mod_face_tally = 0, 0
      local num_tally, mod_num_tally = 0, 0
      local ace_tally, mod_ace_tally = 0, 0
      local wheel_flipped = 0

      for _, v in ipairs(G.playing_cards) do
        if (not v.ability or v.ability.name ~= 'Stone Card')
           and (not unplayed_only or ((v.area and v.area == G.deck) or (v.ability and v.ability.wheel_flipped))) then
          if v.ability and v.ability.wheel_flipped and unplayed_only then wheel_flipped = wheel_flipped + 1 end
          suit_tallies[v.base.suit] = (suit_tallies[v.base.suit] or 0) + 1
          mod_suit_tallies.Spades = (mod_suit_tallies.Spades or 0) + (v:is_suit('Spades') and 1 or 0)
          mod_suit_tallies.Hearts = (mod_suit_tallies.Hearts or 0) + (v:is_suit('Hearts') and 1 or 0)
          mod_suit_tallies.Clubs = (mod_suit_tallies.Clubs or 0) + (v:is_suit('Clubs') and 1 or 0)
          mod_suit_tallies.Diamonds = (mod_suit_tallies.Diamonds or 0) + (v:is_suit('Diamonds') and 1 or 0)

          local card_id = v:get_id()
          face_tally = face_tally + ((card_id == 11 or card_id == 12 or card_id == 13) and 1 or 0)
          mod_face_tally = mod_face_tally + (v:is_face() and 1 or 0)
          if card_id > 1 and card_id < 11 then
            num_tally = num_tally + 1
            if not v.debuff then mod_num_tally = mod_num_tally + 1 end
          end
          if card_id == 14 then
            ace_tally = ace_tally + 1
            if not v.debuff then mod_ace_tally = mod_ace_tally + 1 end
          end
          if card_id >= 2 and card_id <= 14 then
            rank_tallies[card_id - 1] = rank_tallies[card_id - 1] + 1
            if not v.debuff then mod_rank_tallies[card_id - 1] = mod_rank_tallies[card_id - 1] + 1 end
          end
        end
      end

      local modded = (face_tally ~= mod_face_tally)
        or (mod_suit_tallies.Spades ~= suit_tallies.Spades)
        or (mod_suit_tallies.Hearts ~= suit_tallies.Hearts)
        or (mod_suit_tallies.Clubs ~= suit_tallies.Clubs)
        or (mod_suit_tallies.Diamonds ~= suit_tallies.Diamonds)
      if wheel_flipped > 0 then flip_col = mix_colours(G.C.FILTER, G.C.WHITE, 0.7) end

      local function make_rank_cell(idx)
        local mod_delta = mod_rank_tallies[idx] ~= rank_tallies[idx]
        return {
          n = G.UIT.R, config = { align = 'cm', padding = 0.05 }, nodes = {
            { n = G.UIT.C, config = { align = 'cm', r = 0.1, padding = 0.04, emboss = 0.04, minw = 0.48, colour = G.C.L_BLACK }, nodes = {
              { n = G.UIT.T, config = { text = rank_name_mapping[idx], colour = G.C.JOKER_GREY, scale = 0.34, shadow = true } },
            }},
            { n = G.UIT.C, config = { align = 'cr', minw = 0.38 }, nodes = {
              mod_delta and { n = G.UIT.O, config = { object = DynaText({ string = { { string = '' .. rank_tallies[idx], colour = flip_col }, { string = '' .. mod_rank_tallies[idx], colour = G.C.BLUE } }, colours = { G.C.RED }, scale = 0.38, y_offset = -2, silent = true, shadow = true, pop_in_rate = 10, pop_delay = 4 }) } }
                or { n = G.UIT.T, config = { text = rank_tallies[idx] or 'NIL', colour = flip_col, scale = 0.42, shadow = true } },
            }},
          },
        }
      end

      local rank_col_left, rank_col_right = {}, {}
      for i = 13, 7, -1 do rank_col_left[#rank_col_left + 1] = make_rank_cell(i) end
      for i = 6, 1, -1 do rank_col_right[#rank_col_right + 1] = make_rank_cell(i) end

      local has_footer = modded or wheel_flipped > 0
      return {
        n = G.UIT.ROOT, config = { align = 'cm', colour = G.C.CLEAR }, nodes = {
          { n = G.UIT.R, config = { align = 'cm', padding = 0.03 }, nodes = {} },
          { n = G.UIT.R, config = { align = 'cm' }, nodes = {
            { n = G.UIT.C, config = { align = 'cm', minw = 1.5, minh = 1.8, r = 0.1, colour = G.C.BLACK, emboss = 0.05 }, nodes = {
              { n = G.UIT.C, config = { align = 'cm', padding = 0.08 }, nodes = {
                { n = G.UIT.R, config = { align = 'cm', r = 0.1, colour = G.C.L_BLACK, emboss = 0.05, padding = 0.1 }, nodes = {
                  { n = G.UIT.R, config = { align = 'cm' }, nodes = {
                    { n = G.UIT.O, config = { object = DynaText({ string = G.GAME.selected_back.loc_name, colours = { G.C.WHITE }, bump = true, rotate = true, shadow = true, scale = 0.56 - string.len(G.GAME.selected_back.loc_name) * 0.01 }) } },
                  }},
                  { n = G.UIT.R, config = { align = 'cm', r = 0.1, padding = 0.08, minw = 2.4, minh = 0.95, colour = G.C.WHITE, emboss = 0.05 }, nodes = {
                    { n = G.UIT.O, config = { object = UIBox{
                      definition = G.GAME.selected_back:generate_UI(nil, 0.7, 0.48, G.GAME.challenge),
                      config = { offset = { x = 0, y = 0 } },
                    }}},
                  }},
                }},
                { n = G.UIT.R, config = { align = 'cm', r = 0.1, outline_colour = G.C.L_BLACK, line_emboss = 0.05, outline = 1.5 }, nodes = {
                  { n = G.UIT.R, config = { align = 'cm', minh = 0.05, padding = 0.05 }, nodes = {
                    { n = G.UIT.O, config = { object = DynaText({ string = { { string = localize('k_base_cards'), colour = G.C.RED }, modded and { string = localize('k_effective'), colour = G.C.BLUE } or nil }, colours = { G.C.RED }, silent = true, scale = 0.36, pop_in_rate = 10, pop_delay = 4 }) } },
                  }},
                  { n = G.UIT.R, config = { align = 'cm', minh = 0.05, padding = 0.08 }, nodes = {
                    tally_sprite({ x = 1, y = 0 }, { { string = '' .. ace_tally, colour = flip_col }, { string = '' .. mod_ace_tally, colour = G.C.BLUE } }, { localize('k_aces') }),
                    tally_sprite({ x = 2, y = 0 }, { { string = '' .. face_tally, colour = flip_col }, { string = '' .. mod_face_tally, colour = G.C.BLUE } }, { localize('k_face_cards') }),
                    tally_sprite({ x = 3, y = 0 }, { { string = '' .. num_tally, colour = flip_col }, { string = '' .. mod_num_tally, colour = G.C.BLUE } }, { localize('k_numbered_cards') }),
                  }},
                  { n = G.UIT.R, config = { align = 'cm', minh = 0.05, padding = 0.08 }, nodes = {
                    tally_sprite({ x = 3, y = 1 }, { { string = '' .. suit_tallies.Spades, colour = flip_col }, { string = '' .. mod_suit_tallies.Spades, colour = G.C.BLUE } }, { localize('Spades', 'suits_plural') }),
                    tally_sprite({ x = 0, y = 1 }, { { string = '' .. suit_tallies.Hearts, colour = flip_col }, { string = '' .. mod_suit_tallies.Hearts, colour = G.C.BLUE } }, { localize('Hearts', 'suits_plural') }),
                  }},
                  { n = G.UIT.R, config = { align = 'cm', minh = 0.05, padding = 0.08 }, nodes = {
                    tally_sprite({ x = 2, y = 1 }, { { string = '' .. suit_tallies.Clubs, colour = flip_col }, { string = '' .. mod_suit_tallies.Clubs, colour = G.C.BLUE } }, { localize('Clubs', 'suits_plural') }),
                    tally_sprite({ x = 1, y = 1 }, { { string = '' .. suit_tallies.Diamonds, colour = flip_col }, { string = '' .. mod_suit_tallies.Diamonds, colour = G.C.BLUE } }, { localize('Diamonds', 'suits_plural') }),
                  }},
                }},
              }},
              { n = G.UIT.C, config = { align = 'cm', padding = 0.04 }, nodes = rank_col_left },
              { n = G.UIT.C, config = { align = 'cm', padding = 0.04 }, nodes = rank_col_right },
              { n = G.UIT.B, config = { w = 0.08, h = 0.08 } },
            }},
            { n = G.UIT.B, config = { w = 0.16, h = 0.08 } },
            { n = G.UIT.C, config = { align = 'cm', padding = 0.08, r = 0.1, colour = G.C.BLACK, emboss = 0.05 }, nodes = deck_tables },
          }},
          { n = G.UIT.R, config = { align = 'cm', minh = has_footer and 0.45 or 0.05, padding = has_footer and 0.04 or 0 }, nodes = {
            modded and { n = G.UIT.R, config = { align = 'cm' }, nodes = {
              { n = G.UIT.C, config = { padding = 0.2, r = 0.1, colour = mix_colours(G.C.BLUE, G.C.WHITE, 0.7) }, nodes = {} },
              { n = G.UIT.T, config = { text = ' ' .. localize('ph_deck_preview_effective'), colour = G.C.WHITE, scale = 0.28 } },
            }} or nil,
            wheel_flipped > 0 and { n = G.UIT.R, config = { align = 'cm' }, nodes = {
              { n = G.UIT.C, config = { padding = 0.2, r = 0.1, colour = flip_col }, nodes = {} },
              { n = G.UIT.T, config = { text = ' ' .. (wheel_flipped > 1
                and localize{ type = 'variable', key = 'deck_preview_wheel_plural', vars = { wheel_flipped } }
                or localize{ type = 'variable', key = 'deck_preview_wheel_singular', vars = { wheel_flipped } }), colour = G.C.WHITE, scale = 0.28 } },
            }} or nil,
          }},
        },
      }
    end
  end

  -- Compact mobile bottom hand action bar below G.hand
  if type(create_UIBox_buttons) == 'function' then
    local raw_create_UIBox_buttons = create_UIBox_buttons
    create_UIBox_buttons = function(...)
      if not is_mobile_mode() then
        G.__mob_buttons_mobile = false
        return raw_create_UIBox_buttons(...)
      end
      G.__mob_buttons_mobile = true
      local text_scale = 0.42
      local button_height = 0.96
      local play_button = { n = G.UIT.C, config = { id = 'play_button', align = 'cm', minw = 2.5, minh = button_height, padding = 0.14, r = 0.1, hover = true, colour = G.C.BLUE, button = 'play_cards_from_highlighted', one_press = true, shadow = true, func = 'can_play' }, nodes = {
        { n = G.UIT.R, config = { align = 'cm', padding = 0 }, nodes = {
          { n = G.UIT.T, config = { text = localize('b_play_hand'), scale = text_scale, colour = G.C.UI.TEXT_LIGHT, focus_args = { button = 'x', orientation = 'bm' }, func = 'set_button_pip' } },
        }},
      }}
      local discard_button = { n = G.UIT.C, config = { id = 'discard_button', align = 'cm', minw = 2.5, minh = button_height, padding = 0.14, r = 0.1, hover = true, colour = G.C.RED, button = 'discard_cards_from_highlighted', one_press = true, shadow = true, func = 'can_discard' }, nodes = {
        { n = G.UIT.R, config = { align = 'cm', padding = 0 }, nodes = {
          { n = G.UIT.T, config = { text = localize('b_discard'), scale = text_scale, colour = G.C.UI.TEXT_LIGHT, focus_args = { button = 'y', orientation = 'bm' }, func = 'set_button_pip' } },
        }},
      }}
      local sort_panel = { n = G.UIT.C, config = { align = 'cm', padding = 0.06, r = 0.1, colour = G.C.UI.TRANSPARENT_DARK, outline = 1.5, outline_colour = mix_colours(G.C.WHITE, G.C.JOKER_GREY, 0.7), line_emboss = 1 }, nodes = {
        { n = G.UIT.R, config = { align = 'cm', padding = 0 }, nodes = {
          { n = G.UIT.R, config = { align = 'cm', padding = 0 }, nodes = {
            { n = G.UIT.T, config = { text = localize('b_sort_hand'), scale = text_scale * 0.68, colour = G.C.UI.TEXT_LIGHT } },
          }},
          { n = G.UIT.R, config = { align = 'cm', padding = 0.05 }, nodes = {
            { n = G.UIT.C, config = { align = 'cm', minh = 0.56, minw = 0.92, padding = 0.06, r = 0.1, hover = true, colour = G.C.ORANGE, button = 'sort_hand_value', shadow = true }, nodes = {
              { n = G.UIT.T, config = { text = localize('k_rank'), scale = text_scale * 0.68, colour = G.C.UI.TEXT_LIGHT } },
            }},
            { n = G.UIT.C, config = { align = 'cm', minh = 0.56, minw = 0.92, padding = 0.06, r = 0.1, hover = true, colour = G.C.ORANGE, button = 'sort_hand_suit', shadow = true }, nodes = {
              { n = G.UIT.T, config = { text = localize('k_suit'), scale = text_scale * 0.68, colour = G.C.UI.TEXT_LIGHT } },
            }},
          }},
        }},
      }}
      local pos = G.SETTINGS and G.SETTINGS.play_button_pos
      return {
        n = G.UIT.ROOT,
        config = { align = 'cm', minw = 1, minh = 0.3, padding = 0.08, r = 0.1, colour = G.C.CLEAR, _atb_hand_buttons = true },
        nodes = {
          pos == 1 and discard_button or play_button,
          sort_panel,
          pos == 1 and play_button or discard_button,
        },
      }
    end
  end

  local function reset_area_uibox(area)
    if area and area.children and area.children.area_uibox then
      safe_call(area.children.area_uibox, 'remove')
      area.children.area_uibox = nil
    end
  end

  if UIBox and type(UIBox.init) == 'function' then
    local raw_uibox_init = UIBox.init
    function UIBox:init(args)
      local is_deck_view_badge = false
      if is_mobile_mode() and args and args.definition and args.definition.config and args.config then
        local first_node = args.definition.nodes and args.definition.nodes[1]
        if G and args.config.parent == G.deck and first_node and first_node.config and first_node.config.button == 'deck_info' then
          args.definition = { n = G.UIT.ROOT, config = { align = 'cm', colour = G.C.CLEAR }, nodes = {} }
          is_deck_view_badge = true
        elseif args.definition.config._atb_hand_buttons then
          args.config.align = 'bm'
          args.config.offset = { x = 0, y = 0.44 }
        elseif args.config.align == 'cm' and args.config.major and args.config.major == args.config.parent then
          if G and (args.config.parent == G.deck or args.config.parent == G.hand
             or args.config.parent == G.jokers or args.config.parent == G.consumeables) then
            args.config.offset = { x = 0, y = 0.08 }
          end
        end
      end
      local ret = raw_uibox_init(self, args)
      if is_deck_view_badge then
        self.draw = function() end
      end
      return ret
    end
  end

  if CardArea and type(CardArea.move) == 'function' then
    local raw_cardarea_move = CardArea.move
    function CardArea:move(dt)
      if not is_mobile_mode() or not G or self ~= G.hand then
        return raw_cardarea_move(self, dt)
      end
      local desired_h = get_hand_desired_h(true)
      if math.abs(G.hand.T.h - desired_h) > 1e-4 then
        G.hand.T.h = desired_h
        if G.hand.VT then G.hand.VT.h = desired_h end
        reset_area_uibox(G.hand)
      end
      local desired_y = get_hand_desired_y(true)
      local rdt = math.max(0, G.real_dt or dt or 0.016)
      local alpha = math.min(1, 15 * rdt)
      G.hand.T.y = alpha * desired_y + (1 - alpha) * G.hand.T.y
      if math.abs(desired_y - G.hand.T.y) < 0.01 then G.hand.T.y = desired_y end
      if G.STATE == G.STATES.TUTORIAL and G.play and G.play.T then
        G.play.T.y = G.hand.T.y - 3.6
      end
      sync_buttons_visibility()
      if Moveable and type(Moveable.move) == 'function' then Moveable.move(self, dt) end
      if type(self.align_cards) == 'function' then self:align_cards() end
    end
  end

  -- Compact anti-misclick mobile left HUD
  if type(create_UIBox_HUD) == 'function' then
    local raw_create_UIBox_HUD = create_UIBox_HUD
    create_UIBox_HUD = function(...)
      if not is_mobile_mode() then
        G.__mob_hud_mobile = false
        return raw_create_UIBox_HUD(...)
      end
      G.__mob_hud_mobile = true
      local scale = 0.4
      local stake_sprite = get_stake_sprite(G.GAME.stake or 1, 0.5)
      local spacing = 0.13
      local col_w = 2.15
      local full_w = col_w * 2 + spacing
      local temp_col = G.C.DYN_UI.BOSS_MAIN
      local temp_col2 = G.C.DYN_UI.BOSS_DARK

      local hand_block = {
        n = G.UIT.R,
        config = { align = 'cm', id = 'hand_text_area', colour = darken(G.C.BLACK, 0.1), r = 0.1, emboss = 0.05, padding = 0.03 },
        nodes = {
          { n = G.UIT.C, config = { align = 'cm' }, nodes = {
            { n = G.UIT.R, config = { align = 'cm', minh = 0.65 }, nodes = {
              { n = G.UIT.O, config = { id = 'hand_name', func = 'hand_text_UI_set', object = DynaText({ string = { { ref_table = G.GAME.current_round.current_hand, ref_value = 'handname_text' } }, colours = { G.C.UI.TEXT_LIGHT }, shadow = true, float = true, scale = scale * 1.4 }) } },
              { n = G.UIT.O, config = { id = 'hand_chip_total', func = 'hand_chip_total_UI_set', object = DynaText({ string = { { ref_table = G.GAME.current_round.current_hand, ref_value = 'chip_total_text' } }, colours = { G.C.UI.TEXT_LIGHT }, shadow = true, float = true, scale = scale * 1.4 }) } },
              { n = G.UIT.T, config = { ref_table = G.GAME.current_round.current_hand, ref_value = 'hand_level', scale = scale, colour = G.C.UI.TEXT_LIGHT, id = 'hand_level', shadow = true } },
            }},
            { n = G.UIT.R, config = { align = 'cm', minh = 0.85, padding = 0.05 }, nodes = {
              { n = G.UIT.C, config = { align = 'cr', minw = 2.0, minh = 0.85, r = 0.1, colour = G.C.UI_CHIPS, id = 'hand_chip_area', emboss = 0.05 }, nodes = {
                { n = G.UIT.O, config = { func = 'flame_handler', no_role = true, id = 'flame_chips', object = Moveable(0, 0, 0, 0), w = 0, h = 0 } },
                { n = G.UIT.O, config = { id = 'hand_chips', func = 'hand_chip_UI_set', object = DynaText({ string = { { ref_table = G.GAME.current_round.current_hand, ref_value = 'chip_text' } }, colours = { G.C.UI.TEXT_LIGHT }, font = G.LANGUAGES['en-us'].font, shadow = true, float = true, scale = scale * 2.2 }) } },
                { n = G.UIT.B, config = { w = 0.1, h = 0.1 } },
              }},
              { n = G.UIT.C, config = { align = 'cm' }, nodes = {
                { n = G.UIT.T, config = { text = 'X', lang = G.LANGUAGES['en-us'], scale = scale * 1.9, colour = G.C.UI_MULT, shadow = true } },
              }},
              { n = G.UIT.C, config = { align = 'cl', minw = 2.0, minh = 0.85, r = 0.1, colour = G.C.UI_MULT, id = 'hand_mult_area', emboss = 0.05 }, nodes = {
                { n = G.UIT.O, config = { func = 'flame_handler', no_role = true, id = 'flame_mult', object = Moveable(0, 0, 0, 0), w = 0, h = 0 } },
                { n = G.UIT.B, config = { w = 0.1, h = 0.1 } },
                { n = G.UIT.O, config = { id = 'hand_mult', func = 'hand_mult_UI_set', object = DynaText({ string = { { ref_table = G.GAME.current_round.current_hand, ref_value = 'mult_text' } }, colours = { G.C.UI.TEXT_LIGHT }, font = G.LANGUAGES['en-us'].font, shadow = true, float = true, scale = scale * 2.2 }) } },
              }},
            }},
          }},
        },
      }

      local dollars_chips_block = {
        n = G.UIT.R,
        config = { align = 'cm', r = 0.1, padding = 0, colour = temp_col, emboss = 0.05, id = 'row_dollars_chips' },
        nodes = {
          { n = G.UIT.C, config = { align = 'cm', padding = 0.08 }, nodes = {
            { n = G.UIT.C, config = { align = 'cm', minw = 1.25 }, nodes = {
              { n = G.UIT.R, config = { align = 'cm', padding = 0, maxw = 1.25 }, nodes = {
                { n = G.UIT.T, config = { text = localize('k_round'), scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
              }},
              { n = G.UIT.R, config = { align = 'cm', padding = 0, maxw = 1.25 }, nodes = {
                { n = G.UIT.T, config = { text = localize('k_lower_score'), scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
              }},
            }},
            { n = G.UIT.C, config = { align = 'cm', minw = 3.1, minh = 0.65, r = 0.1, colour = temp_col2 }, nodes = {
              { n = G.UIT.O, config = { w = 0.5, h = 0.5, object = stake_sprite, hover = true, can_collide = false } },
              { n = G.UIT.B, config = { w = 0.1, h = 0.1 } },
              { n = G.UIT.T, config = { ref_table = G.GAME, ref_value = 'chips_text', lang = G.LANGUAGES['en-us'], scale = 0.85, colour = G.C.WHITE, id = 'chip_UI_count', func = 'chip_UI_set', shadow = true } },
            }},
          }},
        },
      }

      local info_title = tostring(localize('b_run_info_1') or '') .. tostring(localize('b_run_info_2') or '')
      local buttons_row = {
        n = G.UIT.R,
        config = { align = 'cm', r = 0.1, colour = G.C.CLEAR, shadow = true, id = 'button_area', padding = 0.02 },
        nodes = {
          { n = G.UIT.C, config = { id = 'run_info_button', align = 'cm', minh = 0.72, minw = col_w, padding = 0.05, r = 0.1, hover = true, colour = G.C.RED, button = 'run_info', shadow = true }, nodes = {
            { n = G.UIT.R, config = { align = 'cm', padding = 0, maxw = col_w - 0.15, focus_args = { button = G.F_GUIDE and 'guide' or 'back', orientation = 'bm' }, func = 'set_button_pip' }, nodes = {
              { n = G.UIT.T, config = { text = info_title, scale = 0.95 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
            }},
          }},
          { n = G.UIT.C, config = { minw = spacing }, nodes = {} },
          { n = G.UIT.C, config = { align = 'cm', minh = 0.72, minw = col_w, padding = 0.05, r = 0.1, hover = true, colour = G.C.ORANGE, button = 'options', shadow = true }, nodes = {
            { n = G.UIT.C, config = { align = 'cm', maxw = col_w - 0.15, focus_args = { button = 'start', orientation = 'bm' }, func = 'set_button_pip' }, nodes = {
              { n = G.UIT.T, config = { text = localize('b_options'), scale = 0.95 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
            }},
          }},
        },
      }

      local round_block = {
        n = G.UIT.R,
        config = { align = 'cm', id = 'row_round' },
        nodes = {
          { n = G.UIT.C, config = { align = 'cm' }, nodes = {
            { n = G.UIT.R, config = { align = 'cm' }, nodes = {
              { n = G.UIT.C, config = { id = 'hud_hands', align = 'cm', padding = 0.05, minw = col_w, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = 'cm', minh = 0.3, maxw = col_w - 0.15 }, nodes = {
                  { n = G.UIT.T, config = { text = localize('k_hud_hands'), scale = 0.85 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                }},
                { n = G.UIT.R, config = { align = 'cm', r = 0.1, minw = col_w - 0.25, colour = temp_col2 }, nodes = {
                  { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME.current_round, ref_value = 'hands_left' } }, font = G.LANGUAGES['en-us'].font, colours = { G.C.BLUE }, shadow = true, rotate = true, scale = 1.9 * scale }), id = 'hand_UI_count' } },
                }},
              }},
              { n = G.UIT.C, config = { minw = spacing }, nodes = {} },
              { n = G.UIT.C, config = { align = 'cm', padding = 0.05, minw = col_w, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = 'cm', minh = 0.3, maxw = col_w - 0.15 }, nodes = {
                  { n = G.UIT.T, config = { text = localize('k_hud_discards'), scale = 0.85 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                }},
                { n = G.UIT.R, config = { align = 'cm', r = 0.1, minw = col_w - 0.25, colour = temp_col2 }, nodes = {
                  { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME.current_round, ref_value = 'discards_left' } }, font = G.LANGUAGES['en-us'].font, colours = { G.C.RED }, shadow = true, rotate = true, scale = 1.9 * scale }), id = 'discard_UI_count' } },
                }},
              }},
            }},
            { n = G.UIT.R, config = { minh = spacing }, nodes = {} },
            { n = G.UIT.R, config = { align = 'cm' }, nodes = {
              { n = G.UIT.C, config = { align = 'cm', padding = 0.05, minw = full_w, minh = 0.82, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.C, config = { align = 'cm', r = 0.1, minw = full_w - 0.25, minh = 0.72, colour = temp_col2 }, nodes = {
                  { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME, ref_value = 'dollars', prefix = localize('$') } }, maxw = 2.0, colours = { G.C.MONEY }, font = G.LANGUAGES['en-us'].font, shadow = true, spacing = 2, bump = true, scale = 2.0 * scale }), id = 'dollar_text_UI' } },
                }},
              }},
            }},
            { n = G.UIT.R, config = { minh = spacing }, nodes = {} },
            { n = G.UIT.R, config = { align = 'cm' }, nodes = {
              { n = G.UIT.C, config = { id = 'hud_ante', align = 'cm', padding = 0.05, minw = col_w, minh = 0.85, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = 'cm', minh = 0.3, maxw = col_w - 0.15 }, nodes = {
                  { n = G.UIT.T, config = { text = localize('k_ante'), scale = 0.85 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                }},
                { n = G.UIT.R, config = { align = 'cm', r = 0.1, minw = col_w - 0.25, colour = temp_col2 }, nodes = {
                  { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME.round_resets, ref_value = 'ante' } }, colours = { G.C.IMPORTANT }, shadow = true, font = G.LANGUAGES['en-us'].font, scale = 1.9 * scale }), id = 'ante_UI_count' } },
                  { n = G.UIT.T, config = { text = ' ', scale = 0.3 * scale } },
                  { n = G.UIT.T, config = { text = '/ ', scale = 0.7 * scale, colour = G.C.WHITE, shadow = true } },
                  { n = G.UIT.T, config = { ref_table = G.GAME, ref_value = 'win_ante', scale = scale, colour = G.C.WHITE, shadow = true } },
                }},
              }},
              { n = G.UIT.C, config = { minw = spacing }, nodes = {} },
              { n = G.UIT.C, config = { align = 'cm', padding = 0.05, minw = col_w, minh = 0.85, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = 'cm', maxw = col_w - 0.15 }, nodes = {
                  { n = G.UIT.T, config = { text = localize('k_round'), minh = 0.3, scale = 0.85 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                }},
                { n = G.UIT.R, config = { align = 'cm', r = 0.1, minw = col_w - 0.25, colour = temp_col2, id = 'row_round_text' }, nodes = {
                  { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME, ref_value = 'round' } }, colours = { G.C.IMPORTANT }, shadow = true, scale = 1.9 * scale }), id = 'round_UI_count' } },
                }},
              }},
            }},
          }},
        },
      }

      return {
        n = G.UIT.ROOT,
        config = { align = 'cm', padding = 0.03, colour = G.C.UI.TRANSPARENT_DARK },
        nodes = {
          { n = G.UIT.R, config = { align = 'cm', padding = 0.05, colour = G.C.DYN_UI.MAIN, r = 0.1 }, nodes = {
            { n = G.UIT.R, config = { align = 'cm', colour = temp_col2, r = 0.1, minh = 30, padding = 0.08 }, nodes = {
              { n = G.UIT.R, config = { align = 'cm', minh = 0.15 }, nodes = {} },
              { n = G.UIT.R, config = { align = 'cm', id = 'row_blind', minw = 1, minh = 3.45 }, nodes = {} },
              dollars_chips_block,
              hand_block,
              buttons_row,
              round_block,
            }},
          }},
        },
      }
    end
  end

  -- Flush queued same-frame tap press before release executes
  if Controller and type(Controller.L_cursor_release) == 'function' then
    local raw_L_release = Controller.L_cursor_release
    function Controller:L_cursor_release(x, y)
      if self.L_cursor_queue and G and G.TILESCALE and G.TILESIZE then
        local q = self.L_cursor_queue
        self.L_cursor_queue = nil
        local denom = G.TILESCALE * G.TILESIZE
        if denom > 0 and G.CURSOR and G.CURSOR.T then
          G.CURSOR.T.x = q.x / denom
          G.CURSOR.T.y = q.y / denom
        end
        safe_call(self, 'get_cursor_collision', G.CURSOR and G.CURSOR.T)
        safe_call(self, 'update_focus')
        safe_call(self, 'set_cursor_hover')
        if type(self.L_cursor_press) == 'function' then
          pcall(self.L_cursor_press, self, q.x, q.y)
        end
      end
      return raw_L_release(self, x, y)
    end
  end

  local function rebuild_hud_if_needed(mobile_mode)
    if not G or G.STAGE ~= G.STAGES.RUN then return end

    if G.buttons and G.__mob_buttons_mobile ~= mobile_mode
       and type(create_UIBox_buttons) == 'function' and UIBox and G.hand
       and type(G.buttons.get_UIE_by_ID) == 'function' then
      local was_visible = G.buttons.states and G.buttons.states.visible
      safe_call(G.buttons, 'remove')
      G.buttons = UIBox{
        definition = create_UIBox_buttons(),
        config = { align = 'bm', offset = { x = 0, y = mobile_mode and 0.44 or 0.3 }, major = G.hand, bond = 'Weak' },
      }
      if G.buttons and G.buttons.states and was_visible ~= nil then
        G.buttons.states.visible = was_visible
      end
    end

    if not G.HUD or G.__mob_hud_mobile == mobile_mode then return end
    if type(create_UIBox_HUD) ~= 'function' or not UIBox or type(G.HUD.get_UIE_by_ID) ~= 'function' then return end

    local old_blind_offset_y = (G.HUD_blind and G.HUD_blind.alignment and G.HUD_blind.alignment.offset and G.HUD_blind.alignment.offset.y) or -10
    safe_call(G.HUD, 'remove')
    G.HUD = UIBox{
      definition = create_UIBox_HUD(),
      config = { align = 'cli', offset = { x = -0.7, y = 0 }, major = G.ROOM_ATTACH },
    }
    if not G.HUD or type(G.HUD.get_UIE_by_ID) ~= 'function' then return end

    local row_blind = G.HUD:get_UIE_by_ID('row_blind')
    if G.HUD_blind and row_blind then
      if type(G.HUD_blind.set_role) == 'function' then
        pcall(G.HUD_blind.set_role, G.HUD_blind, { major = row_blind })
      elseif G.HUD_blind.role then
        G.HUD_blind.role.major = row_blind
      end
      if G.HUD_blind.alignment then
        G.HUD_blind.alignment.offset = G.HUD_blind.alignment.offset or { x = 0, y = old_blind_offset_y }
        G.HUD_blind.alignment.offset.y = old_blind_offset_y
        G.HUD_blind.alignment.prev_type = nil
      end
      safe_call(G.HUD_blind, 'align_to_major')
      safe_call(G.HUD_blind, 'recalculate')
    end

    G.hand_text_area = {
      chips = G.HUD:get_UIE_by_ID('hand_chips'),
      mult = G.HUD:get_UIE_by_ID('hand_mult'),
      ante = G.HUD:get_UIE_by_ID('ante_UI_count'),
      round = G.HUD:get_UIE_by_ID('round_UI_count'),
      chip_total = G.HUD:get_UIE_by_ID('hand_chip_total'),
      handname = G.HUD:get_UIE_by_ID('hand_name'),
      hand_level = G.HUD:get_UIE_by_ID('hand_level'),
      game_chips = G.HUD:get_UIE_by_ID('chip_UI_count'),
      blind_chips = G.HUD_blind and G.HUD_blind:get_UIE_by_ID('HUD_blind_count') or nil,
      blind_spacer = G.HUD:get_UIE_by_ID('blind_spacer'),
    }

    if G.deck and G.deck.children and G.deck.children.view_deck then
      safe_call(G.deck.children.view_deck, 'remove')
      G.deck.children.view_deck = nil
    end
  end

  local function sync_hud_tags_layout()
    if not G or not G.HUD_tags or not G.HUD_tags[1] then return end
    local ox = G.__mob_tag_offset_x
    if ox == nil then ox = 0.7 end
    local first = G.HUD_tags[1]
    if first.alignment and first.alignment.offset then
      first.alignment.type = 'bri'
      first.alignment.offset.x = ox
      first.alignment.offset.y = is_mobile_mode() and -0.10 or 0
      first.alignment.prev_type = nil
    end
    for i = 1, #G.HUD_tags do
      local t = G.HUD_tags[i]
      if t then
        if i > 1 and t.alignment then
          t.alignment.prev_type = nil
        end
        safe_call(t, 'align_to_major')
        safe_call(t, 'recalculate')
        safe_call(t, 'hard_set_VT')
      end
    end
  end

  function ATB_APPLY_MOBILE_LAYOUT()
    if not G or not G.window_prev or not G.TILESIZE or not G.TILESCALE then return end
    local w = G.__mob_win_w or love.graphics.getWidth()
    local h = G.__mob_win_h or love.graphics.getHeight()
    if not w or not h or w <= 0 or h <= 0 then return end

    local unit_px = G.TILESIZE * G.TILESCALE
    if unit_px <= 0 then return end

    local safe_left_px, safe_right_px = get_safe_insets()
    local hud_safe_shift = math.max(0, (safe_left_px or 0) / unit_px)
    local right_safe_shift = math.max(0, (safe_right_px or 0) / unit_px)
    local vis_w = w / unit_px
    local mobile_mode = is_mobile_mode()
    local wide_mobile = mobile_mode and vis_w > 22.8

    sync_mobile_ergonomics(mobile_mode)
    rebuild_hud_if_needed(mobile_mode)

    local prev_dims = {}
    for _, area in ipairs({ G.hand, G.jokers, G.consumeables, G.deck }) do
      if area and area.T then
        prev_dims[area] = { x = area.T.x, y = area.T.y, w = area.T.w, h = area.T.h }
      end
    end

    local area_h = mobile_mode and (1.12 * G.CARD_H) or (0.95 * G.CARD_H)
    local hand_h = get_hand_desired_h(mobile_mode)
    local vis_right = (G.ROOM and G.ROOM.T) and (vis_w - G.ROOM.T.x) or G.TILE_W
    local tag_rail_w = 1.08

    if wide_mobile then
      local extra_w = math.max(0, math.min(vis_w - 22.1, 5.5))
      local left_shift = extra_w * 0.39
      local right_shift = extra_w * 0.40

      G.DRAW_HASH_BUFF = math.max(2, math.ceil(math.max(left_shift, right_shift)) + 3)

      if G.STAGE == G.STAGES.RUN then
        if G.HUD and G.HUD.alignment and G.HUD.alignment.offset then
          G.HUD.alignment.offset.x = -0.7 - left_shift + hud_safe_shift
          safe_call(G.HUD, 'align_to_major')
          safe_call(G.HUD, 'recalculate')
          safe_call(G.HUD_blind, 'align_to_major')
        end

        local play_left = 4.86 - left_shift + hud_safe_shift
        local tag_right_max = vis_right - 0.16 - right_safe_shift
        if G.deck and G.deck.T then
          local deck_right = math.min(G.TILE_W + right_shift - 0.35 - right_safe_shift, tag_right_max - tag_rail_w)
          G.deck.T.h = area_h
          G.deck.T.x = deck_right - G.deck.T.w
          G.deck.T.y = G.TILE_H - G.deck.T.h - 0.42
          G.__mob_tag_offset_x = math.min(tag_right_max, deck_right + tag_rail_w) - G.TILE_W
        else
          G.__mob_tag_offset_x = tag_right_max - G.TILE_W
        end

        if G.hand and G.hand.T then
          local deck_x = (G.deck and G.deck.T and G.deck.T.x) or (G.TILE_W + right_shift - 2.6 - right_safe_shift)
          local hand_right = deck_x - 0.45
          local base_hand_w = 6 * G.CARD_W
          G.hand.T.h = hand_h
          G.hand.T.w = math.min(base_hand_w + extra_w * 0.70, math.max(base_hand_w, hand_right - play_left))
          G.hand.T.x = play_left + (hand_right - play_left - G.hand.T.w) * 0.5
          G.hand.T.y = get_hand_desired_y(true)
        end

        if G.play and G.play.T and G.hand and G.hand.T then
          G.play.T.w = 5.3 * G.CARD_W + extra_w * 0.23
          G.play.T.x = G.hand.T.x + (G.hand.T.w - G.play.T.w) * 0.5
          G.play.T.y = G.hand.T.y - 3.55
        end

        if G.jokers and G.jokers.T then
          local top_right = G.TILE_W + right_shift - 0.9 - right_safe_shift
          local top_avail = math.max(14.95, top_right - play_left)
          G.jokers.T.h = area_h
          G.jokers.T.w = math.min(4.9 * G.CARD_W + extra_w * 0.48, top_avail * 0.66)
          G.jokers.T.x = play_left - 0.05
          G.jokers.T.y = 0

          if G.consumeables and G.consumeables.T then
            local base_cons_w = 2.3 * G.CARD_W
            G.consumeables.T.h = area_h
            G.consumeables.T.w = math.min(base_cons_w + extra_w * 0.23, math.max(base_cons_w, top_avail - G.jokers.T.w - 0.25))
            G.consumeables.T.x = G.jokers.T.x + G.jokers.T.w + 0.25
            G.consumeables.T.y = 0
          end

          if G.discard and G.discard.T then
            G.discard.T.x = G.jokers.T.x + G.jokers.T.w / 2 + 0.3 + 15
            G.discard.T.y = 4.2
          end
        end

        if G.buttons and G.buttons.alignment and G.buttons.alignment.offset then
          G.buttons.alignment.type = 'bm'
          G.buttons.alignment.offset.x = 0
          G.buttons.alignment.offset.y = 0.44
          G.buttons.alignment.prev_type = nil
        end
        sync_buttons_visibility()
        for _, area in ipairs({ G.hand, G.play, G.jokers, G.consumeables, G.deck, G.discard }) do
          safe_call(area, 'hard_set_VT')
          safe_call(area, 'align_cards')
        end
        for _, box in ipairs({ G.buttons, G.shop, G.blind_select, G.booster_pack }) do
          safe_call(box, 'align_to_major')
          safe_call(box, 'recalculate')
        end
        sync_hud_tags_layout()
      end
    else
      G.DRAW_HASH_BUFF = 2
      local ratio = w / math.max(1, h)
      local is_square_or_portrait = ratio <= 1.25
      -- Square/foldable inner screens typically place cameras on the top edge, not left bezel
      local eff_hud_shift = is_square_or_portrait and 0 or hud_safe_shift
      local eff_right_shift = is_square_or_portrait and 0 or right_safe_shift
      local right_bound = math.min(G.TILE_W - 0.40, vis_right - 0.30) - eff_right_shift

      if G.STAGE == G.STAGES.RUN then
        if G.HUD and G.HUD.alignment and G.HUD.alignment.offset then
          G.HUD.alignment.offset.x = -0.7 + eff_hud_shift
          safe_call(G.HUD, 'align_to_major')
          safe_call(G.HUD, 'recalculate')
          safe_call(G.HUD_blind, 'align_to_major')
        end

        local play_left = 4.86 + eff_hud_shift
        local tag_right_max = math.min(G.TILE_W + 0.70, vis_right - 0.14) - eff_right_shift
        if G.deck and G.deck.T then
          G.deck.T.h = area_h
          if mobile_mode then
            local deck_right = math.min(right_bound, tag_right_max - tag_rail_w)
            G.deck.T.x = deck_right - G.deck.T.w
            G.deck.T.y = G.TILE_H - G.deck.T.h - 0.42
            G.__mob_tag_offset_x = math.min(tag_right_max, deck_right + tag_rail_w) - G.TILE_W
          else
            G.deck.T.x = G.TILE_W - G.deck.T.w - 0.5
            G.deck.T.y = G.TILE_H - G.deck.T.h
            G.__mob_tag_offset_x = 0.7
          end
        else
          G.__mob_tag_offset_x = mobile_mode and (tag_right_max - G.TILE_W) or 0.7
        end

        if G.hand and G.hand.T then
          local deck_x = (G.deck and G.deck.T and G.deck.T.x) or (right_bound - 2.25)
          local avail_w = math.max(4.5 * G.CARD_W, deck_x - 0.35 - play_left)
          G.hand.T.h = hand_h
          G.hand.T.w = math.min(6 * G.CARD_W, avail_w)
          G.hand.T.x = play_left + math.max(0, (avail_w - G.hand.T.w) * 0.5)
          G.hand.T.y = get_hand_desired_y(mobile_mode)
        end
        if G.play and G.play.T and G.hand and G.hand.T then
          G.play.T.w = math.min(5.3 * G.CARD_W, G.hand.T.w)
          G.play.T.x = G.hand.T.x + (G.hand.T.w - G.play.T.w) / 2
          G.play.T.y = G.hand.T.y - 3.6
        end
        if G.jokers and G.jokers.T and G.hand and G.hand.T then
          local top_right = mobile_mode and right_bound or (G.TILE_W - 0.5 - eff_right_shift)
          local top_avail = math.max(10, top_right - play_left)
          G.jokers.T.h = area_h
          G.jokers.T.w = math.min(4.9 * G.CARD_W, top_avail * 0.66)
          G.jokers.T.x = play_left
          -- Slightly lift top row on square foldable inner screens with extra vertical room
          G.jokers.T.y = (is_square_or_portrait and G.ROOM and G.ROOM.T.y > 1.5 and not is_tabletop_active()) and -0.35 or 0
        end
        if G.consumeables and G.consumeables.T and G.jokers and G.jokers.T then
          local top_right = mobile_mode and right_bound or (G.TILE_W - 0.5 - eff_right_shift)
          G.consumeables.T.h = area_h
          G.consumeables.T.w = math.min(2.3 * G.CARD_W, math.max(1.85 * G.CARD_W, top_right - (G.jokers.T.x + G.jokers.T.w) - 0.20))
          G.consumeables.T.x = G.jokers.T.x + G.jokers.T.w + 0.20
          G.consumeables.T.y = G.jokers.T.y
        end
        if G.discard and G.discard.T and G.jokers and G.jokers.T then
          G.discard.T.x = G.jokers.T.x + G.jokers.T.w / 2 + 0.3 + 15
          G.discard.T.y = 4.2
        end
        if G.buttons and G.buttons.alignment and G.buttons.alignment.offset then
          G.buttons.alignment.type = 'bm'
          G.buttons.alignment.offset.x = 0
          G.buttons.alignment.offset.y = mobile_mode and 0.44 or 0.3
          G.buttons.alignment.prev_type = nil
        end
        sync_buttons_visibility()
        for _, area in ipairs({ G.hand, G.play, G.jokers, G.consumeables, G.deck, G.discard }) do
          safe_call(area, 'hard_set_VT')
          safe_call(area, 'align_cards')
        end
        for _, box in ipairs({ G.buttons, G.shop, G.blind_select, G.booster_pack }) do
          safe_call(box, 'align_to_major')
          safe_call(box, 'recalculate')
        end
        sync_hud_tags_layout()
      end
    end

    for area, prev in pairs(prev_dims) do
      local dim_changed = area.T and (math.abs(area.T.w - prev.w) > 1e-4 or math.abs(area.T.h - prev.h) > 1e-4)
      local pos_changed = area.T and (math.abs(area.T.x - prev.x) > 1e-4 or math.abs(area.T.y - prev.y) > 1e-4)
      if dim_changed or area.__mob_uibox_mode ~= mobile_mode then
        area.__mob_uibox_mode = mobile_mode
        reset_area_uibox(area)
      elseif pos_changed and area.children and area.children.area_uibox then
        -- Force area_uibox to snap immediately to relocated CardArea (fixes G.deck count label drifting off-screen on fold/unfold!)
        local ui = area.children.area_uibox
        if ui.alignment then ui.alignment.prev_type = nil end
        safe_call(ui, 'align_to_major')
        safe_call(ui, 'recalculate')
        safe_call(ui, 'hard_set_VT')
      end
    end

    if mobile_mode and G.deck and G.deck.children and G.deck.children.view_deck then
      safe_call(G.deck.children.view_deck, 'remove')
      G.deck.children.view_deck = nil
    end

    sync_cards_scale(mobile_mode and MOBILE_CARD_VISUAL_SCALE or DESKTOP_CARD_VISUAL_SCALE)
  end

  -- Resize handler: adaptive render canvas + 1/3-res background canvas + foldable square & tabletop hover support
  function love.resize(w, h)
    if not w or not h or w <= 0 or h <= 0 then return end
    if not G or not G.window_prev then return end

    local _, _, vp_w, vp_h = get_game_viewport()
    w, h = vp_w, vp_h

    G.__mob_win_w = w
    G.__mob_win_h = h

    local ratio = w / h
    local mobile_wide = is_mobile_mode() and ratio > 1.80
    local mobile_narrow = (ratio < G.window_prev.orig_ratio) and (is_mobile_mode() or w <= 900)
    local is_square_fold = is_mobile_mode() and ratio <= 1.25 and not is_tabletop_active()

    if ratio < G.window_prev.orig_ratio then
      local fit_factor = is_square_fold and (21.6 / 21.15) or (mobile_narrow and (22.0 / 21.15) or 1)
      G.TILESCALE = G.window_prev.orig_scale * fit_factor * w / G.window_prev.w
    else
      local fit_factor = mobile_wide and (12.9 / 12.55) or 1
      G.TILESCALE = G.window_prev.orig_scale * fit_factor * h / G.window_prev.h
    end

    if G.ROOM then
      G.ROOM.T.w = G.TILE_W
      G.ROOM.T.h = G.TILE_H
      if G.ROOM_ATTACH then
        G.ROOM_ATTACH.T.w = G.TILE_W
        G.ROOM_ATTACH.T.h = G.TILE_H
      end
      if ratio < G.window_prev.orig_ratio then
        G.ROOM.T.x = mobile_narrow and 0.78 or G.ROOM_PADDING_W
        G.ROOM.T.y = (h / (G.TILESIZE * G.TILESCALE) - (G.ROOM.T.h + G.ROOM_PADDING_H)) / 2 + G.ROOM_PADDING_H / 2
      else
        G.ROOM.T.y = mobile_wide and 0.525 or G.ROOM_PADDING_H
        G.ROOM.T.x = (w / (G.TILESIZE * G.TILESCALE) - (G.ROOM.T.w + G.ROOM_PADDING_W)) / 2 + G.ROOM_PADDING_W / 2
      end
      G.ROOM_ORIG = { x = G.ROOM.T.x, y = G.ROOM.T.y, r = G.ROOM.T.r }
      safe_call(G.buttons, 'recalculate')
      safe_call(G.HUD, 'recalculate')
      safe_call(G.OVERLAY_MENU, 'recalculate')
      safe_call(G.SPLASH_LOGO, 'recalculate')
    end

    G.WINDOWTRANS = {
      x = 0, y = 0,
      w = G.TILE_W + 2 * G.ROOM_PADDING_W,
      h = G.TILE_H + 2 * G.ROOM_PADDING_H,
      real_window_w = w,
      real_window_h = h,
    }

    -- Adaptive internal render resolution cap for 3x DPR phones
    local cap = get_render_cap()
    local short_edge = math.min(w, h)
    local cscale = 1
    if cap and cap > 0 and short_edge > cap then
      cscale = cap / short_edge
    end
    G.CANV_SCALE = cscale
    G.__mob_canvas_scale = cscale
    M.stats.canvas_scale = cscale

    local cw = math.max(1, math.floor(w * cscale + 0.5))
    local ch = math.max(1, math.floor(h * cscale + 0.5))
    if G.CANVAS and type(G.CANVAS.release) == 'function' then
      pcall(G.CANVAS.release, G.CANVAS)
    end
    G.CANVAS = love.graphics.newCanvas(cw, ch, { type = '2d', readable = true, dpiscale = 1 })
    G.CANVAS:setFilter('linear', 'linear')
    G.AA_CANVAS = nil

    -- Low-res offscreen background shader canvas (~1/3 scale, max 720px long edge -> ~9x fewer GPU trig ops)
    local long_edge = math.max(w, h)
    local bg_scale = math.min(1 / 3, 720 / math.max(1, long_edge))
    if bg_scale < 0.2 then bg_scale = 0.2 end
    local bw = math.max(160, math.floor(w * bg_scale + 0.5))
    local bh = math.max(120, math.floor(h * bg_scale + 0.5))
    M.stats.bg_scale = bg_scale
    if G.__mob_bg_canvas and type(G.__mob_bg_canvas.release) == 'function' then
      pcall(G.__mob_bg_canvas.release, G.__mob_bg_canvas)
    end
    G.__mob_bg_canvas = love.graphics.newCanvas(bw, bh, { type = '2d', readable = true, dpiscale = 1 })
    G.__mob_bg_canvas:setFilter('linear', 'linear')

    ATB_APPLY_MOBILE_LAYOUT()
    sync_cards_scale(is_mobile_mode() and MOBILE_CARD_VISUAL_SCALE or DESKTOP_CARD_VISUAL_SCALE)
  end

  if type(set_screen_positions) == 'function' then
    local raw_set_screen_positions = set_screen_positions
    set_screen_positions = function(...)
      local ret = raw_set_screen_positions(...)
      ATB_APPLY_MOBILE_LAYOUT()
      return ret
    end
  end

  if Game and type(Game.start_run) == 'function' then
    local raw_start_run = Game.start_run
    function Game:start_run(...)
      ensure_tutorial_progress(self.SETTINGS)
      local ret = raw_start_run(self, ...)
      ATB_APPLY_MOBILE_LAYOUT()
      return ret
    end
  end

  if type(add_tag) == 'function' then
    local raw_add_tag = add_tag
    add_tag = function(...)
      local ret = raw_add_tag(...)
      sync_hud_tags_layout()
      return ret
    end
  end

  if Tag and type(Tag.remove) == 'function' then
    local raw_tag_remove = Tag.remove
    function Tag:remove(...)
      local ret = raw_tag_remove(self, ...)
      sync_hud_tags_layout()
      return ret
    end
  end
end

-- ---------------------------------------------------------------------------
-- 6. Native LuaJIT Hot-Path Optimizations (zero bridge overhead)
-- ---------------------------------------------------------------------------
do
  local abs, sqrt, sin = math.abs, math.sqrt, math.sin
  local str_find = string.find
  local last_move_frame = -1
  local paused_cache = false
  local room_width_cache = nil

  function Moveable:hard_set_T(X, Y, W, H)
    local T, VT, vel = self.T, self.VT, self.velocity
    T.x, T.y, T.w, T.h = X, Y, W, H
    vel.x, vel.y, vel.r, vel.scale = 0, 0, 0, 0
    VT.x, VT.y, VT.w, VT.h = X, Y, W, H
    VT.r, VT.scale = T.r, T.scale
    local room = G.ROOM
    if room then
      local rt = room.T
      self.shadow_parrallax.x = (X + W * 0.5 - rt.w * 0.5) / (rt.w * 0.5) * 1.5
    end
  end

  function Moveable:hard_set_VT()
    local T, VT = self.T, self.VT
    VT.x, VT.y, VT.w, VT.h = T.x, T.y, T.w, T.h
  end

  function Moveable:align_to_major()
    local al = self.alignment
    local at = al.type
    local pt = al.prev_type
    local po, of = al.prev_offset, al.offset
    local changed_type = at ~= pt
    if changed_type then
      al.type_list = {
        a = at == 'a',
        m = str_find(at, 'm'),
        c = str_find(at, 'c'),
        b = str_find(at, 'b'),
        t = str_find(at, 't'),
        l = str_find(at, 'l'),
        r = str_find(at, 'r'),
        i = str_find(at, 'i'),
      }
      al.prev_type = at
    end
    if not changed_type and po.x == of.x and po.y == of.y then return end

    self.NEW_ALIGNMENT = true
    local tl = al.type_list
    local role = self.role
    local major = role.major
    if tl.a or not major then return end

    local ro = role.offset
    local mid = self.Mid or self
    local T = self.T
    local mT = major.T
    local mt = mid.T
    if tl.m then ro.x = 0.5 * mT.w - mt.w * 0.5 + of.x - mt.x + T.x end
    if tl.c then ro.y = 0.5 * mT.h - mt.h * 0.5 + of.y - mt.y + T.y end
    if tl.b then
      if tl.i then ro.y = of.y + mT.h - T.h else ro.y = of.y + mT.h end
    end
    if tl.r then
      if tl.i then ro.x = of.x + mT.w - T.w else ro.x = of.x + mT.w end
    end
    if tl.t then
      if tl.i then ro.y = of.y else ro.y = of.y - T.h end
    end
    if tl.l then
      if tl.i then ro.x = of.x else ro.x = of.x - T.w end
    end
    ro.x = ro.x or 0
    ro.y = ro.y or 0
    T.x = mT.x + ro.x
    T.y = mT.y + ro.y
    po = po or {}
    al.prev_offset = po
    po.x, po.y = of.x, of.y
  end

  function Moveable:move(dt)
    local FRAME = self.FRAME
    local frame_move = G.FRAMES.MOVE
    if FRAME.MOVE >= frame_move then return end
    if frame_move ~= last_move_frame then
      last_move_frame = frame_move
      local settings = G.SETTINGS
      paused_cache = settings and settings.paused or false
      local room = G.ROOM
      room_width_cache = room and room.T.w or nil
    end
    FRAME.OLD_MAJOR = FRAME.MAJOR
    FRAME.MAJOR = nil
    FRAME.MOVE = frame_move
    if paused_cache and not self.created_on_pause then return end

    local al = self.alignment
    local po, of = al.prev_offset, al.offset
    if (al.type ~= al.prev_type) or (po.x ~= of.x) or (po.y ~= of.y) then
      self:align_to_major()
    end
    self.CALCING = nil

    local role = self.role
    local rt = role.role_type
    if rt == 'Glued' then
      local major = role.major
      if major then
        local T = major.T
        local VT, mVT = self.VT, major.VT
        self.T = T
        local mw = mVT.w
        VT.x = mVT.x + (0.5 * (1 - mw / T.w) * T.w)
        VT.y, VT.w, VT.h, VT.r, VT.scale = mVT.y, mw, mVT.h, mVT.r, mVT.scale
        self.pinch = major.pinch
        self.shadow_parrallax = major.shadow_parrallax
      end
    elseif rt == 'Minor' then
      local major = role.major
      if major then
        if major.FRAME.MOVE < frame_move then major:move(dt) end
        local stat = major.STATIONARY
        self.STATIONARY = stat
        if stat and not self.NEW_ALIGNMENT and not self.juice
           and not self.config.refresh_movement
           and role.xy_bond ~= 'Weak' and role.r_bond ~= 'Weak' then
          if not (al and al.lr_clamp) then
            self.NEW_ALIGNMENT = false
            return
          end
        else
          self.CALCING = true
          self:move_with_major(dt)
        end
      end
    elseif rt == 'Major' then
      self.STATIONARY = true
      local T, VT, vel = self.T, self.VT, self.velocity
      local pinch = self.pinch
      local zoom_idle = true
      if self.zoom then
        local st = self.states
        if st.drag.is or st.hover.is then zoom_idle = false end
      end
      if zoom_idle and not self.juice and not pinch.x and not pinch.y
         and not (al and al.lr_clamp)
         and T.x == VT.x and T.y == VT.y and T.w == VT.w and T.h == VT.h
         and T.r == VT.r and T.scale == VT.scale
         and vel.x == 0 and vel.y == 0 and vel.r == 0 and abs(vel.scale) <= 0.001 then
        local rw = room_width_cache
        if rw and (self.__mob_px ~= T.x or self.__mob_pw ~= T.w or self.__mob_rw ~= rw) then
          local half = rw * 0.5
          self.shadow_parrallax.x = (T.x + T.w * 0.5 - half) / half * 1.5
          self.__mob_px, self.__mob_pw, self.__mob_rw = T.x, T.w, rw
        end
        self.NEW_ALIGNMENT = false
        return
      end

      local juice = self.juice
      if juice and not juice.handled_elsewhere then
        local now = G.TIMERS.REAL
        local jend = juice.end_time
        if jend < now then
          self.juice = nil; juice = nil
        else
          local jstart = juice.start_time
          local ratio = (jend - now) / (jend - jstart)
          local r2 = ratio * ratio
          local r3 = r2 * ratio
          if r2 < 0 then r2 = 0 end
          if r3 < 0 then r3 = 0 end
          juice.scale = juice.scale_amt * sin(50.8 * (now - jstart)) * r3
          juice.r = juice.r_amt * sin(40.8 * (now - jstart)) * r2
        end
      end

      local tx, ty = T.x, T.y
      local vx, vy = VT.x, VT.y
      local dvx, dvy = vel.x, vel.y
      if (tx ~= vx or abs(dvx) > 0.01) or (ty ~= vy or abs(dvy) > 0.01) then
        local ex = G.exp_times
        local exy = ex.xy
        dvx = exy * dvx + (1 - exy) * (tx - vx) * 35 * dt
        dvy = exy * dvy + (1 - exy) * (ty - vy) * 35 * dt
        local sp2 = dvx * dvx + dvy * dvy
        local mv = ex.max_vel
        if sp2 > mv * mv then
          local av = sqrt(sp2)
          dvx = mv * dvx / av
          dvy = mv * dvy / av
        end
        self.STATIONARY = false
        vx = vx + dvx; vy = vy + dvy
        if abs(vx - tx) < 0.01 and abs(dvx) < 0.01 then vx = tx; dvx = 0 end
        if abs(vy - ty) < 0.01 and abs(dvy) < 0.01 then vy = ty; dvy = 0 end
        VT.x, VT.y = vx, vy
        vel.x, vel.y = dvx, dvy
      end

      local des_r = T.r + 0.015 * vel.x / dt + (juice and juice.r * 2 or 0)
      if des_r ~= VT.r or abs(vel.r) > 0.001 then
        self.STATIONARY = false
        local exr = G.exp_times.r
        vel.r = exr * vel.r + (1 - exr) * (des_r - VT.r)
        VT.r = VT.r + vel.r
      end
      if abs(VT.r - T.r) < 0.001 and abs(vel.r) < 0.001 then VT.r = T.r; vel.r = 0 end

      local extra = 0
      if self.zoom then
        local st = self.states
        if st.drag.is then extra = extra + 0.1 end
        if st.hover.is then extra = extra + 0.05 end
      end
      if juice then extra = extra + (juice.scale or 0) end
      local des = T.scale + extra
      if des ~= VT.scale or abs(vel.scale) > 0.001 then
        self.STATIONARY = false
        local exs = G.exp_times.scale
        vel.scale = exs * vel.scale + (1 - exs) * (des - VT.scale)
        VT.scale = VT.scale + vel.scale
      end

      local px, py = pinch.x, pinch.y
      if (T.w ~= VT.w and not px) or (T.h ~= VT.h and not py)
         or (VT.w > 0 and px) or (VT.h > 0 and py) then
        self.STATIONARY = false
        local step = 8 * dt
        local w = VT.w + step * (px and -1 or 1) * T.w
        local h = VT.h + step * (py and -1 or 1) * T.h
        local tw, th = T.w, T.h
        if w > tw then w = tw end; if w < 0 then w = 0 end
        if h > th then h = th end; if h < 0 then h = 0 end
        VT.w, VT.h = w, h
      end

      local rw = room_width_cache
      if rw then
        local half = rw * 0.5
        self.shadow_parrallax.x = (T.x + T.w * 0.5 - half) / half * 1.5
        self.__mob_px, self.__mob_pw, self.__mob_rw = T.x, T.w, rw
      end
    end

    if al and al.lr_clamp then
      local T, VT = self.T, self.VT
      local rw = G.ROOM.T.w
      if T.x < 0 then T.x = 0 end; if VT.x < 0 then VT.x = 0 end
      if T.x + T.w > rw then T.x = rw - T.w end
      if VT.x + VT.w > rw then VT.x = rw - VT.w end
    end
    self.NEW_ALIGNMENT = false
  end

  function Node:draw_boundingrect()
    self.under_overlay = G.under_overlay
    if not G.DEBUG then return end
    local transform = self.VT or self.T
    love.graphics.push()
    love.graphics.scale(G.TILESCALE, G.TILESCALE)
    love.graphics.translate(transform.x * G.TILESIZE + transform.w * G.TILESIZE * 0.5,
                            transform.y * G.TILESIZE + transform.h * G.TILESIZE * 0.5)
    love.graphics.rotate(transform.r)
    love.graphics.translate(-transform.w * G.TILESIZE * 0.5,
                            -transform.h * G.TILESIZE * 0.5)
    love.graphics.setLineWidth(1 + (self.states.focus.is and 1 or 0))
    if self.states.collide.is then love.graphics.setColor(0, 1, 0, 0.3)
    else love.graphics.setColor(1, 0, 0, 0.3) end
    love.graphics.rectangle('fill', 0, 0, transform.w * G.TILESIZE, transform.h * G.TILESIZE)
    love.graphics.pop()
  end

  function UIElement:update(dt)
    local cfg = self.config
    if cfg.button_delay then
      cfg.button_temp = cfg.button or cfg.button_temp
      cfg.button = nil
      cfg.button_delay_progress = (G.TIMERS.REAL - cfg.button_delay_start) / cfg.button_delay
      if G.TIMERS.REAL >= cfg.button_delay_end then cfg.button_delay = nil end
    end
    if cfg.button_temp and not cfg.button_delay then cfg.button = cfg.button_temp end
    if self.button_clicked then self.button_clicked = nil end
    local fn = cfg.func
    if fn then
      local ft = G.ARGS.FUNC_TRACKER
      if not ft then ft = {}; G.ARGS.FUNC_TRACKER = ft end
      ft[fn] = (ft[fn] or 0) + 1
      G.FUNCS[fn](self)
    end
    local uit = self.UIT
    if uit == G.UIT.T then self:update_text() end
    if uit == G.UIT.O then self:update_object() end
    Node.update(self, dt)
  end

  function UIElement:draw_children(layer)
    if not self.states.visible then return end
    local children = self.children
    for k, v in pairs(children) do
      local cfg = v.config
      if not cfg.draw_layer and k ~= 'h_popup' and k ~= 'alert' then
        local ds, dr = v.draw_self, v.draw
        if ds and not cfg.draw_after then ds(v) else dr(v) end
        local dc = v.draw_children
        if dc then dc(v) end
        if ds and cfg.draw_after then ds(v) else dr(v) end
      end
    end
  end
end

-- ---------------------------------------------------------------------------
-- 7. Optimized Game:draw() with 1/3-res Background Canvas, Flat CRT & Adaptive Upscale
-- ---------------------------------------------------------------------------
do
  local FLAT_ONE = { 1.0, 1.0 }
  local logged_first_draw = false
  local logged_menu_ready = false
  local crt_cached_shader = nil
  local crt_uniform_cache = nil
  local function crt_send(shader, name, val)
    if crt_cached_shader ~= shader then
      crt_cached_shader = shader
      crt_uniform_cache = {}
    end
    local has = crt_uniform_cache[name]
    if has == nil then
      has = (type(shader.hasUniform) == 'function') and shader:hasUniform(name) or false
      crt_uniform_cache[name] = has
    end
    if has then
      shader:send(name, val)
    end
  end

  function Game:draw()
    local lg = love.graphics
    if not lg or (lg.isActive and not lg.isActive()) then return end

    local draw_t0 = love.timer.getTime()
    G.FRAMES.DRAW = G.FRAMES.DRAW + 1
    reset_drawhash()
    if G.OVERLAY_TUTORIAL and not G.OVERLAY_MENU then G.under_overlay = true end

    local _, _, win_w, win_h = get_game_viewport()
    if (not self.CANVAS) or G.__mob_win_w ~= win_w or G.__mob_win_h ~= win_h then
      if love.resize and win_w > 0 and win_h > 0 then
        love.resize(love.graphics.getDimensions())
        _, _, win_w, win_h = get_game_viewport()
      end
    end
    if not self.CANVAS then return end
    local cscale = G.CANV_SCALE or 1
    local bg_canv = G.__mob_bg_canvas

    -- Pre-render heavy procedural swirl background at ~1/3 resolution (~9x fewer shader ops)
    local drew_bg_offscreen = false
    if G.SPLASH_BACK and not G.debug_background_toggle and bg_canv then
      local bw, bh = bg_canv:getDimensions()
      lg.setCanvas{ bg_canv }
      lg.push()
      lg.origin()
      lg.setShader()
      lg.clear(0, 0, 0, 1)
      lg.scale(bw / math.max(1, win_w), bh / math.max(1, win_h))
      G.SPLASH_BACK:translate_container()
      G.SPLASH_BACK:draw()
      lg.pop()
      drew_bg_offscreen = true
    end

    lg.setCanvas{ self.CANVAS }
    lg.push()
    lg.origin()
    lg.setShader()
    lg.clear(0, 0, 0, 1)

    if drew_bg_offscreen then
      local cw, ch = self.CANVAS:getDimensions()
      local bw, bh = bg_canv:getDimensions()
      lg.setColor(1, 1, 1, 1)
      lg.draw(bg_canv, 0, 0, 0, cw / bw, ch / bh)
    elseif G.SPLASH_BACK then
      lg.push()
      lg.scale(cscale)
      if G.debug_background_toggle then
        lg.clear(0, 1, 0, 1)
      else
        G.SPLASH_BACK:translate_container()
        G.SPLASH_BACK:draw()
      end
      lg.pop()
    end

    lg.scale(cscale)

    if not G.debug_UI_toggle then
      for k, v in pairs(self.I.NODE) do
        if not v.parent then
          lg.push()
          v:translate_container()
          v:draw()
          lg.pop()
        end
      end

      for k, v in pairs(self.I.MOVEABLE) do
        if not v.parent then
          lg.push()
          v:translate_container()
          v:draw()
          lg.pop()
        end
      end

      if G.SPLASH_LOGO then
        lg.push()
        G.SPLASH_LOGO:translate_container()
        G.SPLASH_LOGO:draw()
        lg.pop()
      end

      if G.debug_splash_size_toggle then
        for k, v in pairs(self.I.CARDAREA) do
          if not v.parent then
            lg.push()
            v:translate_container()
            v:draw()
            lg.pop()
          end
        end
      else
        if (not self.OVERLAY_MENU) or (not self.F_HIDE_BG) then
          for k, v in pairs(self.I.UIBOX) do
            if not v.attention_text and not v.parent and v ~= self.OVERLAY_MENU and v ~= self.screenwipe
               and v ~= self.OVERLAY_TUTORIAL and v ~= self.debug_tools and v ~= self.online_leaderboard
               and v ~= self.achievement_notification then
              lg.push()
              v:translate_container()
              v:draw()
              lg.pop()
            end
          end

          for k, v in pairs(self.I.CARDAREA) do
            if not v.parent then
              lg.push()
              v:translate_container()
              v:draw()
              lg.pop()
            end
          end

          for k, v in pairs(self.I.CARD) do
            if (not v.parent and v ~= self.CONTROLLER.dragging.target and v ~= self.CONTROLLER.focused.target) then
              lg.push()
              v:translate_container()
              v:draw()
              lg.pop()
            end
          end

          for k, v in pairs(self.I.UIBOX) do
            if v.attention_text and v ~= self.debug_tools and v ~= self.online_leaderboard and v ~= self.achievement_notification then
              lg.push()
              v:translate_container()
              v:draw()
              lg.pop()
            end
          end

          if G.SPLASH_FRONT then
            lg.push()
            G.SPLASH_FRONT:translate_container()
            G.SPLASH_FRONT:draw()
            lg.pop()
          end

          G.under_overlay = false
          if self.OVERLAY_TUTORIAL then
            lg.push()
            self.OVERLAY_TUTORIAL:translate_container()
            self.OVERLAY_TUTORIAL:draw()
            lg.pop()
            if self.OVERLAY_TUTORIAL.highlights then
              for k, v in ipairs(self.OVERLAY_TUTORIAL.highlights) do
                lg.push()
                v:translate_container()
                v:draw()
                if v.draw_children then v:draw_self(); v:draw_children() end
                lg.pop()
              end
            end
          end
        end

        if (self.OVERLAY_MENU) or (not self.F_HIDE_BG) then
          if self.OVERLAY_MENU and self.OVERLAY_MENU ~= self.CONTROLLER.dragging.target then
            lg.push()
            self.OVERLAY_MENU:translate_container()
            self.OVERLAY_MENU:draw()
            lg.pop()
          end
        end

        if self.debug_tools and self.debug_tools ~= self.CONTROLLER.dragging.target then
          lg.push()
          self.debug_tools:translate_container()
          self.debug_tools:draw()
          lg.pop()
        end

        G.ALERT_ON_SCREEN = nil
        for k, v in pairs(self.I.ALERT) do
          lg.push()
          v:translate_container()
          v:draw()
          G.ALERT_ON_SCREEN = true
          lg.pop()
        end

        if self.CONTROLLER.dragging.target and self.CONTROLLER.dragging.target ~= self.CONTROLLER.focused.target then
          lg.push()
          G.CONTROLLER.dragging.target:translate_container()
          G.CONTROLLER.dragging.target:draw()
          lg.pop()
        end

        if self.CONTROLLER.focused.target and getmetatable(self.CONTROLLER.focused.target) == Card
           and (self.CONTROLLER.focused.target.area ~= G.hand or self.CONTROLLER.focused.target == self.CONTROLLER.dragging.target) then
          lg.push()
          G.CONTROLLER.focused.target:translate_container()
          G.CONTROLLER.focused.target:draw()
          lg.pop()
        end

        for k, v in pairs(self.I.POPUP) do
          lg.push()
          v:translate_container()
          v:draw()
          lg.pop()
        end

        if self.achievement_notification then
          lg.push()
          self.achievement_notification:translate_container()
          self.achievement_notification:draw()
          lg.pop()
        end

        if self.screenwipe then
          lg.push()
          self.screenwipe:translate_container()
          self.screenwipe:draw()
          lg.pop()
        end

        if not IS_MOBILE_ENV then
          lg.push()
          self.CURSOR:translate_container()
          lg.translate(-self.CURSOR.T.w * G.TILESCALE * G.TILESIZE * 0.5, -self.CURSOR.T.h * G.TILESCALE * G.TILESIZE * 0.5)
          self.CURSOR:draw()
          lg.pop()
        end
      end
    end
    lg.pop()

    -- Final screen blit with flattened CRT post-processing (bypassed completely when CRT == 0 & bloom off)
    lg.setCanvas()
    lg.push()
    lg.origin()
    lg.setColor(G.C.WHITE)
    local crt = G.SHADERS and G.SHADERS['CRT']
    local crt_active = crt and ((G.SETTINGS.GRAPHICS.crt or 0) > 0.01 or (G.SETTINGS.GRAPHICS.bloom or 1) > 1)
    if crt_active and (not G.recording_mode or G.video_control) then
      G.ARGS.eased_cursor_pos = G.ARGS.eased_cursor_pos or {
        x = G.CURSOR.T.x, y = G.CURSOR.T.y,
        sx = G.CONTROLLER.cursor_position.x, sy = G.CONTROLLER.cursor_position.y,
      }
      G.screenwipe_amt = G.screenwipe_amt and (0.95 * G.screenwipe_amt + 0.05 * ((self.screenwipe and 0.4 or self.screenglitch and 0.4) or 0)) or 1
      local crt_eff = G.SETTINGS.GRAPHICS.crt * 0.3
      crt_send(crt, 'distortion_fac', FLAT_ONE)
      crt_send(crt, 'scale_fac', FLAT_ONE)
      crt_send(crt, 'feather_fac', 0.02)
      crt_send(crt, 'bloom_fac', (G.SETTINGS.GRAPHICS.bloom or 1) - 1)
      crt_send(crt, 'time', (G.TIMERS.REAL or 0) % 3600)
      crt_send(crt, 'noise_fac', 0.001 * crt_eff / 100)
      crt_send(crt, 'crt_intensity', 0.16 * crt_eff / 100)
      crt_send(crt, 'glitch_intensity', 0)
      crt_send(crt, 'scanlines', math.min(720, self.CANVAS:getPixelHeight() * 0.75 / cscale))
      crt_send(crt, 'mouse_screen_pos', G.video_control and { win_w / 2, win_h / 2 } or { G.ARGS.eased_cursor_pos.sx, G.ARGS.eased_cursor_pos.sy })
      crt_send(crt, 'screen_scale', G.TILESCALE * G.TILESIZE)
      crt_send(crt, 'hovering', 0)
      lg.setShader(crt)
    end

    local cw, ch = self.CANVAS:getDimensions()
    lg.draw(self.CANVAS, 0, 0, 0, win_w / math.max(1, cw), win_h / math.max(1, ch))
    lg.pop()
    lg.setShader()

    if not logged_first_draw then
      logged_first_draw = true
      print(string.format('[BALATRO_BOOT] first_draw win=%dx%d canv=%dx%d state=%s crt=%s', win_w, win_h, cw, ch, tostring(G.STATE), tostring(crt_active)))
    end
    if not logged_menu_ready and (G.MAIN_MENU_UI or (G.STATES and G.STATE == G.STATES.MENU)) then
      logged_menu_ready = true
      print(string.format('[BALATRO_BOOT] menu_ready win=%dx%d', win_w, win_h))
    end

    draw_native_overlays()

    local draw_ms = (love.timer.getTime() - draw_t0) * 1000
    M.stats.draw_ms = M.stats.draw_ms + (draw_ms - M.stats.draw_ms) * 0.08
    if lg.getStats then
      M.stats.gfx_stats = lg.getStats()
    end
  end
end

-- ---------------------------------------------------------------------------
-- 8. Native Touch Gestures: Same-Frame Tap Fix, Two-Finger Deselect, Long-Press, 3-Finger Perf HUD
-- ---------------------------------------------------------------------------
do
  local active_touches = {}
  local two_finger = { active = false, triggered = false, first_time = 0 }
  local long_press = { active = false, triggered = false, is_deck = false, start_x = 0, start_y = 0, start_time = 0 }

  local function count_table(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
  end

  local raw_touchpressed = love.touchpressed
  function love.touchpressed(id, x, y, dx, dy, pressure)
    local now = (love.timer and love.timer.getTime()) or 0
    active_touches[id] = { x = x, y = y, sx = x, sy = y, t = now }
    local cnt = count_table(active_touches)
    if cnt == 2 then
      two_finger.active = true
      two_finger.triggered = false
      two_finger.first_time = now
      for _, info in pairs(active_touches) do
        if info.t < two_finger.first_time then two_finger.first_time = info.t end
      end
      long_press.active = false
    elseif cnt >= 3 then
      -- 3-finger tap toggles the live native Perf HUD
      set_perf_hud(not perf_hud_on)
      two_finger.active = false
      two_finger.triggered = true
      long_press.active = false
      swipe_state.active = false
      swipe_state.dir = nil
      M.haptic(0.014)
    end
    if cnt >= 2 then
      swipe_state.active = false
      swipe_state.dir = nil
    end
    if raw_touchpressed then return raw_touchpressed(id, x, y, dx, dy, pressure) end
  end

  local raw_touchmoved = love.touchmoved
  function love.touchmoved(id, x, y, dx, dy, pressure)
    local info = active_touches[id]
    if info then info.x, info.y = x, y end
    if long_press.active then
      local ddx = x - long_press.start_x
      local ddy = y - long_press.start_y
      local tol = (M._is_point_on_deck and M._is_point_on_deck(long_press.start_x, long_press.start_y)) and 28 or 18
      if ddx * ddx + ddy * ddy > tol * tol then
        long_press.active = false
      end
    end
    if raw_touchmoved then return raw_touchmoved(id, x, y, dx, dy, pressure) end
  end

  local raw_touchreleased = love.touchreleased
  function love.touchreleased(id, x, y, dx, dy, pressure)
    local now = (love.timer and love.timer.getTime()) or 0
    active_touches[id] = nil
    if two_finger.active and not two_finger.triggered and (now - two_finger.first_time) <= 0.42 then
      two_finger.triggered = true
      two_finger.active = false
      M.stats.two_finger_count = M.stats.two_finger_count + 1
      if G and G.CONTROLLER and G.CONTROLLER.queue_R_cursor_press then
        G.CONTROLLER:queue_R_cursor_press(0, 0)
      end
      if ATB_CLEAR_PINNED_TOOLTIP then ATB_CLEAR_PINNED_TOOLTIP() end
      M.haptic(0.016)
    end
    if count_table(active_touches) == 0 then
      two_finger.active = false
      two_finger.triggered = false
    end
    if raw_touchreleased then return raw_touchreleased(id, x, y, dx, dy, pressure) end
  end

  local function update_swipe(x, y)
    if not swipe_state.active then return end
    swipe_state.cx = x
    swipe_state.cy = y
    local dx = x - swipe_state.sx
    local dy = y - swipe_state.sy
    local adx, ady = math.abs(dx), math.abs(dy)
    -- Preserve horizontal card drag-reordering
    if adx > 55 and ady < adx * 1.2 then
      swipe_state.active = false
      swipe_state.dir = nil
      swipe_state.ready = false
      return
    end
    if ady >= 20 then
      long_press.active = false
    end
    if ady >= 40 and ady >= adx * 1.5 then
      local cr = G and G.GAME and G.GAME.current_round
      if dy < 0 and cr and (cr.hands_left or 0) > 0 then
        swipe_state.dir = 'play'
        swipe_state.ready = (ady >= 95)
      elseif dy > 0 and cr and (cr.discards_left or 0) > 0 then
        swipe_state.dir = 'discard'
        swipe_state.ready = (ady >= 95)
      else
        swipe_state.dir = nil
        swipe_state.ready = false
      end
    else
      swipe_state.dir = nil
      swipe_state.ready = false
    end
  end

  local raw_mp = love.mousepressed
  function love.mousepressed(x, y, button, istouch)
    if button == 1 then
      -- Re-enter Tabletop Hover Mode if user taps the top-right pill
      if M._tabletop_reenter_rect and hit_rect(x, y, M._tabletop_reenter_rect) then
        tabletop_pressed_id = '__reenter__'
        M.set_fold_state({ dismissed = false })
        M.haptic(0.014)
        return
      end
      -- Intercept lower-half Tabletop Control Deck taps cleanly (no leak into upper canvas)
      if is_tabletop_active() and y >= M.fold.top then
        tabletop_pressed_id = nil
        for i = 1, #M._tabletop_buttons do
          local btn = M._tabletop_buttons[i]
          if hit_rect(x, y, btn) then
            if btn.enabled then tabletop_pressed_id = btn.id end
            break
          end
        end
        return
      end
    end
    if button == 1 and is_mobile_mode() then
      local now = (love.timer and love.timer.getTime()) or 0
      long_press.active = true
      long_press.triggered = false
      long_press.is_deck = false
      long_press.start_x = x
      long_press.start_y = y
      long_press.start_time = now

      local can_swipe = G and G.SETTINGS and G.SETTINGS.mobile_swipe_actions ~= false
        and G.STATES and G.STATE == G.STATES.SELECTING_HAND
        and not G.OVERLAY_MENU and not G.deck_preview
        and G.hand and G.hand.highlighted and #G.hand.highlighted > 0
      if can_swipe then
        swipe_state.active = true
        swipe_state.sx, swipe_state.sy = x, y
        swipe_state.cx, swipe_state.cy = x, y
        swipe_state.t0 = now
        swipe_state.dir = nil
        swipe_state.ready = false
      else
        swipe_state.active = false
        swipe_state.dir = nil
        swipe_state.ready = false
      end
    end
    if raw_mp then return raw_mp(x, y, button, istouch) end
  end

  local raw_mm = love.mousemoved
  function love.mousemoved(x, y, dx, dy, istouch)
    if swipe_state.active then
      update_swipe(x, y)
    end
    if raw_mm then return raw_mm(x, y, dx, dy, istouch) end
  end

  local function cancel_controller_press()
    local c = G and G.CONTROLLER
    if not c then return end
    c.L_cursor_queue = nil
    c.is_cursor_down = false
    if c.dragging and c.dragging.target then
      local dt = c.dragging.target
      if type(dt.stop_drag) == 'function' then pcall(dt.stop_drag, dt) end
      if dt.states and dt.states.drag then dt.states.drag.is = false end
      c.dragging.target = nil
      c.dragging.handled = true
    end
    if c.cursor_down then
      c.cursor_down.target = nil
      c.cursor_down.handled = true
    end
    if c.cursor_up then
      c.cursor_up.target = nil
      c.cursor_up.handled = true
    end
  end

  local raw_mr = love.mousereleased
  function love.mousereleased(x, y, button, istouch)
    if button == 1 and tabletop_pressed_id ~= nil then
      local pid = tabletop_pressed_id
      tabletop_pressed_id = nil
      if pid ~= '__reenter__' then
        for i = 1, #M._tabletop_buttons do
          local btn = M._tabletop_buttons[i]
          if btn.id == pid and btn.enabled and hit_rect(x, y, btn) then
            trigger_tabletop_action(pid)
            break
          end
        end
      end
      return
    end
    if button == 1 and is_tabletop_active() and y >= M.fold.top then
      return
    end
    if button == 1 and swipe_state.active then
      update_swipe(x, y)
      local now = (love.timer and love.timer.getTime()) or 0
      local dir = swipe_state.dir
      local dx = x - swipe_state.sx
      local dy = y - swipe_state.sy
      local ready = swipe_state.ready and math.abs(dy) >= 95 and math.abs(dy) >= math.abs(dx) * 1.5 and (now - swipe_state.t0) <= 0.75
      swipe_state.active = false
      swipe_state.dir = nil
      swipe_state.ready = false
      if ready and dir then
        long_press.active = false
        long_press.triggered = false
        cancel_controller_press()
        if dir == 'play' and G.FUNCS and G.FUNCS.play_cards_from_highlighted then
          M.stats.swipe_play_count = M.stats.swipe_play_count + 1
          M.haptic(0.024)
          G.FUNCS.play_cards_from_highlighted()
        elseif dir == 'discard' and G.FUNCS and G.FUNCS.discard_cards_from_highlighted then
          M.stats.swipe_discard_count = M.stats.swipe_discard_count + 1
          M.haptic(0.024)
          G.FUNCS.discard_cards_from_highlighted()
        end
        return
      end
    end
    if button == 1 and long_press.triggered then
      -- Suppress accidental card click/buy/full-deck after a long-press inspect
      local was_deck = long_press.is_deck
      long_press.active = false
      long_press.triggered = false
      long_press.is_deck = false
      cancel_controller_press()
      if was_deck and G and G.FUNCS and G.FUNCS.atb_close_deck_preview then
        G.FUNCS.atb_close_deck_preview()
      end
      return
    end
    long_press.active = false
    long_press.is_deck = false
    if raw_mr then return raw_mr(x, y, button, istouch) end
  end

  local raw_kp = love.keypressed
  function love.keypressed(key, scancode, isrepeat)
    if key == 'f3' then
      set_perf_hud(not perf_hud_on)
      return
    elseif (key == 'acback' or (IS_ANDROID and key == 'escape')) and not isrepeat then
      handle_back_key()
      return
    end
    if raw_kp then return raw_kp(key, scancode, isrepeat) end
  end

  -- Intercept update for foldable posture polling, long-press inspection & timing telemetry
  local raw_update = love.update
  function love.update(dt)
    local t0 = love.timer.getTime()
    poll_fold_state(t0)
    if M.poll_save_io_result then M.poll_save_io_result(t0) end
    if raw_update then raw_update(dt) end
    if long_press.active and not long_press.triggered and is_mobile_mode() then
      local held = t0 - long_press.start_time
      if held >= 0.28 and M._is_point_on_deck and M._is_point_on_deck(long_press.start_x, long_press.start_y) then
        long_press.triggered = true
        long_press.is_deck = true
        M.stats.long_press_count = M.stats.long_press_count + 1
        cancel_controller_press()
        if G and G.FUNCS and G.FUNCS.atb_open_deck_preview then
          G.FUNCS.atb_open_deck_preview()
        end
        M.haptic(0.010)
      elseif held >= 0.32 then
        local c = G and G.CONTROLLER
        local target = c and ((c.dragging and c.dragging.target) or (c.cursor_down and c.cursor_down.target) or (c.hovering and c.hovering.target) or (c.cursor_hover and c.cursor_hover.target))
        if (not target or getmetatable(target) ~= Card) and M._find_card_at then
          target = M._find_card_at(long_press.start_x, long_press.start_y)
        end
        if target and getmetatable(target) == Card then
          long_press.triggered = true
          long_press.is_deck = false
          M.stats.long_press_count = M.stats.long_press_count + 1
          target.__mob_lp_pinned = true
          ATB_PIN_CARD_TOOLTIP(target)
          M.haptic(0.012)
        else
          long_press.active = false
        end
      end
    end
    local upd_ms = (love.timer.getTime() - t0) * 1000
    M.stats.update_ms = M.stats.update_ms + (upd_ms - M.stats.update_ms) * 0.08
  end
end

-- ---------------------------------------------------------------------------
-- 9. Native love.run() with Same-Frame Tap Ordering Fix & Error Logging
-- ---------------------------------------------------------------------------
do
  local raw_errhand = love.errhand
  if type(raw_errhand) == 'function' then
    function love.errhand(msg)
      local trace = (debug and debug.traceback) and debug.traceback('', 2) or ''
      print('[BALATRO_ERR] ' .. tostring(msg) .. '\n' .. tostring(trace))
      return raw_errhand(msg)
    end
  end
end

function love.run()
  print('[BALATRO_BOOT] load_start')
  local load_t0 = love.timer.getTime()
  if love.load then love.load(love.arg.parseGameArguments(arg), arg) end
  M.stats.load_ms = (love.timer.getTime() - load_t0) * 1000
  local lw, lh = 0, 0
  if love.graphics and love.graphics.getDimensions then
    lw, lh = love.graphics.getDimensions()
  end
  print(string.format('[BALATRO_BOOT] load_done ms=%.1f win=%dx%d', M.stats.load_ms, lw or 0, lh or 0))
  if love.timer then love.timer.step() end

  local dt = 0
  local dt_smooth = 1 / 60
  local run_time = 0
  local last_frame_start = love.timer.getTime()

  -- Expose hook for mobile_bench.lua
  if flags.bench then
    local ok, bench = pcall(require, 'mobile/mobile_bench')
    if ok and bench and type(bench.attach) == 'function' then
      bench.attach(M)
    end
  end

  return function()
    run_time = love.timer.getTime()
    local frame_dt_wall = (run_time - last_frame_start) * 1000
    last_frame_start = run_time
    M.stats.frame_ms = M.stats.frame_ms + (frame_dt_wall - M.stats.frame_ms) * 0.08
    M.stats.fps = (love.timer and love.timer.getFPS()) or 0

    -- Event pump preserving press-before-release ordering for fast same-frame mobile taps
    if love.event then
      love.event.pump()
      local pending_press = nil
      local pending_release = nil
      local touched = false
      for name, a, b, c, d, e, f in love.event.poll() do
        if name == 'quit' then
          if not love.quit or not love.quit() then
            return a or 0
          end
        end
        if name == 'touchpressed' then
          touched = true
          if love.handlers.touchpressed then love.handlers.touchpressed(a, b, c, d, e, f) end
        elseif name == 'mousepressed' then
          pending_press = { a, b, c, d, e, f }
        elseif name == 'mousereleased' and pending_press then
          pending_release = { a, b, c, d, e, f }
        elseif love.handlers[name] then
          love.handlers[name](a, b, c, d, e, f)
        end
      end
      if pending_press then
        love.handlers.mousepressed(pending_press[1], pending_press[2], pending_press[3], touched or pending_press[4])
      end
      if pending_release then
        love.handlers.mousereleased(pending_release[1], pending_release[2], pending_release[3], touched or pending_release[4])
      end
    end

    if love.timer then dt = love.timer.step() end
    dt_smooth = math.min(0.8 * dt_smooth + 0.2 * dt, 0.1)

    if love.update then love.update(dt_smooth) end

    if love.graphics and love.graphics.isActive() then
      if love.draw then love.draw() end
      love.graphics.present()
    end

    if M.on_bench_frame then M.on_bench_frame(dt) end

    run_time = math.min(love.timer.getTime() - run_time, 0.1)
    local cap = flags.fps_cap or (G and G.FPS_CAP) or (IS_MOBILE_ENV and ((G and G.SETTINGS and G.SETTINGS.mobile_fps_cap) or 60) or 500)
    if cap > 0 and run_time < 1.0 / cap then
      love.timer.sleep(1.0 / cap - run_time)
    end
  end
end

_G.BALATRO_MOBILE = M
return M
