-- Runtime adjustments applied after the original game scripts are loaded but before love.load runs.

-- nuGC() spins on collectgarbage('step') for a time budget; fengari has no incremental GC, so it is pure waste.
nuGC = function() end

-- Belt-and-braces for the pairs() ordering fix in love.lua: the UI layout is the one place where
-- sibling order must match the definition order exactly (pack card areas were laid out off-screen,
-- which disabled the booster-pack skip button). Walk the node list by index.
-- NOTE: this must NOT be ipairs() - UI definition arrays routinely carry mid-array nil holes
-- (e.g. `G.F_DISCORD and {...} or nil` entries), and ipairs stops at the first hole, dropping
-- every sibling after it: the main-menu language button ({nil, language}) and the options-menu
-- Stats/Customize/Credits buttons all vanished that way. LuaJIT pairs() visits array slots in
-- index order and skips holes, so mirror exactly that.
do
  local raw_spch = UIBox.set_parent_child
  UIBox.set_parent_child = function(self, node, parent)
    local UIE = UIElement(parent, self, node.n, node.config)

    --set the group of the element
    if parent and parent.config and parent.config.group then if UIE.config then UIE.config.group = parent.config.group else UIE.config = {group = parent.config.group} end end

    --set the button for the element
    if parent and parent.config and parent.config.button then if UIE.config then UIE.config.button_UIE = parent else UIE.config = {button_UIE = parent} end end
    if parent and parent.config and parent.config.button_UIE then if UIE.config then UIE.config.button_UIE = parent.config.button_UIE else UIE.config = {button = parent.config.button} end end

    if node.n and node.n == G.UIT.O and UIE.config.button then
      UIE.config.object.states.click.can = false
    end

    --current node is a container
    if (node.n and node.n == G.UIT.C or node.n == G.UIT.R or node.n == G.UIT.ROOT) and node.nodes then
      for k = 1, #node.nodes do
        local v = node.nodes[k]
        if v then self:set_parent_child(v, UIE) end
      end
    end

    if not parent then
      self.UIRoot = UIE
      self.UIRoot.parent = self
    else
      table.insert(parent.children, UIE)
    end
    if node.config and node.config.mid then
      self.Mid = UIE
    end
  end
end

-- Platform flags: a browser has no window modes, quit button or external store links worth showing.
G.F_QUIT_BUTTON = false
G.F_VIDEO_SETTINGS = false
G.F_DISCORD = false
G.F_ENABLE_PERF_OVERLAY = false
G.F_VERBOSE = false
G.F_CRASH_REPORTS = false
G.F_HTTP_SCORES = false
-- Save frequently so mobile OS background kills do not lose progress (SQLite / localStorage writes are fast).
G.F_SAVE_TIMER = 5

-- Mobile ergonomics: forgiving tap tolerance, larger hitbox, clearer highlight lift,
-- and optional built-in 1.5x card description scaling.
if ATB_IS_MOBILE and ATB_IS_MOBILE() then
  G.MIN_CLICK_DIST = 1.8
  G.COLLISION_BUFFER = 0.14
  G.HIGHLIGHT_H = 0.28 * G.CARD_H
  G.F_MOBILE_UI = (ATB_MOBILE_BIG_TEXT and ATB_MOBILE_BIG_TEXT()) or false
end

-- Responsive mobile & wide-screen layout helper + touch tap fixes.
do
  local function safe_call(obj, method, ...)
    if obj and type(obj[method]) == 'function' then
      pcall(obj[method], obj, ...)
    end
  end

  local MOBILE_CARD_SIZE_MULT = 1.07
  local MOBILE_CARD_VISUAL_SCALE = 1.04
  local DESKTOP_CARD_VISUAL_SCALE = 0.95
  local bypass_pin_guard = false

  local function is_mobile_mode()
    if ATB_IS_MOBILE and ATB_IS_MOBILE() then return true end
    local w = (G and G.__atb_win_w) or 0
    local h = (G and G.__atb_win_h) or 999
    return h <= 520 and (w / math.max(1, h)) > 1.80
  end

  local function sync_cards_scale(scale)
    if not G then return end
    local seen = {}
    local function apply_list(list)
      if type(list) ~= 'table' then return end
      for i = 1, #list do
        local c = list[i]
        if c and not seen[c] and c.T then
          seen[c] = true
          c.T.scale = scale
          if c.VT then c.VT.scale = scale end
        end
      end
    end
    apply_list(G.playing_cards)
    if G.jokers then apply_list(G.jokers.cards) end
    if G.consumeables then apply_list(G.consumeables.cards) end
    if G.hand then apply_list(G.hand.cards) end
    if G.play then apply_list(G.play.cards) end
  end

  -- Mobile tooltip lifecycle: tap to pin hands-free so the player's finger never covers the tooltip.
  function ATB_CLEAR_PINNED_TOOLTIP(except_card)
    if not G or not G.__atb_pinned_card then return end
    local prev = G.__atb_pinned_card
    if prev == except_card then return end
    G.__atb_pinned_card = nil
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

    if not (card.children and card.children.h_popup) and Node and type(Node.hover) == 'function' then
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

  -- Enlarge cards slightly and extend Card.click_timeout on mobile for easier reading and tapping.
  if Card and type(Card.init) == 'function' then
    local raw_card_init = Card.init
    function Card:init(X, Y, W, H, card, center, params)
      if is_mobile_mode() and W and H and G and G.CARD_W and G.CARD_H
         and math.abs(W - G.CARD_W) < 0.05 and math.abs(H - G.CARD_H) < 0.05 then
        W = W * MOBILE_CARD_SIZE_MULT
        H = H * MOBILE_CARD_SIZE_MULT
      end
      local ret = raw_card_init(self, X, Y, W, H, card, center, params)
      if is_mobile_mode() then
        self.click_timeout = 0.6
        self.T.scale = MOBILE_CARD_VISUAL_SCALE
        if self.VT then self.VT.scale = self.T.scale end
      end
      return ret
    end
  end

  -- Place mobile tooltips away from the player's finger and screen edges.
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
        popup_direction, ox, oy = 'tm', 0, -0.68
      elseif (G and (area == G.jokers or area == G.consumeables))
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
          ATB_PIN_CARD_TOOLTIP(self)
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
        end
      end
      return ret
    end
  end

  if Card and type(Card.stop_hover) == 'function' then
    local raw_card_stop_hover = Card.stop_hover
    function Card:stop_hover()
      if not bypass_pin_guard and is_mobile_mode() and G and G.__atb_pinned_card == self
         and not self.REMOVED and not G.OVERLAY_MENU
         and (self.highlighted or (self.area ~= G.hand and self.area ~= G.deck and self.area ~= G.discard)) then
        return
      end
      if G and G.__atb_pinned_card == self then
        G.__atb_pinned_card = nil
      end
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

  if Controller and type(Controller.L_cursor_press) == 'function' then
    local raw_L_press = Controller.L_cursor_press
    function Controller:L_cursor_press(x, y)
      local ret = raw_L_press(self, x, y)
      if is_mobile_mode() and G and G.__atb_pinned_card
         and self.cursor_down and self.cursor_down.target ~= G.__atb_pinned_card then
        ATB_CLEAR_PINNED_TOOLTIP()
      end
      return ret
    end
  end

  -- Fix fast-tap race on mobile: if pointerdown & pointerup arrive in the same frame,
  -- L_cursor_queue has not been processed yet when L_cursor_release runs. Flush it first
  -- so the tap presses the right card and is_cursor_down never gets stuck true.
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

  function ATB_APPLY_MOBILE_LAYOUT()
    if not G or not G.window_prev or not G.TILESIZE or not G.TILESCALE then return end
    local w = G.__atb_win_w or (love.graphics and love.graphics.getWidth and love.graphics.getWidth()) or G.window_prev.w
    local h = G.__atb_win_h or (love.graphics and love.graphics.getHeight and love.graphics.getHeight()) or G.window_prev.h
    if not w or not h or w <= 0 or h <= 0 then return end

    local unit_px = G.TILESIZE * G.TILESCALE
    if unit_px <= 0 then return end
    local vis_w = w / unit_px
    local wide_mobile = is_mobile_mode() and vis_w > 22.8

    if wide_mobile then
      local extra_w = math.max(0, math.min(vis_w - 21.4, 8.0))
      local left_shift = extra_w * 0.48
      local right_shift = extra_w * 0.52

      -- Expand spatial hit-test bounds so shifted HUD (left) and deck (right) stay clickable.
      G.DRAW_HASH_BUFF = math.max(2, math.ceil(math.max(left_shift, right_shift)) + 3)

      if G.STAGE == G.STAGES.RUN then
        if G.HUD and G.HUD.alignment and G.HUD.alignment.offset then
          G.HUD.alignment.offset.x = -0.7 - left_shift
          safe_call(G.HUD, 'align_to_major')
          safe_call(G.HUD, 'recalculate')
          safe_call(G.HUD_blind, 'align_to_major')
        end

        local play_left = 4.86 - left_shift
        if G.deck and G.deck.T then
          G.deck.T.x = G.TILE_W + right_shift - G.deck.T.w - 0.35
          G.deck.T.y = G.TILE_H - G.deck.T.h - 0.1
        end

        if G.hand and G.hand.T then
          local deck_x = (G.deck and G.deck.T and G.deck.T.x) or (G.TILE_W + right_shift - 2.6)
          local hand_right = deck_x - 0.45
          local base_hand_w = 6 * G.CARD_W
          G.hand.T.w = math.min(base_hand_w + extra_w * 0.92, math.max(base_hand_w, hand_right - play_left))
          G.hand.T.x = play_left + (hand_right - play_left - G.hand.T.w) * 0.5
          G.hand.T.y = G.TILE_H - G.hand.T.h - 0.15
        end

        if G.play and G.play.T and G.hand and G.hand.T then
          G.play.T.w = 5.3 * G.CARD_W + extra_w * 0.28
          G.play.T.x = G.hand.T.x + (G.hand.T.w - G.play.T.w) * 0.5
          G.play.T.y = G.hand.T.y - 3.55
        end

        if G.jokers and G.jokers.T then
          local top_right = G.TILE_W + right_shift - 0.9
          local top_avail = math.max(14.95, top_right - play_left)
          G.jokers.T.w = math.min(4.9 * G.CARD_W + extra_w * 0.62, top_avail * 0.66)
          G.jokers.T.x = play_left - 0.05
          G.jokers.T.y = 0

          if G.consumeables and G.consumeables.T then
            local base_cons_w = 2.3 * G.CARD_W
            G.consumeables.T.w = math.min(base_cons_w + extra_w * 0.28, math.max(base_cons_w, top_avail - G.jokers.T.w - 0.25))
            G.consumeables.T.x = G.jokers.T.x + G.jokers.T.w + 0.25
            G.consumeables.T.y = 0
          end

          if G.discard and G.discard.T then
            G.discard.T.x = G.jokers.T.x + G.jokers.T.w / 2 + 0.3 + 15
            G.discard.T.y = 4.2
          end
        end

        for _, area in ipairs({G.hand, G.play, G.jokers, G.consumeables, G.deck, G.discard}) do
          safe_call(area, 'hard_set_VT')
          safe_call(area, 'align_cards')
        end
        for _, box in ipairs({G.buttons, G.shop, G.blind_select, G.booster_pack}) do
          safe_call(box, 'align_to_major')
          safe_call(box, 'recalculate')
        end
      end
    else
      -- Restore standard desktop / square-foldable geometry and hit-test padding.
      G.DRAW_HASH_BUFF = 2

      if G.STAGE == G.STAGES.RUN then
        if G.HUD and G.HUD.alignment and G.HUD.alignment.offset then
          G.HUD.alignment.offset.x = -0.7
          safe_call(G.HUD, 'align_to_major')
          safe_call(G.HUD, 'recalculate')
          safe_call(G.HUD_blind, 'align_to_major')
        end

        if G.hand and G.hand.T then
          G.hand.T.w = 6 * G.CARD_W
          G.hand.T.x = G.TILE_W - G.hand.T.w - 2.85
          G.hand.T.y = G.TILE_H - G.hand.T.h
        end
        if G.play and G.play.T and G.hand and G.hand.T then
          G.play.T.w = 5.3 * G.CARD_W
          G.play.T.x = G.hand.T.x + (G.hand.T.w - G.play.T.w) / 2
          G.play.T.y = G.hand.T.y - 3.6
        end
        if G.jokers and G.jokers.T and G.hand and G.hand.T then
          G.jokers.T.w = 4.9 * G.CARD_W
          G.jokers.T.x = G.hand.T.x - 0.1
          G.jokers.T.y = 0
        end
        if G.consumeables and G.consumeables.T and G.jokers and G.jokers.T then
          G.consumeables.T.w = 2.3 * G.CARD_W
          G.consumeables.T.x = G.jokers.T.x + G.jokers.T.w + 0.2
          G.consumeables.T.y = 0
        end
        if G.deck and G.deck.T then
          G.deck.T.x = G.TILE_W - G.deck.T.w - 0.5
          G.deck.T.y = G.TILE_H - G.deck.T.h
        end
        if G.discard and G.discard.T and G.jokers and G.jokers.T then
          G.discard.T.x = G.jokers.T.x + G.jokers.T.w / 2 + 0.3 + 15
          G.discard.T.y = 4.2
        end

        for _, area in ipairs({G.hand, G.play, G.jokers, G.consumeables, G.deck, G.discard}) do
          safe_call(area, 'hard_set_VT')
          safe_call(area, 'align_cards')
        end
        for _, box in ipairs({G.buttons, G.shop, G.blind_select, G.booster_pack}) do
          safe_call(box, 'align_to_major')
          safe_call(box, 'recalculate')
        end
      end
    end
  end

  -- Override love.resize so portrait phones and square Huawei foldable inner screens (w/h < 1,
  -- e.g. Mate X5 2224x2496) keep their real height instead of clamping h = w, and slightly tighten
  -- margins on compact mobile screens for larger, easier-to-tap cards.
  function love.resize(w, h)
    if not w or not h or w <= 0 or h <= 0 then return end
    if not G or not G.window_prev then return end

    G.__atb_win_w = w
    G.__atb_win_h = h

    local ratio = w / h
    local mobile_wide = is_mobile_mode() and ratio > 1.80
    local mobile_narrow = (ratio < G.window_prev.orig_ratio) and ((ATB_IS_MOBILE and ATB_IS_MOBILE()) or w <= 900)

    if ratio < G.window_prev.orig_ratio then
      local fit_factor = mobile_narrow and (22.0 / 21.15) or 1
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

      G.ROOM_ORIG = {
        x = G.ROOM.T.x,
        y = G.ROOM.T.y,
        r = G.ROOM.T.r
      }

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
      real_window_h = h
    }

    G.CANV_SCALE = 1
    G.CANVAS = love.graphics.newCanvas(w, h, {type = '2d', readable = true})
    if G.CANVAS and G.CANVAS.setFilter then G.CANVAS:setFilter('linear', 'linear') end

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
      local ret = raw_start_run(self, ...)
      ATB_APPLY_MOBILE_LAYOUT()
      return ret
    end
  end
end

-- Helpers callable from JS (mobile toolbar, tabletop deck, Android lifecycle & back key).
function ATB_SET_MOBILE_UI(v)
  if G then G.F_MOBILE_UI = not not v end
end

function ATB_UNHIGHLIGHT_HAND()
  if ATB_CLEAR_PINNED_TOOLTIP then ATB_CLEAR_PINNED_TOOLTIP() end
  if G and G.CONTROLLER and G.CONTROLLER.queue_R_cursor_press then
    pcall(G.CONTROLLER.queue_R_cursor_press, G.CONTROLLER, 0, 0)
  end
end

function ATB_FORCE_SAVE()
  if not G then return end
  if type(G.save_settings) == 'function' then pcall(G.save_settings, G) end
  if type(G.save_progress) == 'function' then pcall(G.save_progress, G) end
end

function ATB_CAN_EXIT_ON_BACK()
  if not G or not G.STATES then return true end
  return (not G.OVERLAY_MENU) and (G.STATE == G.STATES.MENU or G.STATE == G.STATES.SPLASH)
end

-- First-run language follows the browser; a saved settings file overrides this inside G:start_up.
if ATB_DETECT_LANG then G.SETTINGS.language = ATB_DETECT_LANG() end

-- Optional scripted scene for headless verification
if ATB_VERIFY_STAGE and ATB_VERIFY_STAGE ~= '' then require('atb/verify') end
