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

-- Flatten CRT barrel distortion and edge mask so the four corners never show black curved borders,
-- while preserving Balatro's CRT color grading, scanlines, and bloom edge-to-edge.
if love and love.graphics and type(love.graphics.newShader) == 'function' then
  local raw_new_shader = love.graphics.newShader
  love.graphics.newShader = function(path, ...)
    local sh = raw_new_shader(path, ...)
    if sh and sh.name == 'CRT' and type(sh.send) == 'function' then
      local raw_send = sh.send
      sh.send = function(self, name, ...)
        if name == 'distortion_fac' or name == 'scale_fac' then
          return raw_send(self, name, { 1.0, 1.0 })
        elseif name == 'feather_fac' then
          return raw_send(self, name, 0.0001)
        end
        return raw_send(self, name, ...)
      end
    end
    return sh
  end
end

-- Mobile ergonomics: forgiving tap tolerance, larger hitbox, clearer highlight lift,
-- and optional built-in 1.5x card description scaling.
if ATB_IS_MOBILE and ATB_IS_MOBILE() then
  G.MIN_CLICK_DIST = 1.8
  G.COLLISION_BUFFER = 0.14
  G.HIGHLIGHT_H = 0.28 * G.CARD_H
  G.F_MOBILE_UI = true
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

  local function get_safe_side_insets()
    local left, right = 0, 0
    if ATB_SAFE_INSET_GET then
      local ok, l, r = pcall(ATB_SAFE_INSET_GET)
      if ok then
        left = tonumber(l) or 0
        right = tonumber(r) or 0
      end
    end
    return left, right
  end

  local function is_mobile_mode()
    if ATB_IS_MOBILE and ATB_IS_MOBILE() then return true end
    local w = (G and G.__atb_win_w) or 0
    local h = (G and G.__atb_win_h) or 999
    if w > 0 and h > 0 then
      local ratio = w / h
      if h <= 640 and ratio > 1.80 then return true end
      if math.min(w, h) <= 840 and ratio <= 1.25 then return true end
    end
    return false
  end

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

    if card.children and card.children.h_popup then
      local popup = card.children.h_popup
      if card.align_h_popup and popup.alignment then
        local cfg = card:align_h_popup()
        if cfg then
          card.config.h_popup_config = cfg
          popup.alignment.type = cfg.type
          popup.alignment.offset = cfg.offset
          popup.alignment.prev_type = nil
          if type(popup.align_to_major) == 'function' then
            pcall(popup.align_to_major, popup)
          end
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
        -- Action buttons sit cleanly below G.hand on mobile, so every hand tooltip floats right above the card.
        popup_direction, ox, oy = 'tm', 0, (self.highlighted and -0.35 or -0.40)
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

  if Card and type(Card.hover) == 'function' then
    local raw_card_hover = Card.hover
    function Card:hover()
      -- Avoid expensive Fengari popup rebuilds when this card's tooltip is already pinned.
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

  if Controller and type(Controller.L_cursor_press) == 'function' then
    local raw_L_press = Controller.L_cursor_press
    function Controller:L_cursor_press(x, y)
      local px = x or (self.cursor_position and self.cursor_position.x)
      local py = y or (self.cursor_position and self.cursor_position.y)

      -- On mobile, tapping the dimmed backdrop outside the full deck modal closes it immediately.
      if is_mobile_mode() and G and G.VIEWING_DECK and G.OVERLAY_MENU and G.OVERLAY_MENU.UIRoot
         and G.FUNCS and type(G.FUNCS.exit_overlay_menu) == 'function' then
        local root = G.OVERLAY_MENU.UIRoot
        local box = root.children and root.children[1]
        if box and (box.VT or box.T) and not point_in_box(px, py, box, 0.15) then
          ATB_CLEAR_PINNED_TOOLTIP()
          G.FUNCS.exit_overlay_menu()
          return
        end
      end

      local ret = raw_L_press(self, x, y)
      local target = self.cursor_down and self.cursor_down.target

      -- On mobile, tapping outside both the floating deck preview and the deck dismisses the preview.
      if is_mobile_mode() and G and G.deck_preview and not G.OVERLAY_MENU then
        local on_deck = (target == G.deck) or (target and target.area == G.deck) or point_in_box(px, py, G.deck, 0.2)
        local on_preview = point_in_box(px, py, G.deck_preview, 0.15)
        if not on_deck and not on_preview and G.FUNCS and type(G.FUNCS.atb_close_deck_preview) == 'function' then
          G.FUNCS.atb_close_deck_preview()
        end
      end

      if is_mobile_mode() and G and G.__atb_pinned_card
         and target ~= G.__atb_pinned_card then
        ATB_CLEAR_PINNED_TOOLTIP()
      end
      return ret
    end
  end

  -- Mobile deck preview: suppress desktop cursor-hover popup so a single tap toggles the summary
  -- hands-free; inside the summary popup the user can tap "详细视图" to open the full deck modal.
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
        if type(G.deck_preview.remove) == 'function' then
          pcall(G.deck_preview.remove, G.deck_preview)
        end
        G.deck_preview = nil
      end
      if G.buttons and G.buttons.states then
        G.buttons.states.visible = true
      end
    end

    G.FUNCS.atb_open_full_deck = function(e)
      ATB_CLEAR_PINNED_TOOLTIP()
      G.FUNCS.atb_close_deck_preview()
      return raw_deck_info(e)
    end

    G.FUNCS.deck_info = function(e)
      if not is_mobile_mode() then
        return raw_deck_info(e)
      end
      if G.deck_preview then
        G.FUNCS.atb_close_deck_preview()
        return
      end
      ATB_CLEAR_PINNED_TOOLTIP()
      if G.buttons and G.buttons.states then
        G.buttons.states.visible = false
      end
      if G.UIDEF and G.UIDEF.deck_preview then
        local unit_px = (G.TILESIZE and G.TILESCALE) and (G.TILESIZE * G.TILESCALE) or 1
        local vis_w = (G.__atb_win_w or 0) / math.max(1, unit_px)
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
      end
    end
  end

  -- Append "详细视图" and "关闭" buttons inside the mobile deck preview popup.
  if G and G.UIDEF and type(G.UIDEF.deck_preview) == 'function' then
    local raw_deck_preview = G.UIDEF.deck_preview
    G.UIDEF.deck_preview = function(args)
      local t = raw_deck_preview(args)
      if not is_mobile_mode() or not t or not t.nodes or not t.nodes[1] or not t.nodes[1].nodes then
        return t
      end

      local lang = (G.SETTINGS and G.SETTINGS.language) or 'en-us'
      local detail_label = (lang == 'zh_CN' and '详细视图') or (lang == 'zh_TW' and '詳細檢視') or localize('b_full_deck')
      local close_label = (lang == 'zh_CN' and '关闭') or (lang == 'zh_TW' and '關閉') or localize('b_back')

      local action_row = {
        n = G.UIT.R,
        config = { align = "cm", padding = 0.06 },
        nodes = {
          { n = G.UIT.C, config = { id = 'atb_deck_detail_btn', align = "cm", minw = 2.6, minh = 0.62, padding = 0.08, r = 0.1, hover = true, colour = G.C.BLUE, button = 'atb_open_full_deck', shadow = true }, nodes = {
            { n = G.UIT.T, config = { text = detail_label, scale = 0.36, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
          }},
          { n = G.UIT.C, config = { minw = 0.16 }, nodes = {} },
          { n = G.UIT.C, config = { id = 'atb_deck_close_btn', align = "cm", minw = 1.5, minh = 0.62, padding = 0.08, r = 0.1, hover = true, colour = G.C.JOKER_GREY, button = 'atb_close_deck_preview', shadow = true }, nodes = {
            { n = G.UIT.T, config = { text = close_label, scale = 0.36, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
          }},
        },
      }

      -- Original deck_preview nodes may contain mid-array nil holes; insert after highest numeric key.
      local inner_nodes = t.nodes[1].nodes
      local max_idx = 0
      for k in pairs(inner_nodes) do
        if type(k) == 'number' and k > max_idx then max_idx = k end
      end
      inner_nodes[max_idx + 1] = action_row
      return t
    end
  end

  -- Compact mobile deck-info modal tabs so the entire modal and Back button fit on short phone screens.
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
              {
                label = localize('b_remaining'),
                chosen = true,
                tab_definition_function = G.UIDEF.view_deck,
                tab_definition_function_args = true,
              },
              {
                label = localize('b_full_deck'),
                tab_definition_function = G.UIDEF.view_deck,
              },
            } or {
              {
                label = localize('b_full_deck'),
                chosen = true,
                tab_definition_function = G.UIDEF.view_deck,
              },
            },
            tab_h = 6.2,
            snap_to_nav = true,
          }),
        },
      })
    end
  end

  -- Mobile-optimized deck view: 2-column rank tallies (7 rows instead of 13) + wider/larger suit rows.
  if G and G.UIDEF and type(G.UIDEF.view_deck) == 'function' then
    local raw_view_deck = G.UIDEF.view_deck
    G.UIDEF.view_deck = function(unplayed_only)
      if not is_mobile_mode() then
        return raw_view_deck(unplayed_only)
      end

      local unit_px = (G.TILESIZE and G.TILESCALE) and (G.TILESIZE * G.TILESCALE) or 1
      local vis_w = (G.__atb_win_w or 0) / math.max(1, unit_px)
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
            n = G.UIT.R, config = { align = "cm", padding = 0 }, nodes = {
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
          n = G.UIT.R, config = { align = "cm", padding = 0.05 }, nodes = {
            { n = G.UIT.C, config = { align = "cm", r = 0.1, padding = 0.04, emboss = 0.04, minw = 0.48, colour = G.C.L_BLACK }, nodes = {
              { n = G.UIT.T, config = { text = rank_name_mapping[idx], colour = G.C.JOKER_GREY, scale = 0.34, shadow = true } },
            }},
            { n = G.UIT.C, config = { align = "cr", minw = 0.38 }, nodes = {
              mod_delta and { n = G.UIT.O, config = { object = DynaText({ string = { { string = '' .. rank_tallies[idx], colour = flip_col }, { string = '' .. mod_rank_tallies[idx], colour = G.C.BLUE } }, colours = { G.C.RED }, scale = 0.38, y_offset = -2, silent = true, shadow = true, pop_in_rate = 10, pop_delay = 4 }) } }
                or { n = G.UIT.T, config = { text = rank_tallies[idx] or 'NIL', colour = flip_col, scale = 0.42, shadow = true } },
            }},
          },
        }
      end

      -- Split ranks into 2 compact columns: A..8 (left) and 7..2 (right).
      local rank_col_left, rank_col_right = {}, {}
      for i = 13, 7, -1 do rank_col_left[#rank_col_left + 1] = make_rank_cell(i) end
      for i = 6, 1, -1 do rank_col_right[#rank_col_right + 1] = make_rank_cell(i) end

      local has_footer = modded or wheel_flipped > 0
      return {
        n = G.UIT.ROOT, config = { align = "cm", colour = G.C.CLEAR }, nodes = {
          { n = G.UIT.R, config = { align = "cm", padding = 0.03 }, nodes = {} },
          { n = G.UIT.R, config = { align = "cm" }, nodes = {
            { n = G.UIT.C, config = { align = "cm", minw = 1.5, minh = 1.8, r = 0.1, colour = G.C.BLACK, emboss = 0.05 }, nodes = {
              { n = G.UIT.C, config = { align = "cm", padding = 0.08 }, nodes = {
                { n = G.UIT.R, config = { align = "cm", r = 0.1, colour = G.C.L_BLACK, emboss = 0.05, padding = 0.1 }, nodes = {
                  { n = G.UIT.R, config = { align = "cm" }, nodes = {
                    { n = G.UIT.O, config = { object = DynaText({ string = G.GAME.selected_back.loc_name, colours = { G.C.WHITE }, bump = true, rotate = true, shadow = true, scale = 0.56 - string.len(G.GAME.selected_back.loc_name) * 0.01 }) } },
                  }},
                  { n = G.UIT.R, config = { align = "cm", r = 0.1, padding = 0.08, minw = 2.4, minh = 0.95, colour = G.C.WHITE, emboss = 0.05 }, nodes = {
                    { n = G.UIT.O, config = { object = UIBox{
                      definition = G.GAME.selected_back:generate_UI(nil, 0.7, 0.48, G.GAME.challenge),
                      config = { offset = { x = 0, y = 0 } },
                    }}},
                  }},
                }},
                { n = G.UIT.R, config = { align = "cm", r = 0.1, outline_colour = G.C.L_BLACK, line_emboss = 0.05, outline = 1.5 }, nodes = {
                  { n = G.UIT.R, config = { align = "cm", minh = 0.05, padding = 0.05 }, nodes = {
                    { n = G.UIT.O, config = { object = DynaText({ string = { { string = localize('k_base_cards'), colour = G.C.RED }, modded and { string = localize('k_effective'), colour = G.C.BLUE } or nil }, colours = { G.C.RED }, silent = true, scale = 0.36, pop_in_rate = 10, pop_delay = 4 }) } },
                  }},
                  { n = G.UIT.R, config = { align = "cm", minh = 0.05, padding = 0.08 }, nodes = {
                    tally_sprite({ x = 1, y = 0 }, { { string = '' .. ace_tally, colour = flip_col }, { string = '' .. mod_ace_tally, colour = G.C.BLUE } }, { localize('k_aces') }),
                    tally_sprite({ x = 2, y = 0 }, { { string = '' .. face_tally, colour = flip_col }, { string = '' .. mod_face_tally, colour = G.C.BLUE } }, { localize('k_face_cards') }),
                    tally_sprite({ x = 3, y = 0 }, { { string = '' .. num_tally, colour = flip_col }, { string = '' .. mod_num_tally, colour = G.C.BLUE } }, { localize('k_numbered_cards') }),
                  }},
                  { n = G.UIT.R, config = { align = "cm", minh = 0.05, padding = 0.08 }, nodes = {
                    tally_sprite({ x = 3, y = 1 }, { { string = '' .. suit_tallies.Spades, colour = flip_col }, { string = '' .. mod_suit_tallies.Spades, colour = G.C.BLUE } }, { localize('Spades', 'suits_plural') }),
                    tally_sprite({ x = 0, y = 1 }, { { string = '' .. suit_tallies.Hearts, colour = flip_col }, { string = '' .. mod_suit_tallies.Hearts, colour = G.C.BLUE } }, { localize('Hearts', 'suits_plural') }),
                  }},
                  { n = G.UIT.R, config = { align = "cm", minh = 0.05, padding = 0.08 }, nodes = {
                    tally_sprite({ x = 2, y = 1 }, { { string = '' .. suit_tallies.Clubs, colour = flip_col }, { string = '' .. mod_suit_tallies.Clubs, colour = G.C.BLUE } }, { localize('Clubs', 'suits_plural') }),
                    tally_sprite({ x = 1, y = 1 }, { { string = '' .. suit_tallies.Diamonds, colour = flip_col }, { string = '' .. mod_suit_tallies.Diamonds, colour = G.C.BLUE } }, { localize('Diamonds', 'suits_plural') }),
                  }},
                }},
              }},
              { n = G.UIT.C, config = { align = "cm", padding = 0.04 }, nodes = rank_col_left },
              { n = G.UIT.C, config = { align = "cm", padding = 0.04 }, nodes = rank_col_right },
              { n = G.UIT.B, config = { w = 0.08, h = 0.08 } },
            }},
            { n = G.UIT.B, config = { w = 0.16, h = 0.08 } },
            { n = G.UIT.C, config = { align = "cm", padding = 0.08, r = 0.1, colour = G.C.BLACK, emboss = 0.05 }, nodes = deck_tables },
          }},
          { n = G.UIT.R, config = { align = "cm", minh = has_footer and 0.45 or 0.05, padding = has_footer and 0.04 or 0 }, nodes = {
            modded and { n = G.UIT.R, config = { align = "cm" }, nodes = {
              { n = G.UIT.C, config = { padding = 0.2, r = 0.1, colour = mix_colours(G.C.BLUE, G.C.WHITE, 0.7) }, nodes = {} },
              { n = G.UIT.T, config = { text = ' ' .. localize('ph_deck_preview_effective'), colour = G.C.WHITE, scale = 0.28 } },
            }} or nil,
            wheel_flipped > 0 and { n = G.UIT.R, config = { align = "cm" }, nodes = {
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

  -- Fix love.run() same-frame mousepressed/mousereleased inversion:
  -- love.run() defers mousepressed until after the poll() loop, so a fast mobile tap
  -- firing both press and release in the same frame would execute release BEFORE press.
  if love and love.event and type(love.event.poll) == 'function'
     and love.handlers and type(love.handlers.mousepressed) == 'function'
     and type(love.handlers.mousereleased) == 'function' then
    local raw_poll = love.event.poll
    local raw_hp = love.handlers.mousepressed
    local raw_hr = love.handlers.mousereleased
    local pending_press_in_poll = false
    local stashed_release = nil

    love.event.poll = function(...)
      pending_press_in_poll = false
      stashed_release = nil
      local iter = raw_poll(...)
      return function()
        local name, a, b, c, d, e, f = iter()
        if name == 'mousepressed' then
          pending_press_in_poll = true
        end
        return name, a, b, c, d, e, f
      end
    end

    love.handlers.mousereleased = function(a, b, c, d, e, f)
      if pending_press_in_poll then
        stashed_release = { a, b, c, d, e, f }
        return
      end
      return raw_hr(a, b, c, d, e, f)
    end

    love.handlers.mousepressed = function(a, b, c, d, e, f)
      pending_press_in_poll = false
      local ret = raw_hp(a, b, c, d, e, f)
      if stashed_release then
        local r = stashed_release
        stashed_release = nil
        raw_hr(r[1], r[2], r[3], r[4], r[5], r[6])
      end
      return ret
    end
  end

  -- Compact mobile bottom hand action buttons (below G.hand so tooltips above hand never overlap buttons).
  if type(create_UIBox_buttons) == 'function' then
    local raw_create_UIBox_buttons = create_UIBox_buttons
    create_UIBox_buttons = function(...)
      if not is_mobile_mode() then
        G.__atb_buttons_mobile = false
        return raw_create_UIBox_buttons(...)
      end
      G.__atb_buttons_mobile = true
      local text_scale = 0.42
      local button_height = 0.96
      local play_button = { n = G.UIT.C, config = { id = 'play_button', align = "cm", minw = 2.5, minh = button_height, padding = 0.14, r = 0.1, hover = true, colour = G.C.BLUE, button = "play_cards_from_highlighted", one_press = true, shadow = true, func = 'can_play' }, nodes = {
        { n = G.UIT.R, config = { align = "cm", padding = 0 }, nodes = {
          { n = G.UIT.T, config = { text = localize('b_play_hand'), scale = text_scale, colour = G.C.UI.TEXT_LIGHT, focus_args = { button = 'x', orientation = 'bm' }, func = 'set_button_pip' } },
        }},
      }}
      local discard_button = { n = G.UIT.C, config = { id = 'discard_button', align = "cm", minw = 2.5, minh = button_height, padding = 0.14, r = 0.1, hover = true, colour = G.C.RED, button = "discard_cards_from_highlighted", one_press = true, shadow = true, func = 'can_discard' }, nodes = {
        { n = G.UIT.R, config = { align = "cm", padding = 0 }, nodes = {
          { n = G.UIT.T, config = { text = localize('b_discard'), scale = text_scale, colour = G.C.UI.TEXT_LIGHT, focus_args = { button = 'y', orientation = 'bm' }, func = 'set_button_pip' } },
        }},
      }}
      local sort_panel = { n = G.UIT.C, config = { align = "cm", padding = 0.06, r = 0.1, colour = G.C.UI.TRANSPARENT_DARK, outline = 1.5, outline_colour = mix_colours(G.C.WHITE, G.C.JOKER_GREY, 0.7), line_emboss = 1 }, nodes = {
        { n = G.UIT.R, config = { align = "cm", padding = 0 }, nodes = {
          { n = G.UIT.R, config = { align = "cm", padding = 0 }, nodes = {
            { n = G.UIT.T, config = { text = localize('b_sort_hand'), scale = text_scale * 0.68, colour = G.C.UI.TEXT_LIGHT } },
          }},
          { n = G.UIT.R, config = { align = "cm", padding = 0.05 }, nodes = {
            { n = G.UIT.C, config = { align = "cm", minh = 0.56, minw = 0.92, padding = 0.06, r = 0.1, hover = true, colour = G.C.ORANGE, button = "sort_hand_value", shadow = true }, nodes = {
              { n = G.UIT.T, config = { text = localize('k_rank'), scale = text_scale * 0.68, colour = G.C.UI.TEXT_LIGHT } },
            }},
            { n = G.UIT.C, config = { align = "cm", minh = 0.56, minw = 0.92, padding = 0.06, r = 0.1, hover = true, colour = G.C.ORANGE, button = "sort_hand_suit", shadow = true }, nodes = {
              { n = G.UIT.T, config = { text = localize('k_suit'), scale = text_scale * 0.68, colour = G.C.UI.TEXT_LIGHT } },
            }},
          }},
        }},
      }}
      local pos = G.SETTINGS and G.SETTINGS.play_button_pos
      return {
        n = G.UIT.ROOT,
        config = { align = "cm", minw = 1, minh = 0.3, padding = 0.08, r = 0.1, colour = G.C.CLEAR, _atb_hand_buttons = true },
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
      if type(area.children.area_uibox.remove) == 'function' then
        pcall(area.children.area_uibox.remove, area.children.area_uibox)
      end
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
          -- Remove the "查看牌组" badge overlay from the bottom-right deck stack on mobile.
          args.definition = { n = G.UIT.ROOT, config = { align = 'cm', colour = G.C.CLEAR }, nodes = {} }
          is_deck_view_badge = true
        elseif args.definition.config._atb_hand_buttons then
          args.config.align = 'bm'
          args.config.offset = { x = 0, y = 0.44 }
        elseif args.config.align == 'cm' and args.config.major and args.config.major == args.config.parent then
          if G and args.config.parent == G.deck then
            args.config.offset = { x = 0, y = 0.20 }
          elseif G and args.config.parent == G.hand then
            args.config.offset = { x = 0, y = 0.16 }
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

  -- Keep G.hand raised just enough for the compact mobile bottom button bar (1.60 vs desktop 1.90).
  if CardArea and type(CardArea.move) == 'function' then
    local raw_cardarea_move = CardArea.move
    function CardArea:move(dt)
      if not is_mobile_mode() or not G or self ~= G.hand then
        return raw_cardarea_move(self, dt)
      end
      local lift = (not G.deck_preview and (G.STATE == G.STATES.SELECTING_HAND or G.STATE == G.STATES.DRAW_TO_HAND)) and 1.60 or 0
      local desired_y = G.TILE_H - G.hand.T.h - lift
      local rdt = math.max(0, G.real_dt or dt or 0.016)
      local alpha = math.min(1, 15 * rdt)
      G.hand.T.y = alpha * desired_y + (1 - alpha) * G.hand.T.y
      if math.abs(desired_y - G.hand.T.y) < 0.01 then G.hand.T.y = desired_y end
      if G.STATE == G.STATES.TUTORIAL and G.play and G.play.T then
        G.play.T.y = G.hand.T.y - 3.6
      end
      if Moveable and type(Moveable.move) == 'function' then
        Moveable.move(self, dt)
      end
      if type(self.align_cards) == 'function' then
        self:align_cards()
      end
    end
  end

  -- Compact, anti-misclick mobile left HUD: tightens empty vertical padding around hand/chips/mult
  -- and moves Run Info & Options above the Hands/Discards counters instead of the bottom-left corner.
  if type(create_UIBox_HUD) == 'function' then
    local raw_create_UIBox_HUD = create_UIBox_HUD
    create_UIBox_HUD = function(...)
      if not is_mobile_mode() then
        G.__atb_hud_mobile = false
        return raw_create_UIBox_HUD(...)
      end
      G.__atb_hud_mobile = true
      local scale = 0.4
      local stake_sprite = get_stake_sprite(G.GAME.stake or 1, 0.5)
      local spacing = 0.13
      local col_w = 2.15
      local full_w = col_w * 2 + spacing
      local temp_col = G.C.DYN_UI.BOSS_MAIN
      local temp_col2 = G.C.DYN_UI.BOSS_DARK

      local hand_block = {
        n = G.UIT.R,
        config = { align = "cm", id = 'hand_text_area', colour = darken(G.C.BLACK, 0.1), r = 0.1, emboss = 0.05, padding = 0.03 },
        nodes = {
          { n = G.UIT.C, config = { align = "cm" }, nodes = {
            { n = G.UIT.R, config = { align = "cm", minh = 0.65 }, nodes = {
              { n = G.UIT.O, config = { id = 'hand_name', func = 'hand_text_UI_set', object = DynaText({ string = { { ref_table = G.GAME.current_round.current_hand, ref_value = "handname_text" } }, colours = { G.C.UI.TEXT_LIGHT }, shadow = true, float = true, scale = scale * 1.4 }) } },
              { n = G.UIT.O, config = { id = 'hand_chip_total', func = 'hand_chip_total_UI_set', object = DynaText({ string = { { ref_table = G.GAME.current_round.current_hand, ref_value = "chip_total_text" } }, colours = { G.C.UI.TEXT_LIGHT }, shadow = true, float = true, scale = scale * 1.4 }) } },
              { n = G.UIT.T, config = { ref_table = G.GAME.current_round.current_hand, ref_value = 'hand_level', scale = scale, colour = G.C.UI.TEXT_LIGHT, id = 'hand_level', shadow = true } },
            }},
            { n = G.UIT.R, config = { align = "cm", minh = 0.85, padding = 0.05 }, nodes = {
              { n = G.UIT.C, config = { align = "cr", minw = 2.0, minh = 0.85, r = 0.1, colour = G.C.UI_CHIPS, id = 'hand_chip_area', emboss = 0.05 }, nodes = {
                { n = G.UIT.O, config = { func = 'flame_handler', no_role = true, id = 'flame_chips', object = Moveable(0, 0, 0, 0), w = 0, h = 0 } },
                { n = G.UIT.O, config = { id = 'hand_chips', func = 'hand_chip_UI_set', object = DynaText({ string = { { ref_table = G.GAME.current_round.current_hand, ref_value = "chip_text" } }, colours = { G.C.UI.TEXT_LIGHT }, font = G.LANGUAGES['en-us'].font, shadow = true, float = true, scale = scale * 2.2 }) } },
                { n = G.UIT.B, config = { w = 0.1, h = 0.1 } },
              }},
              { n = G.UIT.C, config = { align = "cm" }, nodes = {
                { n = G.UIT.T, config = { text = "X", lang = G.LANGUAGES['en-us'], scale = scale * 1.9, colour = G.C.UI_MULT, shadow = true } },
              }},
              { n = G.UIT.C, config = { align = "cl", minw = 2.0, minh = 0.85, r = 0.1, colour = G.C.UI_MULT, id = 'hand_mult_area', emboss = 0.05 }, nodes = {
                { n = G.UIT.O, config = { func = 'flame_handler', no_role = true, id = 'flame_mult', object = Moveable(0, 0, 0, 0), w = 0, h = 0 } },
                { n = G.UIT.B, config = { w = 0.1, h = 0.1 } },
                { n = G.UIT.O, config = { id = 'hand_mult', func = 'hand_mult_UI_set', object = DynaText({ string = { { ref_table = G.GAME.current_round.current_hand, ref_value = "mult_text" } }, colours = { G.C.UI.TEXT_LIGHT }, font = G.LANGUAGES['en-us'].font, shadow = true, float = true, scale = scale * 2.2 }) } },
              }},
            }},
          }},
        },
      }

      local dollars_chips_block = {
        n = G.UIT.R,
        config = { align = "cm", r = 0.1, padding = 0, colour = temp_col, emboss = 0.05, id = 'row_dollars_chips' },
        nodes = {
          { n = G.UIT.C, config = { align = "cm", padding = 0.08 }, nodes = {
            { n = G.UIT.C, config = { align = "cm", minw = 1.25 }, nodes = {
              { n = G.UIT.R, config = { align = "cm", padding = 0, maxw = 1.25 }, nodes = {
                { n = G.UIT.T, config = { text = localize('k_round'), scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
              }},
              { n = G.UIT.R, config = { align = "cm", padding = 0, maxw = 1.25 }, nodes = {
                { n = G.UIT.T, config = { text = localize('k_lower_score'), scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
              }},
            }},
            { n = G.UIT.C, config = { align = "cm", minw = 3.1, minh = 0.65, r = 0.1, colour = temp_col2 }, nodes = {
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
        config = { align = "cm", r = 0.1, colour = G.C.CLEAR, shadow = true, id = 'button_area', padding = 0.02 },
        nodes = {
          { n = G.UIT.C, config = { id = 'run_info_button', align = "cm", minh = 0.72, minw = col_w, padding = 0.05, r = 0.1, hover = true, colour = G.C.RED, button = "run_info", shadow = true }, nodes = {
            { n = G.UIT.R, config = { align = "cm", padding = 0, maxw = col_w - 0.15, focus_args = { button = G.F_GUIDE and 'guide' or 'back', orientation = 'bm' }, func = 'set_button_pip' }, nodes = {
              { n = G.UIT.T, config = { text = info_title, scale = 0.95 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
            }},
          }},
          { n = G.UIT.C, config = { minw = spacing }, nodes = {} },
          { n = G.UIT.C, config = { align = "cm", minh = 0.72, minw = col_w, padding = 0.05, r = 0.1, hover = true, colour = G.C.ORANGE, button = "options", shadow = true }, nodes = {
            { n = G.UIT.C, config = { align = "cm", maxw = col_w - 0.15, focus_args = { button = 'start', orientation = 'bm' }, func = 'set_button_pip' }, nodes = {
              { n = G.UIT.T, config = { text = localize('b_options'), scale = 0.95 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
            }},
          }},
        },
      }

      local round_block = {
        n = G.UIT.R,
        config = { align = "cm", id = 'row_round' },
        nodes = {
          { n = G.UIT.C, config = { align = "cm" }, nodes = {
            { n = G.UIT.R, config = { align = "cm" }, nodes = {
              { n = G.UIT.C, config = { id = 'hud_hands', align = "cm", padding = 0.05, minw = col_w, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = "cm", minh = 0.3, maxw = col_w - 0.15 }, nodes = {
                  { n = G.UIT.T, config = { text = localize('k_hud_hands'), scale = 0.85 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                }},
                { n = G.UIT.R, config = { align = "cm", r = 0.1, minw = col_w - 0.25, colour = temp_col2 }, nodes = {
                  { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME.current_round, ref_value = 'hands_left' } }, font = G.LANGUAGES['en-us'].font, colours = { G.C.BLUE }, shadow = true, rotate = true, scale = 1.9 * scale }), id = 'hand_UI_count' } },
                }},
              }},
              { n = G.UIT.C, config = { minw = spacing }, nodes = {} },
              { n = G.UIT.C, config = { align = "cm", padding = 0.05, minw = col_w, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = "cm", minh = 0.3, maxw = col_w - 0.15 }, nodes = {
                  { n = G.UIT.T, config = { text = localize('k_hud_discards'), scale = 0.85 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                }},
                { n = G.UIT.R, config = { align = "cm" }, nodes = {
                  { n = G.UIT.R, config = { align = "cm", r = 0.1, minw = col_w - 0.25, colour = temp_col2 }, nodes = {
                    { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME.current_round, ref_value = 'discards_left' } }, font = G.LANGUAGES['en-us'].font, colours = { G.C.RED }, shadow = true, rotate = true, scale = 1.9 * scale }), id = 'discard_UI_count' } },
                  }},
                }},
              }},
            }},
            { n = G.UIT.R, config = { minh = spacing }, nodes = {} },
            { n = G.UIT.R, config = { align = "cm" }, nodes = {
              { n = G.UIT.C, config = { align = "cm", padding = 0.05, minw = full_w, minh = 0.82, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = "cm" }, nodes = {
                  { n = G.UIT.C, config = { align = "cm", r = 0.1, minw = full_w - 0.25, minh = 0.72, colour = temp_col2 }, nodes = {
                    { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME, ref_value = 'dollars', prefix = localize('$') } }, maxw = 2.0, colours = { G.C.MONEY }, font = G.LANGUAGES['en-us'].font, shadow = true, spacing = 2, bump = true, scale = 2.0 * scale }), id = 'dollar_text_UI' } },
                  }},
                }},
              }},
            }},
            { n = G.UIT.R, config = { minh = spacing }, nodes = {} },
            { n = G.UIT.R, config = { align = "cm" }, nodes = {
              { n = G.UIT.C, config = { id = 'hud_ante', align = "cm", padding = 0.05, minw = col_w, minh = 0.85, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = "cm", minh = 0.3, maxw = col_w - 0.15 }, nodes = {
                  { n = G.UIT.T, config = { text = localize('k_ante'), scale = 0.85 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                }},
                { n = G.UIT.R, config = { align = "cm", r = 0.1, minw = col_w - 0.25, colour = temp_col2 }, nodes = {
                  { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME.round_resets, ref_value = 'ante' } }, colours = { G.C.IMPORTANT }, shadow = true, font = G.LANGUAGES['en-us'].font, scale = 1.9 * scale }), id = 'ante_UI_count' } },
                  { n = G.UIT.T, config = { text = " ", scale = 0.3 * scale } },
                  { n = G.UIT.T, config = { text = "/ ", scale = 0.7 * scale, colour = G.C.WHITE, shadow = true } },
                  { n = G.UIT.T, config = { ref_table = G.GAME, ref_value = 'win_ante', scale = scale, colour = G.C.WHITE, shadow = true } },
                }},
              }},
              { n = G.UIT.C, config = { minw = spacing }, nodes = {} },
              { n = G.UIT.C, config = { align = "cm", padding = 0.05, minw = col_w, minh = 0.85, colour = temp_col, emboss = 0.05, r = 0.1 }, nodes = {
                { n = G.UIT.R, config = { align = "cm", maxw = col_w - 0.15 }, nodes = {
                  { n = G.UIT.T, config = { text = localize('k_round'), minh = 0.3, scale = 0.85 * scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                }},
                { n = G.UIT.R, config = { align = "cm", r = 0.1, minw = col_w - 0.25, colour = temp_col2, id = 'row_round_text' }, nodes = {
                  { n = G.UIT.O, config = { object = DynaText({ string = { { ref_table = G.GAME, ref_value = 'round' } }, colours = { G.C.IMPORTANT }, shadow = true, scale = 1.9 * scale }), id = 'round_UI_count' } },
                }},
              }},
            }},
          }},
        },
      }

      return {
        n = G.UIT.ROOT,
        config = { align = "cm", padding = 0.03, colour = G.C.UI.TRANSPARENT_DARK },
        nodes = {
          { n = G.UIT.R, config = { align = "cm", padding = 0.05, colour = G.C.DYN_UI.MAIN, r = 0.1 }, nodes = {
            { n = G.UIT.R, config = { align = "cm", colour = temp_col2, r = 0.1, minh = 30, padding = 0.08 }, nodes = {
              { n = G.UIT.R, config = { align = "cm", minh = 0.15 }, nodes = {} },
              { n = G.UIT.R, config = { align = "cm", id = 'row_blind', minw = 1, minh = 3.45 }, nodes = {} },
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

  local function rebuild_hud_if_needed(mobile_mode)
    if not G or G.STAGE ~= G.STAGES.RUN then return end

    if G.buttons and G.__atb_buttons_mobile ~= mobile_mode
       and type(create_UIBox_buttons) == 'function' and UIBox and G.hand
       and type(G.buttons.get_UIE_by_ID) == 'function' then
      local was_visible = G.buttons.states and G.buttons.states.visible
      pcall(G.buttons.remove, G.buttons)
      G.buttons = UIBox{
        definition = create_UIBox_buttons(),
        config = {
          align = 'bm',
          offset = { x = 0, y = mobile_mode and 0.44 or 0.3 },
          major = G.hand,
          bond = 'Weak',
        },
      }
      if G.buttons and G.buttons.states and was_visible ~= nil then
        G.buttons.states.visible = was_visible
      end
    end

    if not G.HUD then return end
    if G.__atb_hud_mobile == mobile_mode then return end
    if type(create_UIBox_HUD) ~= 'function' or not UIBox then return end
    local test_hud = G.HUD
    if type(test_hud.get_UIE_by_ID) ~= 'function' then return end

    local old_blind_offset_y = (G.HUD_blind and G.HUD_blind.alignment and G.HUD_blind.alignment.offset and G.HUD_blind.alignment.offset.y) or -10
    pcall(G.HUD.remove, G.HUD)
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
      if type(G.deck.children.view_deck.remove) == 'function' then
        pcall(G.deck.children.view_deck.remove, G.deck.children.view_deck)
      end
      G.deck.children.view_deck = nil
    end
  end

  function ATB_APPLY_MOBILE_LAYOUT()
    if not G or not G.window_prev or not G.TILESIZE or not G.TILESCALE then return end
    local w = G.__atb_win_w or (love.graphics and love.graphics.getWidth and love.graphics.getWidth()) or G.window_prev.w
    local h = G.__atb_win_h or (love.graphics and love.graphics.getHeight and love.graphics.getHeight()) or G.window_prev.h
    if not w or not h or w <= 0 or h <= 0 then return end

    local unit_px = G.TILESIZE * G.TILESCALE
    if unit_px <= 0 then return end
    local safe_left_px = get_safe_side_insets()
    local hud_safe_shift = math.max(0, (safe_left_px or 0) / unit_px)
    local vis_w = w / unit_px
    local mobile_mode = is_mobile_mode()
    local wide_mobile = mobile_mode and vis_w > 22.8

    sync_mobile_ergonomics(mobile_mode)
    rebuild_hud_if_needed(mobile_mode)

    local prev_dims = {}
    for _, area in ipairs({G.hand, G.jokers, G.consumeables, G.deck}) do
      if area and area.T then
        prev_dims[area] = { w = area.T.w, h = area.T.h }
      end
    end

    if wide_mobile then
      local extra_w = math.max(0, math.min(vis_w - 22.1, 5.5))
      local left_shift = extra_w * 0.39
      local right_shift = extra_w * 0.40

      -- Expand spatial hit-test bounds so shifted HUD (left) and deck (right) stay clickable.
      G.DRAW_HASH_BUFF = math.max(2, math.ceil(math.max(left_shift, right_shift)) + 3)

      if G.STAGE == G.STAGES.RUN then
        if G.HUD and G.HUD.alignment and G.HUD.alignment.offset then
          G.HUD.alignment.offset.x = -0.7 - left_shift + hud_safe_shift
          safe_call(G.HUD, 'align_to_major')
          safe_call(G.HUD, 'recalculate')
          safe_call(G.HUD_blind, 'align_to_major')
        end

        local play_left = 4.86 - left_shift
        if G.deck and G.deck.T then
          G.deck.T.h = 1.12 * G.CARD_H
          G.deck.T.x = G.TILE_W + right_shift - G.deck.T.w - 0.35
          G.deck.T.y = G.TILE_H - G.deck.T.h - 0.30
        end

        if G.hand and G.hand.T then
          local deck_x = (G.deck and G.deck.T and G.deck.T.x) or (G.TILE_W + right_shift - 2.6)
          local hand_right = deck_x - 0.45
          local base_hand_w = 6 * G.CARD_W
          G.hand.T.w = math.min(base_hand_w + extra_w * 0.70, math.max(base_hand_w, hand_right - play_left))
          G.hand.T.x = play_left + (hand_right - play_left - G.hand.T.w) * 0.5
          G.hand.T.y = G.TILE_H - G.hand.T.h - 1.60
        end

        if G.play and G.play.T and G.hand and G.hand.T then
          G.play.T.w = 5.3 * G.CARD_W + extra_w * 0.23
          G.play.T.x = G.hand.T.x + (G.hand.T.w - G.play.T.w) * 0.5
          G.play.T.y = G.hand.T.y - 3.55
        end

        if G.jokers and G.jokers.T then
          local top_right = G.TILE_W + right_shift - 0.9
          local top_avail = math.max(14.95, top_right - play_left)
          G.jokers.T.w = math.min(4.9 * G.CARD_W + extra_w * 0.48, top_avail * 0.66)
          G.jokers.T.x = play_left - 0.05
          G.jokers.T.y = 0

          if G.consumeables and G.consumeables.T then
            local base_cons_w = 2.3 * G.CARD_W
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
          G.HUD.alignment.offset.x = -0.7 + hud_safe_shift
          safe_call(G.HUD, 'align_to_major')
          safe_call(G.HUD, 'recalculate')
          safe_call(G.HUD_blind, 'align_to_major')
        end

        if G.hand and G.hand.T then
          G.hand.T.w = 6 * G.CARD_W
          G.hand.T.x = G.TILE_W - G.hand.T.w - 2.85
          G.hand.T.y = G.TILE_H - G.hand.T.h - (mobile_mode and 1.60 or 0)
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
          if mobile_mode then
            G.deck.T.h = 1.12 * G.CARD_H
            G.deck.T.x = G.TILE_W - G.deck.T.w - 0.5
            G.deck.T.y = G.TILE_H - G.deck.T.h - 0.30
          else
            G.deck.T.h = 0.95 * G.CARD_H
            G.deck.T.x = G.TILE_W - G.deck.T.w - 0.5
            G.deck.T.y = G.TILE_H - G.deck.T.h
          end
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

    -- Rebuild area_uibox frames/count labels (e.g. 44/52, 8/8) whenever an area's size changes.
    for area, prev in pairs(prev_dims) do
      if area.T and (math.abs(area.T.w - prev.w) > 1e-4 or math.abs(area.T.h - prev.h) > 1e-4) then
        reset_area_uibox(area)
      end
    end

    if mobile_mode and G.deck and G.deck.children and G.deck.children.view_deck then
      if type(G.deck.children.view_deck.remove) == 'function' then
        pcall(G.deck.children.view_deck.remove, G.deck.children.view_deck)
      end
      G.deck.children.view_deck = nil
    end

    sync_cards_scale(mobile_mode and MOBILE_CARD_VISUAL_SCALE or DESKTOP_CARD_VISUAL_SCALE)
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
    local mobile_narrow = (ratio < G.window_prev.orig_ratio) and (is_mobile_mode() or w <= 900)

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
    if G.CANVAS and type(G.CANVAS.release) == 'function' then
      pcall(G.CANVAS.release, G.CANVAS)
    end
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

-- ---------------------------------------------------------------------------
-- Performance hot-path rewrites (Lua-level, semantics preserved).
-- fengari spends most of its time in repeated nested table lookups and native
-- call dispatch, so these heavily-called functions cache tables in locals and
-- batch transform calls into a single JS native call.
-- ---------------------------------------------------------------------------
do
  local abs, sqrt, sin, floor, max, min = math.abs, math.sqrt, math.sin, math.floor, math.max, math.min
  local str_find = string.find
  local J = __js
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

  function Moveable:glue_to_major(major)
    local T = major.T
    self.T = T
    local VT, mVT = self.VT, major.VT
    VT.x = mVT.x + (0.5 * (1 - mVT.w / T.w) * T.w)
    VT.y, VT.w, VT.h, VT.r, VT.scale = mVT.y, mVT.w, mVT.h, mVT.r, mVT.scale
    self.pinch = major.pinch
    self.shadow_parrallax = major.shadow_parrallax
  end

  function Moveable:move_juice(dt)
    local juice = self.juice
    if not juice or juice.handled_elsewhere then return end
    local now = G.TIMERS.REAL
    if juice.end_time < now then self.juice = nil; return end
    local start = juice.start_time
    local span = juice.end_time - start
    local ratio = (juice.end_time - now) / span
    local r2 = ratio * ratio
    local r3 = r2 * ratio
    if r2 < 0 then r2 = 0 end
    if r3 < 0 then r3 = 0 end
    juice.scale = juice.scale_amt * sin(50.8 * (now - start)) * r3
    juice.r = juice.r_amt * sin(40.8 * (now - start)) * r2
  end

  function Moveable:move_xy(dt)
    local T, VT, vel = self.T, self.VT, self.velocity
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
      vx = vx + dvx
      vy = vy + dvy
      if abs(vx - tx) < 0.01 and abs(dvx) < 0.01 then vx = tx; dvx = 0 end
      if abs(vy - ty) < 0.01 and abs(dvy) < 0.01 then vy = ty; dvy = 0 end
      VT.x, VT.y = vx, vy
      vel.x, vel.y = dvx, dvy
    end
  end

  function Moveable:move_r(dt, vel)
    local T, VT = self.T, self.VT
    local juice = self.juice
    local des_r = T.r + 0.015 * vel.x / dt + (juice and juice.r * 2 or 0)
    if des_r ~= VT.r or abs(vel.r) > 0.001 then
      self.STATIONARY = false
      local exr = G.exp_times.r
      vel.r = exr * vel.r + (1 - exr) * (des_r - VT.r)
      VT.r = VT.r + vel.r
    end
    if abs(VT.r - T.r) < 0.001 and abs(vel.r) < 0.001 then VT.r = T.r; vel.r = 0 end
  end

  function Moveable:move_scale(dt)
    local T, VT, vel = self.T, self.VT, self.velocity
    local zoom = self.zoom
    local js = self.juice
    local extra = 0
    if zoom then
      local st = self.states
      if st.drag.is then extra = extra + 0.1 end
      if st.hover.is then extra = extra + 0.05 end
    end
    if js then extra = extra + (js.scale or 0) end
    local des = T.scale + extra
    if des ~= VT.scale or abs(vel.scale) > 0.001 then
      self.STATIONARY = false
      local exs = G.exp_times.scale
      vel.scale = exs * vel.scale + (1 - exs) * (des - VT.scale)
      VT.scale = VT.scale + vel.scale
    end
  end

  function Moveable:move_wh(dt)
    local T, VT, pinch = self.T, self.VT, self.pinch
    local px, py = pinch.x, pinch.y
    if (T.w ~= VT.w and not px) or (T.h ~= VT.h and not py)
       or (VT.w > 0 and px) or (VT.h > 0 and py) then
      self.STATIONARY = false
      local step = 8 * dt
      local w = VT.w + step * (px and -1 or 1) * T.w
      local h = VT.h + step * (py and -1 or 1) * T.h
      local tw, th = T.w, T.h
      if w > tw then w = tw end
      if w < 0 then w = 0 end
      if h > th then h = th end
      if h < 0 then h = 0 end
      VT.w, VT.h = w, h
    end
  end

  function Moveable:calculate_parrallax()
    local room = G.ROOM
    if not room then return end
    local rt = room.T
    local T = self.T
    self.shadow_parrallax.x = (T.x + T.w * 0.5 - rt.w * 0.5) / (rt.w * 0.5) * 1.5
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

    -- Inline the common "alignment unchanged" early-out of align_to_major().
    local al = self.alignment
    local po, of = al.prev_offset, al.offset
    local changed_align = (al.type ~= al.prev_type) or (po.x ~= of.x) or (po.y ~= of.y)
    if changed_align then self:align_to_major() end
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

      -- Stationary fast path: no active juice/hover/drag/pinch/alignment-clamp and all
      -- transforms are already settled. Skipping all the easing math is a huge win in fengari.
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
        if rw then
          if self.__atb_px ~= T.x or self.__atb_pw ~= T.w or self.__atb_rw ~= rw then
            local half = rw * 0.5
            self.shadow_parrallax.x = (T.x + T.w * 0.5 - half) / half * 1.5
            self.__atb_px, self.__atb_pw, self.__atb_rw = T.x, T.w, rw
          end
        end
        self.NEW_ALIGNMENT = false
        return
      end

      -- move_juice
      local juice = self.juice
      if juice and not juice.handled_elsewhere then
        local now = G.TIMERS.REAL
        local jend = juice.end_time
        if jend < now then
          self.juice = nil
          juice = nil
        else
          local jstart = juice.start_time
          local span = jend - jstart
          local ratio = (jend - now) / span
          local r2 = ratio * ratio
          local r3 = r2 * ratio
          if r2 < 0 then r2 = 0 end
          if r3 < 0 then r3 = 0 end
          juice.scale = juice.scale_amt * sin(50.8 * (now - jstart)) * r3
          juice.r = juice.r_amt * sin(40.8 * (now - jstart)) * r2
        end
      end

      -- move_xy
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
        vx = vx + dvx
        vy = vy + dvy
        if abs(vx - tx) < 0.01 and abs(dvx) < 0.01 then vx = tx; dvx = 0 end
        if abs(vy - ty) < 0.01 and abs(dvy) < 0.01 then vy = ty; dvy = 0 end
        VT.x, VT.y = vx, vy
        vel.x, vel.y = dvx, dvy
      end

      -- move_r
      local des_r = T.r + 0.015 * vel.x / dt + (juice and juice.r * 2 or 0)
      if des_r ~= VT.r or abs(vel.r) > 0.001 then
        self.STATIONARY = false
        local exr = G.exp_times.r
        vel.r = exr * vel.r + (1 - exr) * (des_r - VT.r)
        VT.r = VT.r + vel.r
      end
      if abs(VT.r - T.r) < 0.001 and abs(vel.r) < 0.001 then VT.r = T.r; vel.r = 0 end

      -- move_scale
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

      -- move_wh
      local px, py = pinch.x, pinch.y
      if (T.w ~= VT.w and not px) or (T.h ~= VT.h and not py)
         or (VT.w > 0 and px) or (VT.h > 0 and py) then
        self.STATIONARY = false
        local step = 8 * dt
        local w = VT.w + step * (px and -1 or 1) * T.w
        local h = VT.h + step * (py and -1 or 1) * T.h
        local tw, th = T.w, T.h
        if w > tw then w = tw end
        if w < 0 then w = 0 end
        if h > th then h = th end
        if h < 0 then h = 0 end
        VT.w, VT.h = w, h
      end

      -- calculate_parrallax
      local rw = room_width_cache
      if rw then
        local half = rw * 0.5
        self.shadow_parrallax.x = (T.x + T.w * 0.5 - half) / half * 1.5
        self.__atb_px, self.__atb_pw, self.__atb_rw = T.x, T.w, rw
      end
    end

    if al and al.lr_clamp then
      local T, VT = self.T, self.VT
      local rw = G.ROOM.T.w
      if T.x < 0 then T.x = 0 end
      if VT.x < 0 then VT.x = 0 end
      if T.x + T.w > rw then T.x = rw - T.w end
      if VT.x + VT.w > rw then VT.x = rw - VT.w end
    end
    self.NEW_ALIGNMENT = false
  end

  -- prep_draw: single native call instead of 7 separate transform crossings
  function prep_draw(moveable, scale, rotate, offset)
    local VT = moveable.VT
    local lp = moveable.layered_parallax
    local par = moveable.parent
    local plp = par and par.layered_parallax
    local px = (lp and lp.x) or (plp and plp.x) or 0
    local py = (lp and lp.y) or (plp and plp.y) or 0
    if offset then px = px + offset.x; py = py + offset.y end
    local tile = G.TILESCALE * G.TILESIZE
    local vs = VT.scale
    J.prepDraw(tile,
      VT.x + VT.w * 0.5 + px,
      VT.y + VT.h * 0.5 + py,
      VT.r + (rotate or 0),
      -scale * VT.w * vs * 0.5,
      -scale * VT.h * vs * 0.5,
      vs * scale)
  end

  -- Node container transform: single native call, local tile factor
  function Node:translate_container()
    local container = self.container
    if container and container ~= self then
      local T = container.T
      local tile = G.TILESCALE * G.TILESIZE
      J.translateContainer(tile, T.w, T.h, T.r, T.x, T.y)
    end
  end

  -- Node:draw_boundingrect fast path when debugging is off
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
    if self.DEBUG_VALUE then
      love.graphics.setColor(1, 1, 0, 1)
      love.graphics.print((self.DEBUG_VALUE or ''), transform.w * G.TILESIZE, transform.h * G.TILESIZE, nil, 1 / G.TILESCALE)
    end
    love.graphics.setLineWidth(1 + (self.states.focus.is and 1 or 0))
    if self.states.collide.is then
      love.graphics.setColor(0, 1, 0, 0.3)
    else
      love.graphics.setColor(1, 0, 0, 0.3)
    end
    love.graphics.rectangle('fill', 0, 0, transform.w * G.TILESIZE, transform.h * G.TILESIZE)
    love.graphics.pop()
  end

  -- UIElement:update / draw_children local-variable fast paths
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

  -- Sprite:draw_shader: cache shader table/locals and batch uniform lookups
  function Sprite:draw_shader(_shader, _shadow_height, _send, _no_tilt, other_obj, ms, mr, mx, my, custom_shader, tilt_shadow)
    if G.SETTINGS.reduced_motion then _no_tilt = true end
    local _draw_major = self.role.draw_major or self
    local VT = self.VT
    local sp = _draw_major.shadow_parrallax
    if _shadow_height then
      VT.y = VT.y - sp.y * _shadow_height
      VT.x = VT.x - sp.x * _shadow_height
      VT.scale = VT.scale * (1 - 0.2 * _shadow_height)
    end

    local shader_name = _shader or 'dissolve'
    local shader = G.SHADERS[shader_name]
    local send = shader.send
    if custom_shader then
      if _send then
        for k, v in ipairs(_send) do
          send(shader, v.name, v.val or (v.func and v.func()) or v.ref_table[v.ref_value])
        end
      end
    elseif _shader == 'vortex' then
      send(shader, 'vortex_amt', G.TIMERS.REAL - (G.vortex_time or 0))
    else
      local ARGS = self.ARGS
      local prep = ARGS.prep_shader
      if not prep then prep = {}; ARGS.prep_shader = prep end
      local cursor_pos = prep.cursor_pos
      if not cursor_pos then cursor_pos = {}; prep.cursor_pos = cursor_pos end
      local tilt = _draw_major.tilt_var
      local cans = G.CANV_SCALE
      if tilt then
        cursor_pos[1] = tilt.mx * cans
        cursor_pos[2] = tilt.my * cans
      else
        local cp = G.CONTROLLER.cursor_position
        cursor_pos[1] = cp.x * cans
        cursor_pos[2] = cp.y * cans
      end

      send(shader, 'mouse_screen_pos', cursor_pos)
      send(shader, 'screen_scale', G.TILESCALE * G.TILESIZE * (_draw_major.mouse_damping or 1) * cans)
      send(shader, 'hovering', ((_shadow_height and not tilt_shadow) or _no_tilt) and 0 or (_draw_major.hover_tilt or 0) * (tilt_shadow or 1))
      send(shader, 'dissolve', math.abs(_draw_major.dissolve or 0))
      send(shader, 'time', 123.33412 * (_draw_major.ID / 1.14212 or 12.5123152) % 3000)

      send(shader, 'texture_details', self:get_pos_pixel())
      send(shader, 'image_details', self:get_image_dims())
      local dc = _draw_major.dissolve_colours
      if dc then
        send(shader, 'burn_colour_1', dc[1])
        send(shader, 'burn_colour_2', dc[2])
      else
        send(shader, 'burn_colour_1', G.C.CLEAR)
        send(shader, 'burn_colour_2', G.C.CLEAR)
      end
      send(shader, 'shadow', not not _shadow_height)
      if _send then send(shader, shader_name, _send) end
    end

    local gfx = love.graphics
    gfx.setShader(shader)
    if other_obj then
      self:draw_from(other_obj, ms, mr, mx, my)
    else
      self:draw_self()
    end
    gfx.setShader()

    if _shadow_height then
      VT.y = VT.y + sp.y * _shadow_height
      VT.x = VT.x + sp.x * _shadow_height
      VT.scale = VT.scale / (1 - 0.2 * _shadow_height)
    end
  end

  -- DynaText:draw with repeated table lookups hoisted
  function DynaText:draw()
    local children = self.children
    if children.particle_effect then children.particle_effect:draw() end

    local gfx = love.graphics
    local gdraw, gtranslate, gsetColor, gpop = gfx.draw, gfx.translate, gfx.setColor, gfx.pop
    local _prep_draw = prep_draw
    local entries = self.strings
    local str = entries[self.focused_string]
    local letters = str.letters
    local font = self.font
    local fs = font.FONTSCALE
    local tile = G.TILESIZE
    local ts = self.scale
    local cfg = self.config
    local dir = fs / tile
    local text_offset = self.text_offset
    local spacing = cfg.spacing
    local spacing_x = spacing and spacing * dir or 0

    if self.shadow then
      _prep_draw(self, 1)
      gtranslate(str.W_offset + text_offset.x * dir, str.H_offset + text_offset.y * dir)
      if spacing then gtranslate(spacing_x, 0) end
      local sc = cfg.shadow_colour
      if sc then
        gsetColor(sc)
      else
        gsetColor(0, 0, 0, 0.3 * self.colours[1][4])
      end
      local shp = self.shadow_parrallax
      local shx, shy = shp.x, shp.y
      local min_cycle = cfg.min_cycle_time
      for k, letter in ipairs(letters) do
        local real_pop_in = (min_cycle == 0 and 1 or letter.pop_in) * ts * dir
        local dims = letter.dims
        local dx, dy = dims.x, dims.y
        local loff = letter.offset
        gdraw(letter.letter,
          0.5 * (dx - loff.x) * dir - shx * ts / tile,
          0.5 * dy * dir - shy * ts / tile,
          letter.r or 0,
          real_pop_in,
          real_pop_in,
          0.5 * dx / ts,
          0.5 * dy / ts)
        gtranslate(dx * dir, 0)
      end
      gpop()
    end

    _prep_draw(self, 1)
    gtranslate(str.W_offset + text_offset.x * dir, str.H_offset + text_offset.y * dir)
    if spacing then gtranslate(spacing_x, 0) end
    local ARGS = self.ARGS
    local sn = ARGS.draw_shadow_norm
    if not sn then sn = {}; ARGS.draw_shadow_norm = sn end
    local shp = self.shadow_parrallax
    local sx, sy = shp.x, shp.y
    local norm = math.sqrt(sy * sy + sx * sx)
    local snx, sny = sx / norm * dir, sy / norm * dir
    sn.x, sn.y = snx, sny

    local colours = self.colours
    local ncol = #colours
    local min_cycle = cfg.min_cycle_time
    for k, letter in ipairs(letters) do
      local real_pop_in = min_cycle == 0 and 1 or letter.pop_in
      local col = letter.prefix or letter.suffix or letter.colour or colours[k % ncol + 1]
      gsetColor(col)
      local dims = letter.dims
      local dx, dy = dims.x, dims.y
      local loff = letter.offset
      local sc = real_pop_in * letter.scale * ts * dir
      gdraw(letter.letter,
        0.5 * (dx - loff.x) * dir + snx,
        0.5 * (dy - loff.y) * dir + sny,
        letter.r or 0,
        sc, sc,
        0.5 * dx / ts,
        0.5 * dy / ts)
      gtranslate(dx * dir, 0)
    end
    gpop()

    add_to_drawhash(self)
    self:draw_boundingrect()
  end

  -- UIElement:draw_self with hot table aliases cached in locals
  function UIElement:draw_self()
      local config, states, UIT = self.config, self.states, self.UIT
      local VT, ARGS = self.VT, self.ARGS
      local gfx = love.graphics
      local tile, tilescale = G.TILESIZE, G.TILESCALE
      local now = G.TIMERS.REAL
      local shadows_on = G.SETTINGS.GRAPHICS.shadows == 'On'
      local shadow_parrallax, layered_parallax = self.shadow_parrallax, self.layered_parallax
    local button, button_UIE = config.button, config.button_UIE
    local cfg_colour = config.colour
    local lang_font = config.lang and config.lang.font
    local GC = G.C
    local hovered, focused = states.hover.is, states.focus.is
    local collide_can = states.collide.can
      if not states.visible then 
          if config.force_focus then add_to_drawhash(self) end
          return
      end

      if config.force_focus or config.force_collision or button_UIE or button or collide_can then
          add_to_drawhash(self)
      end

      local button_active = true
      local parallax_dist = 1.5
      local button_being_pressed = false

      if (button or button_UIE) then        
          layered_parallax.x = ((self.parent and self.parent ~= self.UIBox and self.parent.layered_parallax.x or 0) + (config.shadow and 0.4*shadow_parrallax.x or 0)/tile)
          layered_parallax.y = ((self.parent and self.parent ~= self.UIBox and self.parent.layered_parallax.y or 0) + (config.shadow and 0.4*shadow_parrallax.y or 0)/tile)
            
          if button and ((self.last_clicked and self.last_clicked > now - 0.1) or ((button and (hovered or states.drag.is))
              and G.CONTROLLER.is_cursor_down)) then
                  layered_parallax.x = layered_parallax.x - parallax_dist*shadow_parrallax.x/tile*(config.button_dist or 1)
                  layered_parallax.y = layered_parallax.y - parallax_dist*shadow_parrallax.y/tile*(config.button_dist or 1)
                  parallax_dist = 0
                  button_being_pressed = true
          end

          if button_UIE and not button_UIE.config.button then button_active = false end
      end
      if cfg_colour[4] > 0.01 then
          if UIT == G.UIT.T and config.scale then 
              ARGS.text_parallax = ARGS.text_parallax or {}
              ARGS.text_parallax.sx = -shadow_parrallax.x*0.5/(config.scale*lang_font.FONTSCALE)
              ARGS.text_parallax.sy = -shadow_parrallax.y*0.5/(config.scale*lang_font.FONTSCALE)

              if (button_UIE and button_active) or (not button_UIE and config.shadow and shadows_on) then 
                  prep_draw(self, 0.97)
                  if config.vert then gfx.translate(0,VT.h); gfx.rotate(-math.pi/2) end
                  if (config.shadow or (button_UIE and button_active)) and shadows_on then
                      gfx.setColor(0, 0, 0, 0.3*cfg_colour[4])
                      gfx.draw(
                          config.text_drawable,
                          (lang_font.TEXT_OFFSET.x + (config.vert and -ARGS.text_parallax.sy or ARGS.text_parallax.sx))*(config.scale or 1)*lang_font.FONTSCALE/tile,
                          (lang_font.TEXT_OFFSET.y + (config.vert and ARGS.text_parallax.sx or ARGS.text_parallax.sy))*(config.scale or 1)*lang_font.FONTSCALE/tile,
                          0,
                          (config.scale)*lang_font.squish*lang_font.FONTSCALE/tile,
                          (config.scale)*lang_font.FONTSCALE/tile
                      )
                  end
                  gfx.pop()
              end

              prep_draw(self, 1)
              if config.vert then gfx.translate(0,VT.h); gfx.rotate(-math.pi/2) end
              if not button_active then
                  gfx.setColor(GC.UI.TEXT_INACTIVE)
              else
                  gfx.setColor(cfg_colour)
              end
              gfx.draw(
                  config.text_drawable,
                  lang_font.TEXT_OFFSET.x*(config.scale)*lang_font.FONTSCALE/tile,
                  lang_font.TEXT_OFFSET.y*(config.scale)*lang_font.FONTSCALE/tile,
                  0,
                  (config.scale)*lang_font.squish*lang_font.FONTSCALE/tile,
                  (config.scale)*lang_font.FONTSCALE/tile
              )
              gfx.pop()
          elseif UIT == G.UIT.B or UIT == G.UIT.C or UIT == G.UIT.R or UIT == G.UIT.ROOT then
              prep_draw(self, 1)
              gfx.scale(1/(tile))
              if config.shadow and shadows_on then
                  gfx.scale(0.98)
                  if config.shadow_colour then
                      gfx.setColor(config.shadow_colour)
                  else 
                      gfx.setColor(0,0,0,0.3*cfg_colour[4])
                  end
                  if config.r and VT.w > 0.01 then 
                      self:draw_pixellated_rect('shadow', parallax_dist)
                  else
                      gfx.rectangle('fill', -shadow_parrallax.x*parallax_dist, -shadow_parrallax.y*parallax_dist, VT.w*tile, VT.h*tile)
                  end
                  gfx.scale(1/0.98)
              end
            
              gfx.scale(button_being_pressed and 0.985 or 1)
              if config.emboss then 
                  gfx.setColor(darken(cfg_colour, hovered and 0.5 or 0.3, true))
                  self:draw_pixellated_rect('emboss', parallax_dist, config.emboss)
              end
              local collided_button = button_UIE or self
              ARGS.button_colours = ARGS.button_colours or {}
              ARGS.button_colours[1] = config.button_delay and mix_colours(cfg_colour, GC.L_BLACK, 0.5) or cfg_colour
              ARGS.button_colours[2] = (((collided_button.config.hover and collided_button.states.hover.is) or (collided_button.last_clicked and collided_button.last_clicked > now - 0.1)) and GC.UI.HOVER or nil)
              for k, v in ipairs(ARGS.button_colours) do
                  gfx.setColor(v)
                  if config.r and VT.w > 0.01 then 
                      if config.button_delay then 
                          gfx.setColor(GC.GREY)
                          self:draw_pixellated_rect('fill', parallax_dist)
                          gfx.setColor(v)
                          self:draw_pixellated_rect('fill', parallax_dist, nil, config.button_delay_progress)
                      elseif config.progress_bar then
                          gfx.setColor(config.progress_bar.empty_col or GC.GREY)
                          self:draw_pixellated_rect('fill', parallax_dist)
                          gfx.setColor(config.progress_bar.filled_col or GC.BLUE)
                          self:draw_pixellated_rect('fill', parallax_dist, nil, config.progress_bar.ref_table[config.progress_bar.ref_value]/config.progress_bar.max)
                      else
                          self:draw_pixellated_rect('fill', parallax_dist)
                      end
                  else
                      gfx.rectangle('fill', 0,0, VT.w*tile, VT.h*tile)
                  end
              end
              gfx.pop()
          elseif UIT == G.UIT.O and config.object then
              --Draw the outline for highlighted objext
              if config.focus_with_object and config.object.states.focus.is then 
                  self.object_focus_timer = self.object_focus_timer or now
                  local lw = 50*math.max(0, self.object_focus_timer - now + 0.3)^2
                  prep_draw(self, 1)
                  gfx.scale((1)/(tile))
                  gfx.setLineWidth(lw + 1.5)
                  gfx.setColor(adjust_alpha(GC.WHITE, 0.2*lw, true))
                  self:draw_pixellated_rect('fill', parallax_dist)
                  gfx.setColor(cfg_colour[4] > 0 and mix_colours(GC.WHITE, cfg_colour, 0.8) or GC.WHITE)
                  self:draw_pixellated_rect('line', parallax_dist)
                  gfx.pop()
              else
                  self.object_focus_timer = nil
              end
              config.object:draw()
          end
      end
    
      --Draw the outline of the object
      if config.outline and config.outline_colour[4] > 0.01 then
          if config.outline then      
              prep_draw(self, 1)
              gfx.scale(1/(tile))
              gfx.setLineWidth(config.outline)
              if config.line_emboss then 
                  gfx.setColor(darken(config.outline_colour, hovered and 0.5 or 0.3, true))
                  self:draw_pixellated_rect('line_emboss', parallax_dist, config.line_emboss)
              end
              gfx.setColor(config.outline_colour)
              if config.r and VT.w > 0.01 then 
                  self:draw_pixellated_rect('line', parallax_dist)
              else
                  gfx.rectangle('line', 0,0, VT.w*tile, VT.h*tile)
              end
              gfx.pop()
          end
      end

      --Draw the outline for highlighted buttons
      if focused then 
          self.focus_timer = self.focus_timer or now
          local lw = 50*math.max(0, self.focus_timer - now + 0.3)^2
          prep_draw(self, 1)
          gfx.scale((1)/(tile))
          gfx.setLineWidth(lw + 1.5)
          gfx.setColor(adjust_alpha(GC.WHITE, 0.2*lw, true))
          self:draw_pixellated_rect('fill', parallax_dist)
          gfx.setColor(cfg_colour[4] > 0 and mix_colours(GC.WHITE, cfg_colour, 0.8) or GC.WHITE)
          self:draw_pixellated_rect('line', parallax_dist)
          gfx.pop()
      else
          self.focus_timer = nil
      end

      --Draw the 'chosen triangle'
      if config.chosen then 
          prep_draw(self, 0.98)
          gfx.scale(1/(tile))
          if config.shadow and shadows_on then
              gfx.setColor(0,0,0,0.3*cfg_colour[4])
              gfx.polygon("fill", get_chosen_triangle_from_rect(layered_parallax.x - shadow_parrallax.x*parallax_dist*0.5, layered_parallax.y - shadow_parrallax.y*parallax_dist*0.5, VT.w*tile, VT.h*tile, config.chosen == 'vert'))
          end
          gfx.pop()

          prep_draw(self, 1)
          gfx.scale(1/(tile))
          gfx.setColor(GC.RED)
          gfx.polygon("fill", get_chosen_triangle_from_rect(layered_parallax.x, layered_parallax.y, VT.w*tile, VT.h*tile, config.chosen == 'vert'))
          gfx.pop()
      end
      self:draw_boundingrect()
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
