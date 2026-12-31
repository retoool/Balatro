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

-- Mobile ergonomics: forgiving tap tolerance and optional built-in 1.5x card description scaling.
if ATB_IS_MOBILE and ATB_IS_MOBILE() then
  G.MIN_CLICK_DIST = 1.4
  G.F_MOBILE_UI = (ATB_MOBILE_BIG_TEXT and ATB_MOBILE_BIG_TEXT()) or false
end

-- Override love.resize so portrait phones and square Huawei foldable inner screens (w/h < 1,
-- e.g. Mate X5 2224x2496) keep their real height instead of clamping h = w.
do
  local function safe_recalc(obj)
    if obj and type(obj.recalculate) == 'function' then
      pcall(obj.recalculate, obj)
    end
  end

  function love.resize(w, h)
    if not w or not h or w <= 0 or h <= 0 then return end
    if not G or not G.window_prev then return end

    if w / h < G.window_prev.orig_ratio then
      G.TILESCALE = G.window_prev.orig_scale * w / G.window_prev.w
    else
      G.TILESCALE = G.window_prev.orig_scale * h / G.window_prev.h
    end

    if G.ROOM then
      G.ROOM.T.w = G.TILE_W
      G.ROOM.T.h = G.TILE_H
      if G.ROOM_ATTACH then
        G.ROOM_ATTACH.T.w = G.TILE_W
        G.ROOM_ATTACH.T.h = G.TILE_H
      end

      if w / h < G.window_prev.orig_ratio then
        G.ROOM.T.x = G.ROOM_PADDING_W
        G.ROOM.T.y = (h / (G.TILESIZE * G.TILESCALE) - (G.ROOM.T.h + G.ROOM_PADDING_H)) / 2 + G.ROOM_PADDING_H / 2
      else
        G.ROOM.T.y = G.ROOM_PADDING_H
        G.ROOM.T.x = (w / (G.TILESIZE * G.TILESCALE) - (G.ROOM.T.w + G.ROOM_PADDING_W)) / 2 + G.ROOM_PADDING_W / 2
      end

      G.ROOM_ORIG = {
        x = G.ROOM.T.x,
        y = G.ROOM.T.y,
        r = G.ROOM.T.r
      }

      safe_recalc(G.buttons)
      safe_recalc(G.HUD)
      safe_recalc(G.OVERLAY_MENU)
      safe_recalc(G.SPLASH_LOGO)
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
  end
end

-- Helpers callable from JS (mobile toolbar, tabletop deck, Android lifecycle & back key).
function ATB_SET_MOBILE_UI(v)
  if G then G.F_MOBILE_UI = not not v end
end

function ATB_UNHIGHLIGHT_HAND()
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
