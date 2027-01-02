-- Automated Native LÖVE 11.5 + LuaJIT Benchmark & Mobile Interaction Verification Driver
-- Activated ONLY when --bench is passed on CLI. Zero overhead in normal gameplay.

local B = {}

local function json_escape(s)
  return tostring(s)
    :gsub('\\', '\\\\')
    :gsub('"', '\\"')
    :gsub('\n', '\\n')
    :gsub('\r', '\\r')
    :gsub('\t', '\\t')
end

local function to_json(v, indent)
  indent = indent or 0
  local pad = string.rep('  ', indent)
  local pad_in = string.rep('  ', indent + 1)
  local t = type(v)
  if v == nil then return 'null'
  elseif t == 'boolean' then return v and 'true' or 'false'
  elseif t == 'number' then
    if v ~= v or v == math.huge or v == -math.huge then return '0' end
    return string.format('%.4g', v):find('e') and string.format('%.4f', v) or tostring(math.floor(v * 1000 + 0.5) / 1000)
  elseif t == 'string' then return '"' .. json_escape(v) .. '"'
  elseif t == 'table' then
    local is_arr = true
    local n = 0
    for k in pairs(v) do
      n = n + 1
      if type(k) ~= 'number' or k < 1 or math.floor(k) ~= k then is_arr = false; break end
    end
    if n == 0 then return '{}' end
    if is_arr and n == #v then
      local out = {}
      for i = 1, #v do out[i] = to_json(v[i], indent + 1) end
      return '[' .. table.concat(out, ', ') .. ']'
    else
      local keys = {}
      for k in pairs(v) do keys[#keys + 1] = tostring(k) end
      table.sort(keys)
      local out = {}
      for _, k in ipairs(keys) do
        local val = v[k]
        if val == nil then val = v[tonumber(k)] end
        out[#out + 1] = pad_in .. '"' .. json_escape(k) .. '": ' .. to_json(val, indent + 1)
      end
      return '{\n' .. table.concat(out, ',\n') .. '\n' .. pad .. '}'
    end
  end
  return 'null'
end

local function obj_screen_center(obj)
  if not obj then return nil, nil end
  local b = obj.VT or obj.T
  if not b then return nil, nil end
  local denom = (G.TILESCALE or 1) * (G.TILESIZE or 1)
  local ox = (obj.container and obj.container ~= obj and obj.container.T and obj.container.T.x) or 0
  local oy = (obj.container and obj.container ~= obj and obj.container.T and obj.container.T.y) or 0
  return (b.x + b.w * 0.5 + ox) * denom, (b.y + b.h * 0.5 + oy) * denom
end

local function uie_screen_center(uie)
  if not uie then return nil, nil end
  return obj_screen_center(uie)
end

local function fast_tap(x, y, touch)
  -- Simulate real same-frame mobile tap: press + move + release
  if love.mousemoved then love.mousemoved(x, y, 0, 0, touch ~= false) end
  if G and G.CONTROLLER and G.CURSOR and G.CURSOR.T then
    local denom = (G.TILESCALE or 1) * (G.TILESIZE or 1)
    G.CURSOR.T.x = x / denom
    G.CURSOR.T.y = y / denom
    G.CONTROLLER.cursor_position.x = x
    G.CONTROLLER.cursor_position.y = y
    if G.CONTROLLER.get_cursor_collision then pcall(G.CONTROLLER.get_cursor_collision, G.CONTROLLER, G.CURSOR.T) end
    if G.CONTROLLER.update_focus then pcall(G.CONTROLLER.update_focus, G.CONTROLLER) end
    if G.CONTROLLER.set_cursor_hover then pcall(G.CONTROLLER.set_cursor_hover, G.CONTROLLER) end
  end
  love.mousepressed(x, y, 1, touch ~= false)
  love.mousereleased(x, y, 1, touch ~= false)
end

local function summarize_samples(samples, mob)
  if #samples == 0 then return {} end
  local total = 0
  local sorted = {}
  for i = 1, #samples do
    local d = samples[i]
    total = total + d
    sorted[i] = d
  end
  table.sort(sorted)
  local pct = function(p) return sorted[math.max(1, math.min(#sorted, math.floor(#sorted * p + 0.5)))] end
  local st = mob.stats.gfx_stats or love.graphics.getStats()
  local win_w, win_h = love.graphics.getDimensions()
  local cw, ch = G.CANVAS:getDimensions()
  local bw, bh = G.__mob_bg_canvas and G.__mob_bg_canvas:getDimensions() or 0, 0
  if G.__mob_bg_canvas then bw, bh = G.__mob_bg_canvas:getDimensions() end
  return {
    frames = #samples,
    elapsedMs = total,
    avgFps = (#samples / (total / 1000)),
    avgFrameMs = total / #samples,
    p50FrameMs = pct(0.50),
    p95FrameMs = pct(0.95),
    maxFrameMs = sorted[#sorted],
    luaUpdateMs = mob.stats.update_ms,
    luaDrawMs = mob.stats.draw_ms,
    luaTotalMs = mob.stats.update_ms + mob.stats.draw_ms,
    drawCalls = st.drawcalls or 0,
    canvasSwitches = st.canvasswitches or 0,
    shaderSwitches = st.shaderswitches or 0,
    textureMemMB = (st.texturememory or 0) / (1024 * 1024),
    luaGcMB = collectgarbage('count') / 1024,
    winW = win_w,
    winH = win_h,
    canvasW = cw,
    canvasH = ch,
    bgCanvasW = bw,
    bgCanvasH = bh,
    canvasScale = mob.stats.canvas_scale,
    bgScale = mob.stats.bg_scale,
  }
end

local function check_layout_overlaps(label, mob, require_buttons_hidden)
  local _, _, vp_w, vp_h = mob.get_game_viewport()
  local denom = (G.TILESCALE or 1) * (G.TILESIZE or 1)
  local areas = {
    { name = 'hand', obj = G.hand },
    { name = 'jokers', obj = G.jokers },
    { name = 'consumeables', obj = G.consumeables },
    { name = 'deck', obj = G.deck },
  }
  local details = {}
  local all_ok = true
  for i = 1, #areas do
    local a = areas[i]
    local area = a.obj
    local entry = { area = a.name, ok = true }
    if area and area.T then
      entry.h_ratio = area.T.h / (G.CARD_H or 2.751)
      if entry.h_ratio < 1.10 then
        entry.ok = false
        entry.err_h = true
      end
      local ui = area.children and area.children.area_uibox
      local root = ui and ui.UIRoot
      local count_row = root and root.children and root.children[2]
      local max_card_bot = -999
      if area.cards and #area.cards > 0 then
        for j = 1, #area.cards do
          local c = area.cards[j]
          if c and c.VT then
            local cy = c.VT.y + c.VT.h * (0.5 + 0.5 * (c.VT.scale or 1))
            if cy > max_card_bot then max_card_bot = cy end
          end
        end
      end
      if count_row and count_row.T then
        local c_top = count_row.T.y
        local c_bot = count_row.T.y + count_row.T.h
        local ox = (ui.container and ui.container ~= ui and ui.container.T and ui.container.T.x) or 0
        local oy = (ui.container and ui.container ~= ui and ui.container.T and ui.container.T.y) or 0
        local sx_l = (count_row.T.x + ox) * denom
        local sx_r = (count_row.T.x + count_row.T.w + ox) * denom
        local sy_t = (c_top + oy) * denom
        local sy_b = (c_bot + oy) * denom
        entry.countTop = c_top
        entry.maxCardBottom = (max_card_bot > -900) and max_card_bot or nil
        entry.gapWorld = (max_card_bot > -900) and (c_top - max_card_bot) or nil
        entry.screenBounds = { l = sx_l, r = sx_r, t = sy_t, b = sy_b, vpW = vp_w, vpH = vp_h }
        if max_card_bot > -900 and c_top < max_card_bot - 0.02 then
          entry.ok = false
          entry.overlap = true
        end
        if sx_l < -2 or sx_r > vp_w + 2 or sy_t < -2 or sy_b > vp_h + 2 then
          entry.ok = false
          entry.clipped = true
        end
      end
    end
    if not entry.ok then all_ok = false end
    details[a.name] = entry
  end
  local btn_hidden = (G.buttons and G.buttons.states and G.buttons.states.visible == false) or false
  if require_buttons_hidden and not btn_hidden then
    all_ok = false
  end
  return {
    pass = all_ok,
    label = label,
    buttonsHidden = btn_hidden,
    areas = details,
  }
end

local function write_screenshot(dir, name)
  if not dir or dir == '' then return end
  local target_path = dir:gsub('[\\/]+$', '') .. '/' .. name
  love.graphics.captureScreenshot(function(img_data)
    local ok, fdata = pcall(img_data.encode, img_data, 'png')
    if ok and fdata then
      local f = io.open(target_path, 'wb')
      if f then
        f:write(fdata:getString())
        f:close()
        print('[BENCH] saved screenshot: ' .. target_path)
      end
    end
  end)
end

function B.attach(mob)
  pcall(function() io.stdout:setvbuf('no') end)
  local boot_t0 = love.timer.getTime()
  local stage = 'wait_menu'
  local stage_frames = 0
  local stage_t0 = love.timer.getTime()
  local samples = {}
  local last_tick = nil
  local results = {
    engine = 'LOVE ' .. table.concat({ love.getVersion() }, '.') .. ' (native)',
    os = love.system.getOS(),
    jit = jit and { status = { jit.status() }, version = jit.version, arch = jit.arch } or { enabled = false },
    gpu = {},
    scenarios = {},
    interactions = {},
    errors = {},
  }
  if love.graphics.getRendererInfo then
    local name, ver, vendor, device = love.graphics.getRendererInfo()
    results.gpu = { renderer = name, version = ver, vendor = vendor, device = device }
  end
  results.safeInsets = {
    left = mob.stats.safe_left,
    right = mob.stats.safe_right,
    top = mob.stats.safe_top,
    bottom = mob.stats.safe_bottom,
  }

  local function finish()
    local out_path = mob.flags.bench_out
    local json = to_json(results, 0)
    if out_path and out_path ~= '' then
      local f = io.open(out_path, 'wb')
      if f then
        f:write(json)
        f:close()
        print('[BENCH] wrote results to ' .. out_path)
      end
    end
    print('[BENCH_JSON_BEGIN]\n' .. json .. '\n[BENCH_JSON_END]')
    love.event.quit(0)
  end

  local hands_before_play = nil

  local function next_stage(name)
    stage = name
    stage_frames = 0
    stage_t0 = love.timer.getTime()
    samples = {}
    last_tick = nil
    print('[BENCH] -> stage: ' .. name)
  end

  mob.on_bench_frame = function()
    local now = love.timer.getTime()
    local elapsed = now - stage_t0
    if last_tick then
      samples[#samples + 1] = (now - last_tick) * 1000
    end
    last_tick = now
    stage_frames = stage_frames + 1

    local ok, err = pcall(function()
      if stage == 'wait_menu' then
        if G and G.STATE == G.STATES.MENU and G.MAIN_MENU_UI and elapsed >= 0.4 then
          results.loadMs = mob.stats.load_ms or 0
          results.menuReadyMs = (now - boot_t0) * 1000
          next_stage('warmup_title')
        elseif elapsed > 30 then
          results.errors[#results.errors + 1] = 'timeout waiting for menu (state=' .. tostring(G and G.STATE) .. ')'
          finish()
        end

      elseif stage == 'warmup_title' then
        if stage_frames >= 60 and elapsed >= 0.5 then
          next_stage('measure_title')
        end

      elseif stage == 'measure_title' then
        if stage_frames >= 180 and elapsed >= 2.0 then
          results.scenarios.title_1280x720 = summarize_samples(samples, mob)
          -- Switch to simulated 20:9 mobile phone (1600x720) with punch-hole camera cutout
          love.window.updateMode(1600, 720, { resizable = true, vsync = 0, highdpi = true })
          love.resize(love.graphics.getDimensions())
          if G.FUNCS and G.FUNCS.start_run then
            G.FUNCS.start_run(nil, { stake = 1, seed = 'NATBENCH' })
          end
          next_stage('wait_blind_select')
        end

      elseif stage == 'wait_blind_select' then
        if G and G.STATE == G.STATES.BLIND_SELECT and G.blind_select and G.blind_prompt_box
           and G.CONTROLLER and not G.CONTROLLER.locked and elapsed >= 1.5 then
          if not results._bs_shot then
            results._bs_shot = true
            write_screenshot(mob.flags.shot_dir, '11_mobile_blind_select.png')
          elseif elapsed >= 1.85 then
            results._bs_shot = nil
            local ok_sb, err_sb = pcall(G.FUNCS.select_blind, { config = { ref_table = G.P_BLINDS.bl_small } })
            if not ok_sb then
              results.errors[#results.errors + 1] = 'select_blind err: ' .. tostring(err_sb)
            end
            next_stage('wait_hand')
          end
        elseif elapsed > 20 then
          results.errors[#results.errors + 1] = 'timeout waiting for blind_select (state=' .. tostring(G and G.STATE) .. ')'
          finish()
        end

      elseif stage == 'wait_hand' then
        if G and G.STATE == G.STATES.SELECTING_HAND and G.hand and G.hand.cards and #G.hand.cards >= 7 and elapsed >= 1.5 then
          -- Populate sample Jokers & Consumable so 2/5 and 1/2 count-label clearance is actively verified
          if G.jokers and #G.jokers.cards == 0 and type(create_card) == 'function' then
            pcall(function()
              local j1 = create_card('Joker', G.jokers, nil, nil, nil, nil, 'j_joker')
              j1:add_to_deck(); G.jokers:emplace(j1)
              local j2 = create_card('Joker', G.jokers, nil, nil, nil, nil, 'j_greedy_joker')
              j2:add_to_deck(); G.jokers:emplace(j2)
            end)
          end
          if G.consumeables and #G.consumeables.cards == 0 and type(create_card) == 'function' then
            pcall(function()
              local c1 = create_card('Tarot', G.consumeables, nil, nil, nil, nil, 'c_fool')
              c1:add_to_deck(); G.consumeables:emplace(c1)
            end)
          end
          G.SETTINGS.GAMESPEED = 1
          next_stage('measure_mobile_idle')
        elseif elapsed > 20 then
          results.errors[#results.errors + 1] = 'timeout waiting for selecting_hand (state=' .. tostring(G and G.STATE) .. ', cards=' .. tostring(G and G.hand and G.hand.cards and #G.hand.cards) .. ')'
          finish()
        end

      elseif stage == 'measure_mobile_idle' then
        if stage_frames >= 180 and elapsed >= 2.0 then
          results.scenarios.mobile_1600x720_idle = summarize_samples(samples, mob)
          -- Move cursor off cards so idle screenshot is clean
          if love.mousemoved then love.mousemoved(10, 10, 0, 0, false) end
          if G.CONTROLLER and G.CURSOR and G.CURSOR.T then
            local denom = (G.TILESCALE or 1) * (G.TILESIZE or 1)
            G.CURSOR.T.x, G.CURSOR.T.y = 10 / denom, 10 / denom
            G.CONTROLLER.cursor_position.x, G.CONTROLLER.cursor_position.y = 10, 10
          end
          next_stage('shot_mobile_idle')
        end

      elseif stage == 'shot_mobile_idle' then
        if not results._shot and elapsed >= 0.25 then
          results._shot = true
          results.interactions.layout_20_9_no_overlap = check_layout_overlaps('20_9_1600x720', mob, false)
          write_screenshot(mob.flags.shot_dir, '01_mobile_20_9_gameplay.png')
        elseif elapsed >= 0.45 then
          results._shot = nil
          next_stage('test_fast_tap_select')
        end

      elseif stage == 'test_fast_tap_select' then
        if not results._t1 and elapsed >= 0.15 then
          results._t1 = true
          local x1, y1 = obj_screen_center(G.hand.cards[1])
          if x1 then fast_tap(x1, y1, true) end
        elseif not results._t2 and elapsed >= 0.50 then
          results._t2 = true
          local x2, y2 = obj_screen_center(G.hand.cards[2])
          if x2 then fast_tap(x2, y2, true) end
        elseif not results._shot and elapsed >= 0.95 then
          results._shot = true
          local hl = G.hand and G.hand.highlighted and #G.hand.highlighted or 0
          local pinned = (G.__atb_pinned_card ~= nil)
          local hand_name = G.GAME and G.GAME.current_round and G.GAME.current_round.current_hand and G.GAME.current_round.current_hand.handname
          results.interactions.fast_tap_select_and_tooltip = {
            pass = (hl == 2 and pinned),
            highlightedCount = hl,
            tooltipPinned = pinned,
            handName = hand_name,
          }
          write_screenshot(mob.flags.shot_dir, '02_mobile_card_selected_tooltip.png')
        elseif elapsed >= 1.20 then
          results._t1, results._t2, results._shot = nil, nil, nil
          next_stage('test_two_finger_deselect')
        end

      elseif stage == 'test_two_finger_deselect' then
        if not results._t1 and elapsed >= 0.1 then
          results._t1 = true
          love.touchpressed('f1', 500, 300, 0, 0, 1)
          love.touchpressed('f2', 580, 300, 0, 0, 1)
        elseif not results._t2 and elapsed >= 0.25 then
          results._t2 = true
          love.touchreleased('f1', 500, 300, 0, 0, 0)
          love.touchreleased('f2', 580, 300, 0, 0, 0)
        elseif elapsed >= 0.65 then
          results._t1, results._t2 = nil, nil
          local hl = G.hand and G.hand.highlighted and #G.hand.highlighted or 0
          results.interactions.two_finger_deselect = {
            pass = (hl == 0),
            highlightedAfter = hl,
            twoFingerEvents = mob.stats.two_finger_count,
          }
          next_stage('test_hud_tags_layout')
        end

      elseif stage == 'test_hud_tags_layout' then
        if not results._t1 and elapsed >= 0.05 then
          results._t1 = true
          if type(add_tag) == 'function' and Tag ~= nil then
            add_tag(Tag('tag_double'))
            add_tag(Tag('tag_investment'))
          end
        elseif not results._shot and elapsed >= 0.35 then
          results._shot = true
          local _, _, vp_w, vp_h = mob.get_game_viewport()
          local denom = (G.TILESCALE or 1) * (G.TILESIZE or 1)
          local deck_r = (G.deck and G.deck.T) and (G.deck.T.x + G.deck.T.w) or 0
          local function check_tag_box(ui)
            if not ui or not ui.T then return { ok = false, reason = 'missing' } end
            local ox = (ui.container and ui.container ~= ui and ui.container.T and ui.container.T.x) or 0
            local oy = (ui.container and ui.container ~= ui and ui.container.T and ui.container.T.y) or 0
            local tx = ui.T.x
            local tw = ui.T.w
            local sl = (tx + ox) * denom
            local sr = (tx + tw + ox) * denom
            local st = (ui.T.y + oy) * denom
            local sb = (ui.T.y + ui.T.h + oy) * denom
            local clear_deck = tx >= deck_r + 0.05
            local in_bounds = sl >= -2 and sr <= vp_w + 2 and st >= -2 and sb <= vp_h + 2
            return {
              ok = clear_deck and in_bounds,
              clearDeck = clear_deck,
              inBounds = in_bounds,
              gapFromDeck = tx - deck_r,
              screenBounds = { l = sl, r = sr, t = st, b = sb, vpW = vp_w, vpH = vp_h },
            }
          end
          results._tag1 = G.HUD_tags and check_tag_box(G.HUD_tags[1]) or { ok = false, reason = 'no_tag1' }
          results._tag2 = G.HUD_tags and check_tag_box(G.HUD_tags[2]) or { ok = false, reason = 'no_tag2' }
          write_screenshot(mob.flags.shot_dir, '07_mobile_20_9_tags.png')
        elseif not results._t2 and elapsed >= 0.55 then
          results._t2 = true
          if G.GAME and G.GAME.tags and G.GAME.tags[1] then
            G.GAME.tags[1]:remove()
          end
        elseif elapsed >= 0.85 then
          local _, _, vp_w, vp_h = mob.get_game_viewport()
          local denom = (G.TILESCALE or 1) * (G.TILESIZE or 1)
          local deck_r = (G.deck and G.deck.T) and (G.deck.T.x + G.deck.T.w) or 0
          local promoted = G.HUD_tags and G.HUD_tags[1]
          local p_ok = false
          local p_gap = nil
          local p_bounds = nil
          if promoted and promoted.T then
            local ox = (promoted.container and promoted.container ~= promoted and promoted.container.T and promoted.container.T.x) or 0
            local oy = (promoted.container and promoted.container ~= promoted and promoted.container.T and promoted.container.T.y) or 0
            local sl = (promoted.T.x + ox) * denom
            local sr = (promoted.T.x + promoted.T.w + ox) * denom
            local st = (promoted.T.y + oy) * denom
            local sb = (promoted.T.y + promoted.T.h + oy) * denom
            p_gap = promoted.T.x - deck_r
            p_bounds = { l = sl, r = sr, t = st, b = sb, vpW = vp_w, vpH = vp_h }
            p_ok = (promoted.T.x >= deck_r + 0.05) and (sl >= -2 and sr <= vp_w + 2 and st >= -2 and sb <= vp_h + 2)
          end
          results.interactions.hud_tags_no_deck_overlap = {
            pass = (results._tag1 and results._tag1.ok) and (results._tag2 and results._tag2.ok) and p_ok,
            tag1 = results._tag1,
            tag2 = results._tag2,
            promotedAfterRemove = { ok = p_ok, gapFromDeck = p_gap, screenBounds = p_bounds },
          }
          -- Clean up remaining test tag
          if G.GAME and G.GAME.tags then
            for i = #G.GAME.tags, 1, -1 do
              if G.GAME.tags[i] then pcall(G.GAME.tags[i].remove, G.GAME.tags[i]) end
            end
          end
          results._t1, results._t2, results._shot, results._tag1, results._tag2 = nil, nil, nil, nil, nil
          next_stage('test_joker_tooltip_and_blank_deselect')
        end

      elseif stage == 'test_joker_tooltip_and_blank_deselect' then
        if not results._jk_init then
          results._jk_init = true
          results._jk_added = {}
          if G.jokers and type(create_card) == 'function' then
            pcall(function()
              for _, key in ipairs({ 'j_lusty_joker', 'j_wrathful_joker' }) do
                local jc = create_card('Joker', G.jokers, nil, nil, nil, nil, key)
                jc:add_to_deck(); G.jokers:emplace(jc)
                results._jk_added[#results._jk_added + 1] = jc
              end
            end)
          end
        elseif not results._jk_click and elapsed >= 0.35 then
          results._jk_click = true
          local all_bm = true
          local dirs = {}
          if G.jokers and G.jokers.cards then
            for i = 1, #G.jokers.cards do
              local cfg = G.jokers.cards[i]:align_h_popup()
              dirs[#dirs + 1] = cfg and cfg.type or 'nil'
              if not cfg or cfg.type ~= 'bm' then all_bm = false end
            end
            local right_j = G.jokers.cards[#G.jokers.cards]
            local jx, jy = obj_screen_center(right_j)
            if jx then fast_tap(jx, jy, true) end
            results._jk_all_bm = all_bm
            results._jk_dirs = dirs
          end
        elseif not results._jk_shot and elapsed >= 0.85 then
          results._jk_shot = true
          local hl = G.jokers and G.jokers.highlighted and #G.jokers.highlighted or 0
          local pinned = (G.__atb_pinned_card ~= nil)
          local pdir = (G.__atb_pinned_card and G.__atb_pinned_card.align_h_popup) and G.__atb_pinned_card:align_h_popup().type or 'nil'
          results._jk_hl_before = hl
          results._jk_pinned_before = pinned
          results._jk_popup_dir = pdir
          write_screenshot(mob.flags.shot_dir, '14_mobile_joker_tooltip_below.png')
        elseif not results._jk_blank and elapsed >= 1.05 then
          results._jk_blank = true
          -- Tap empty green felt well away from Jokers, hand, and deck
          fast_tap(750, 330, true)
        elseif elapsed >= 1.45 then
          local hl_after = G.jokers and G.jokers.highlighted and #G.jokers.highlighted or 0
          local pinned_after = (G.__atb_pinned_card ~= nil)
          results.interactions.joker_tooltip_below_and_blank_deselect = {
            pass = (results._jk_all_bm == true and results._jk_hl_before == 1 and results._jk_pinned_before == true and results._jk_popup_dir == 'bm' and hl_after == 0 and pinned_after == false),
            allBelow = results._jk_all_bm,
            dirs = results._jk_dirs,
            hlBefore = results._jk_hl_before,
            pinnedBefore = results._jk_pinned_before,
            popupDir = results._jk_popup_dir,
            hlAfter = hl_after,
            pinnedAfter = pinned_after,
          }
          if results._jk_added and G.jokers then
            for i = #results._jk_added, 1, -1 do
              local jc = results._jk_added[i]
              if jc and not jc.REMOVED then
                pcall(jc.remove_from_deck, jc)
                pcall(jc.remove, jc)
              end
            end
          end
          results._jk_init, results._jk_added, results._jk_click, results._jk_shot, results._jk_blank = nil, nil, nil, nil, nil
          results._jk_all_bm, results._jk_dirs, results._jk_hl_before, results._jk_pinned_before, results._jk_popup_dir = nil, nil, nil, nil, nil
          next_stage('test_long_press_inspect')
        end

      elseif stage == 'test_long_press_inspect' then
        if not results._t1 and elapsed >= 0.10 then
          results._t1 = true
          local x3, y3 = obj_screen_center(G.hand.cards[3])
          results._lpX, results._lpY = x3, y3
          if x3 then
            local denom = (G.TILESCALE or 1) * (G.TILESIZE or 1)
            if love.mouse and love.mouse.setPosition then pcall(love.mouse.setPosition, x3, y3) end
            G.CURSOR.T.x, G.CURSOR.T.y = x3 / denom, y3 / denom
            G.CONTROLLER.cursor_position.x, G.CONTROLLER.cursor_position.y = x3, y3
            pcall(G.CONTROLLER.get_cursor_collision, G.CONTROLLER, G.CURSOR.T)
            pcall(G.CONTROLLER.update_focus, G.CONTROLLER)
            pcall(G.CONTROLLER.set_cursor_hover, G.CONTROLLER)
            love.mousepressed(x3, y3, 1, true)
          end
        elseif not results._t2 and elapsed >= 0.55 then
          results._t2 = true
          if results._lpX then love.mousereleased(results._lpX, results._lpY, 1, true) end
        elseif elapsed >= 0.85 then
          local hl = G.hand and G.hand.highlighted and #G.hand.highlighted or 0
          local pinned = (G.__atb_pinned_card ~= nil)
          results.interactions.long_press_inspect_no_select = {
            pass = (mob.stats.long_press_count >= 1 and pinned and hl == 0),
            longPressEvents = mob.stats.long_press_count,
            tooltipPinned = pinned,
            highlightedCount = hl,
          }
          results._t1, results._t2, results._lpX, results._lpY = nil, nil, nil, nil
          next_stage('test_deck_preview_and_modal')
        end

      elseif stage == 'test_deck_preview_and_modal' then
        if not results._t1 and elapsed >= 0.15 then
          results._t1 = true
          local dx, dy = obj_screen_center(G.deck)
          results._dkX, results._dkY = dx, dy
          if dx then
            local denom = (G.TILESCALE or 1) * (G.TILESIZE or 1)
            if love.mouse and love.mouse.setPosition then pcall(love.mouse.setPosition, dx, dy) end
            G.CURSOR.T.x, G.CURSOR.T.y = dx / denom, dy / denom
            G.CONTROLLER.cursor_position.x, G.CONTROLLER.cursor_position.y = dx, dy
            pcall(G.CONTROLLER.get_cursor_collision, G.CONTROLLER, G.CURSOR.T)
            pcall(G.CONTROLLER.update_focus, G.CONTROLLER)
            pcall(G.CONTROLLER.set_cursor_hover, G.CONTROLLER)
            love.mousepressed(dx, dy, 1, true)
          end
        elseif not results._shot1 and elapsed >= 0.70 then
          results._shot1 = true
          results.interactions.deck_long_press_preview = { pass = (G.deck_preview ~= nil) }
          write_screenshot(mob.flags.shot_dir, '03_mobile_deck_preview.png')
        elseif not results._t1_rel and elapsed >= 0.90 then
          results._t1_rel = true
          if results._dkX then love.mousereleased(results._dkX, results._dkY, 1, true) end
        elseif not results._t2 and elapsed >= 1.25 then
          results._t2 = true
          results.interactions.deck_long_press_release_close = { pass = (G.deck_preview == nil and G.OVERLAY_MENU == nil) }
          if results._dkX then fast_tap(results._dkX, results._dkY, true) end
        elseif not results._shot2 and elapsed >= 1.95 then
          results._shot2 = true
          results.interactions.deck_single_tap_full_modal = { pass = (G.VIEWING_DECK == true and G.OVERLAY_MENU ~= nil) }
          write_screenshot(mob.flags.shot_dir, '04_mobile_full_deck_modal.png')
        elseif not results._t3 and elapsed >= 2.20 then
          results._t3 = true
          fast_tap(30, 30, true)
        elseif elapsed >= 2.75 then
          results._t1, results._t1_rel, results._t2, results._t3, results._shot1, results._shot2, results._dkX, results._dkY = nil, nil, nil, nil, nil, nil, nil, nil
          results.interactions.deck_backdrop_close = { pass = (G.OVERLAY_MENU == nil) }
          next_stage('test_play_hand')
        end

      elseif stage == 'test_play_hand' then
        if not results._t1 and elapsed >= 0.15 then
          results._t1 = true
          hands_before_play = G.GAME.current_round.hands_left
          local x1, y1 = obj_screen_center(G.hand.cards[1])
          if x1 then fast_tap(x1, y1, true) end
        elseif not results._t2 and elapsed >= 0.50 then
          results._t2 = true
          local pb = G.buttons and G.buttons.get_UIE_by_ID and G.buttons:get_UIE_by_ID('play_button')
          local px, py = uie_screen_center(pb)
          if px then fast_tap(px, py, true) end
        elseif (elapsed >= 4.2 and G.STATE == G.STATES.SELECTING_HAND) or elapsed >= 8.0 then
          results._t1, results._t2 = nil, nil
          local after = G.GAME.current_round.hands_left
          results.interactions.play_hand_scoring = {
            pass = (hands_before_play ~= nil and after < hands_before_play),
            handsBefore = hands_before_play,
            handsAfter = after,
          }
          next_stage('test_settings_mobile_tab')
        end

      elseif stage == 'test_settings_mobile_tab' then
        if not results._t1 and elapsed >= 0.15 then
          results._t1 = true
          if G.FUNCS and G.FUNCS.settings then
            G.FUNCS.settings()
          end
        elseif not results._t2 and elapsed >= 0.55 then
          results._t2 = true
          local tab_btn = G.OVERLAY_MENU and G.OVERLAY_MENU.get_UIE_by_ID and (G.OVERLAY_MENU:get_UIE_by_ID('tab_but_移动') or G.OVERLAY_MENU:get_UIE_by_ID('tab_but_Mobile'))
          if tab_btn and G.FUNCS and G.FUNCS.change_tab then
            G.FUNCS.change_tab(tab_btn)
          end
        elseif not results._shot and elapsed >= 1.10 then
          results._shot = true
          local opened = (G.OVERLAY_MENU ~= nil)
          -- Verify render cap cycle callback
          local prev_cap = G.SETTINGS.mobile_render_cap
          if G.FUNCS and G.FUNCS.mob_change_render_cap then
            G.FUNCS.mob_change_render_cap({ to_key = 1 })
          end
          local changed_to_720 = (G.SETTINGS.mobile_render_cap == 720)
          -- Restore back to 0 (or previous) for clean screenshots
          if G.FUNCS and G.FUNCS.mob_change_render_cap then
            local key = (prev_cap == 720 and 1) or (prev_cap == 960 and 2) or 3
            G.FUNCS.mob_change_render_cap({ to_key = key })
          end
          results.interactions.mobile_settings_tab = {
            pass = (opened and changed_to_720),
            overlayOpen = opened,
            renderCapChangedTo720 = changed_to_720,
          }
          write_screenshot(mob.flags.shot_dir, '07_mobile_settings_tab.png')
        elseif not results._t3 and elapsed >= 1.40 then
          results._t3 = true
          if G.FUNCS and G.FUNCS.exit_overlay_menu then
            G.FUNCS.exit_overlay_menu()
          end
        elseif elapsed >= 1.80 then
          results._t1, results._t2, results._t3, results._shot = nil, nil, nil, nil
          next_stage('test_sell_guard')
        end

      elseif stage == 'test_sell_guard' then
        if elapsed >= 0.2 then
          local blocks_before = mob.stats.sell_guard_blocks or 0
          local dummy_called = false
          local dummy_card = { sell_card = function() dummy_called = true end }
          G.FUNCS.sell_card({ config = { ref_table = dummy_card } })
          local blocks_after = mob.stats.sell_guard_blocks or 0
          results.interactions.sell_guard_first_tap_block = {
            pass = (blocks_after == blocks_before + 1 and not dummy_called),
            blockedCount = blocks_after,
            soldOnFirstTap = dummy_called,
          }
          -- Regression test for engine/controller.lua:322 nil target crash
          local ok_ctrl, err_ctrl = pcall(function()
            G.CONTROLLER.cursor_down.target = nil
            G.CONTROLLER.cursor_down.handled = false
            G.CONTROLLER:update(0.016)
          end)
          results.interactions.controller_nil_target_guard = {
            pass = (ok_ctrl == true and G.CONTROLLER.cursor_down.handled == true),
            error = (not ok_ctrl) and tostring(err_ctrl) or nil,
          }
          next_stage('test_swipe_discard')
        end

      elseif stage == 'test_swipe_discard' then
        if not results._t1 and elapsed >= 0.15 then
          results._t1 = true
          results._discards_before = G.GAME.current_round.discards_left
          local x1, y1 = obj_screen_center(G.hand.cards[1])
          if x1 then fast_tap(x1, y1, true) end
        elseif not results._t2 and elapsed >= 0.55 then
          results._t2 = true
          love.mousepressed(800, 460, 1, true)
          love.mousemoved(800, 610, 0, 150, true)
        elseif not results._shot and elapsed >= 0.75 then
          results._shot = true
          write_screenshot(mob.flags.shot_dir, '08_mobile_swipe_discard_pill.png')
        elseif not results._t3 and elapsed >= 1.00 then
          results._t3 = true
          love.mousereleased(800, 610, 1, true)
        elseif (elapsed >= 3.2 and G.STATE == G.STATES.SELECTING_HAND and G.hand and #G.hand.cards >= 7) or elapsed >= 6.0 then
          local after = G.GAME.current_round.discards_left
          results.interactions.swipe_down_discard = {
            pass = (results._discards_before ~= nil and after < results._discards_before and mob.stats.swipe_discard_count >= 1),
            discardsBefore = results._discards_before,
            discardsAfter = after,
            swipeDiscardEvents = mob.stats.swipe_discard_count,
          }
          results._t1, results._t2, results._t3, results._shot, results._discards_before = nil, nil, nil, nil, nil
          next_stage('test_swipe_play')
        end

      elseif stage == 'test_swipe_play' then
        if not results._t1 and elapsed >= 0.15 then
          results._t1 = true
          results._hands_before = G.GAME.current_round.hands_left
          local x1, y1 = obj_screen_center(G.hand.cards[1])
          if x1 then fast_tap(x1, y1, true) end
        elseif not results._t2 and elapsed >= 0.55 then
          results._t2 = true
          love.mousepressed(800, 560, 1, true)
          love.mousemoved(800, 400, 0, -160, true)
        elseif not results._shot and elapsed >= 0.75 then
          results._shot = true
          write_screenshot(mob.flags.shot_dir, '09_mobile_swipe_play_pill.png')
        elseif not results._t3 and elapsed >= 1.00 then
          results._t3 = true
          love.mousereleased(800, 400, 1, true)
        elseif (elapsed >= 4.2 and G.STATE == G.STATES.SELECTING_HAND) or elapsed >= 8.0 then
          local after = G.GAME.current_round.hands_left
          results.interactions.swipe_up_play = {
            pass = (results._hands_before ~= nil and after < results._hands_before and mob.stats.swipe_play_count >= 1),
            handsBefore = results._hands_before,
            handsAfter = after,
            swipePlayEvents = mob.stats.swipe_play_count,
          }
          results._t1, results._t2, results._t3, results._shot, results._hands_before = nil, nil, nil, nil, nil
          G.SETTINGS.GRAPHICS.crt = 0
          G.SETTINGS.GRAPHICS.bloom = 1
          next_stage('warmup_crt_off')
        end

      elseif stage == 'warmup_crt_off' then
        if stage_frames >= 45 and elapsed >= 0.5 then
          next_stage('measure_crt_off')
        end

      elseif stage == 'measure_crt_off' then
        if stage_frames >= 180 and elapsed >= 1.5 then
          results.scenarios.mobile_1600x720_crt_off = summarize_samples(samples, mob)
          G.SETTINGS.GRAPHICS.crt = 70
          love.window.updateMode(1000, 1120, { resizable = true, vsync = 0, highdpi = true })
          love.resize(love.graphics.getDimensions())
          next_stage('warmup_foldable')
        end

      elseif stage == 'warmup_foldable' then
        if stage_frames >= 60 and elapsed >= 0.8 then
          next_stage('measure_foldable')
        end

      elseif stage == 'measure_foldable' then
        if not results._shot and stage_frames >= 120 and elapsed >= 1.5 then
          results._shot = true
          results.scenarios.foldable_square_1000x1120 = summarize_samples(samples, mob)
          results.interactions.layout_foldable_square_bounds = check_layout_overlaps('foldable_square_1000x1120', mob, false)
          write_screenshot(mob.flags.shot_dir, '05_foldable_square_gameplay.png')
        elseif results._shot and elapsed >= 1.85 then
          results._shot = nil
          -- Enter simulated Huawei Mate X5 Tabletop Hover Mode (HALF_OPENED + HORIZONTAL hinge at y=540..580)
          mob.set_fold_state({
            posture = 'HALF_OPENED',
            orientation = 'HORIZONTAL',
            left = 0, top = 540, right = 1000, bottom = 580,
            separating = true, is_foldable = true, dismissed = false,
          })
          next_stage('test_foldable_tabletop_enter')
        end

      elseif stage == 'test_foldable_tabletop_enter' then
        if not results._t1 and elapsed >= 0.45 then
          results._t1 = true
          local x1, y1 = obj_screen_center(G.hand.cards[1])
          if x1 then fast_tap(x1, y1, true) end
        elseif not results._shot and elapsed >= 0.85 then
          results._shot = true
          local hl = G.hand and G.hand.highlighted and #G.hand.highlighted or 0
          local ch = G.CANVAS and G.CANVAS:getHeight() or 0
          results.interactions.foldable_tabletop_enter = {
            pass = (mob.is_tabletop_active() == true and ch == 540 and hl >= 1),
            tabletopActive = mob.is_tabletop_active(),
            canvasH = ch,
            highlightedCount = hl,
          }
          results.interactions.layout_tabletop_clean = check_layout_overlaps('foldable_tabletop_1000x540', mob, true)
          write_screenshot(mob.flags.shot_dir, '10_foldable_tabletop_hover.png')
        elseif results._shot and elapsed >= 1.15 then
          results._t1, results._shot = nil, nil
          next_stage('test_foldable_tabletop_deck_play')
        end

      elseif stage == 'test_foldable_tabletop_deck_play' then
        if not results._t1 and elapsed >= 0.15 then
          results._t1 = true
          results._tt_hands_before = G.GAME.current_round.hands_left
          for i = 1, #(mob._tabletop_buttons or {}) do
            local btn = mob._tabletop_buttons[i]
            if btn.id == 'play' then
              fast_tap(btn.x + btn.w * 0.5, btn.y + btn.h * 0.5, true)
              break
            end
          end
        elseif (elapsed >= 3.8 and G.STATE == G.STATES.SELECTING_HAND) or elapsed >= 7.0 then
          local after = G.GAME.current_round.hands_left
          results.interactions.foldable_tabletop_deck_play = {
            pass = (results._tt_hands_before ~= nil and after < results._tt_hands_before),
            handsBefore = results._tt_hands_before,
            handsAfter = after,
          }
          results._t1, results._tt_hands_before = nil, nil
          next_stage('test_foldable_tabletop_exit')
        end

      elseif stage == 'test_foldable_tabletop_exit' then
        if not results._t1 and elapsed >= 0.15 then
          results._t1 = true
          for i = 1, #(mob._tabletop_buttons or {}) do
            local btn = mob._tabletop_buttons[i]
            if btn.id == 'fullscreen' then
              fast_tap(btn.x + btn.w * 0.5, btn.y + btn.h * 0.5, true)
              break
            end
          end
        elseif elapsed >= 0.55 then
          local ch = G.CANVAS and G.CANVAS:getHeight() or 0
          results.interactions.foldable_tabletop_exit_fullscreen = {
            pass = (mob.is_tabletop_active() == false and ch == 1120),
            tabletopActive = mob.is_tabletop_active(),
            canvasH = ch,
          }
          results._t1 = nil
          mob.set_fold_state({ posture = 'NORMAL', orientation = 'NONE', top = 0, bottom = 0, dismissed = false })
          if G and G.SETTINGS then G.SETTINGS.mobile_render_cap = 960 end
          love.window.updateMode(2532, 1170, { resizable = true, vsync = 0, highdpi = true })
          love.resize(love.graphics.getDimensions())
          next_stage('warmup_mobile_3x')
        end

      elseif stage == 'warmup_mobile_3x' then
        if stage_frames >= 60 and elapsed >= 0.6 then
          next_stage('measure_mobile_3x')
        end

      elseif stage == 'measure_mobile_3x' then
        if not results._shot and stage_frames >= 120 and elapsed >= 1.5 then
          results._shot = true
          results.scenarios.mobile_2532x1170_cap960 = summarize_samples(samples, mob)
          write_screenshot(mob.flags.shot_dir, '06_mobile_3x_cap960.png')
        elseif results._shot and elapsed >= 1.85 then
          results._shot = nil
          if G and G.SETTINGS then G.SETTINGS.mobile_render_cap = 0 end
          love.window.updateMode(1600, 720, { resizable = true, vsync = 0, highdpi = true })
          love.resize(love.graphics.getDimensions())
          next_stage('verify_resize_back')
        end

      elseif stage == 'verify_resize_back' then
        if elapsed >= 0.4 then
          local w, h = love.graphics.getDimensions()
          results.interactions.foldable_resize_roundtrip = {
            pass = (w > h and G.ROOM ~= nil and G.ROOM.T.w > 0),
            restoredW = w,
            restoredH = h,
          }
          -- Verify Joker / Consumable highlight button placement & non-clipping
          if G.jokers and G.jokers.cards[1] then
            pcall(G.jokers.cards[1].highlight, G.jokers.cards[1], true)
          end
          if G.consumeables and G.consumeables.cards[1] then
            pcall(G.consumeables.cards[1].highlight, G.consumeables.cards[1], true)
          end
          next_stage('test_shop_screen')
        end

      elseif stage == 'test_shop_screen' then
        if not results._shop_init then
          results._shop_init = true
          G.SETTINGS.GAMESPEED = 4
          if G.GAME then G.GAME.dollars = 50 end
          if G.jokers and G.jokers.unhighlight_all then G.jokers:unhighlight_all() end
          if G.consumeables and G.consumeables.unhighlight_all then G.consumeables:unhighlight_all() end
          if G.hand and G.hand.cards then
            G.hand:unhighlight_all()
            while #G.hand.cards > 0 do
              local c = G.hand:remove_card(G.hand.cards[1])
              if c and G.deck then G.deck:emplace(c) end
            end
          end
          if G.buttons then pcall(G.buttons.remove, G.buttons); G.buttons = nil end
          G.STATE = G.STATES.SHOP
          G.STATE_COMPLETE = false
        elseif not results._shop_hl and elapsed >= 1.8 and G.shop and G.shop_jokers and G.shop_jokers.cards and #G.shop_jokers.cards >= 1 then
          results._shop_hl = true
          pcall(G.shop_jokers.cards[1].highlight, G.shop_jokers.cards[1], true)
        elseif not results._shop_shot and elapsed >= 2.2 then
          results._shop_shot = true
          local jcnt = (G.shop_jokers and G.shop_jokers.cards and #G.shop_jokers.cards) or 0
          local bcnt = (G.shop_booster and G.shop_booster.cards and #G.shop_booster.cards) or 0
          results.interactions.shop_layout_check = {
            pass = (G.shop ~= nil and jcnt >= 2 and bcnt >= 1),
            shopJokers = jcnt,
            shopBoosters = bcnt,
            handBaselineY = G.hand and G.hand.T and G.hand.T.y or 0,
            shopOffsetY = G.shop and G.shop.alignment and G.shop.alignment.offset and G.shop.alignment.offset.y or 0,
          }
          write_screenshot(mob.flags.shot_dir, '12_mobile_shop.png')
        elseif elapsed >= 2.6 or elapsed > 8.0 then
          results._shop_init, results._shop_hl, results._shop_shot = nil, nil, nil
          next_stage('test_booster_pack_screen')
        end

      elseif stage == 'test_booster_pack_screen' then
        if not results._pk_init then
          results._pk_init = true
          if G.shop_booster and G.shop_booster.cards and G.shop_booster.cards[1] then
            local ok_pk, err_pk = pcall(G.shop_booster.cards[1].open, G.shop_booster.cards[1])
            if not ok_pk then
              results.interactions.booster_pack_layout_check = { pass = false, error = tostring(err_pk) }
              next_stage('done')
              finish()
              return
            end
          else
            results.interactions.booster_pack_layout_check = { pass = false, error = 'no booster in shop' }
            next_stage('done')
            finish()
            return
          end
        elseif not results._pk_hl and elapsed >= 2.6 and G.pack_cards and G.pack_cards.cards and #G.pack_cards.cards >= 1 then
          results._pk_hl = true
          pcall(G.pack_cards.cards[1].highlight, G.pack_cards.cards[1], true)
        elseif not results._pk_shot and elapsed >= 3.0 and G.pack_cards and G.pack_cards.cards and #G.pack_cards.cards >= 1 then
          results._pk_shot = true
          results.interactions.booster_pack_layout_check = {
            pass = true,
            packCards = #G.pack_cards.cards,
            state = G.STATE,
          }
          write_screenshot(mob.flags.shot_dir, '13_mobile_booster_pack.png')
        elseif (results._pk_shot and elapsed >= 3.4) or elapsed >= 7.0 then
          if not results._pk_shot then
            results.interactions.booster_pack_layout_check = {
              pass = (G.pack_cards ~= nil and G.pack_cards.cards and #G.pack_cards.cards >= 1) or false,
              packCards = (G.pack_cards and G.pack_cards.cards and #G.pack_cards.cards) or 0,
              state = G.STATE,
            }
          end
          results._pk_init, results._pk_hl, results._pk_shot = nil, nil, nil
          next_stage('test_save_transfer_roundtrip')
        end

      elseif stage == 'test_save_transfer_roundtrip' then
        if not results._st_done then
          results._st_done = true
          local had_p2 = love.filesystem.getInfo('2/profile.jkr') ~= nil
          local p2_backup = had_p2 and love.filesystem.read('2/profile.jkr') or nil
          if G.FUNCS and G.FUNCS.mob_open_save_transfer then
            G.FUNCS.mob_open_save_transfer({})
          end
          local modal_open = (G.OVERLAY_MENU ~= nil)
          local json_str = mob.export_profile_json and mob.export_profile_json(1) or nil
          local export_ok = (type(json_str) == 'string' and json_str:sub(1, 1) == '{' and json_str:find('balatro_profile_v1', 1, true) ~= nil)
          local imp_ok, imp_msg = false, 'missing fn'
          local prev_tut = G.SETTINGS and G.SETTINGS.tutorial_complete
          if G.SETTINGS then G.SETTINGS.tutorial_complete = false end
          if export_ok and mob.import_profile_json then
            imp_ok, imp_msg = mob.import_profile_json(2, json_str)
          end
          local tut_cleared = (G.SETTINGS and G.SETTINGS.tutorial_complete == true) or false
          if G.SETTINGS then G.SETTINGS.tutorial_complete = prev_tut or true end
          local p2_exists = love.filesystem.getInfo('2/profile.jkr') ~= nil
          local bad_ok = true
          if mob.import_profile_json then
            bad_ok = mob.import_profile_json(3, '{"bad":true}')
          end
          -- Clean up temp test slot 2 if it did not exist prior
          if had_p2 and p2_backup then
            love.filesystem.write('2/profile.jkr', p2_backup)
          elseif not had_p2 then
            pcall(love.filesystem.remove, '2/profile.jkr')
            pcall(love.filesystem.remove, '2/meta.jkr')
            pcall(love.filesystem.remove, '2/save.jkr')
            pcall(love.filesystem.remove, '2/unlock_notify.jkr')
          end
          if G.FUNCS and G.FUNCS.exit_overlay_menu then pcall(G.FUNCS.exit_overlay_menu) end
          results.interactions.save_transfer_roundtrip = {
            pass = (modal_open and export_ok and imp_ok and tut_cleared and p2_exists and (not bad_ok)),
            modalOpen = modal_open,
            exportOk = export_ok,
            importOk = imp_ok,
            tutorialCleared = tut_cleared,
            importMsg = imp_msg,
            p2Written = p2_exists,
            badRejected = (not bad_ok),
          }
          next_stage('done')
          finish()
        end
      end
    end)

    if not ok then
      results.errors[#results.errors + 1] = stage .. ': ' .. tostring(err)
      print('[BENCH ERROR] ' .. stage .. ': ' .. tostring(err))
      finish()
    end
  end
end

return B
