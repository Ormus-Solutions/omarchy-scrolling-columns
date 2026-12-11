-- ormus.scrolling-columns
-- One, two, or three scrolling columns fill the screen. A further tiled
-- window stacks in the focused column. Closing a column walks back to
-- thirds, halves, or one full column. Four or more columns are left alone.
-- A window dragged in from another monitor uses that same ladder, and the
-- monitor it left walks back the same way a close does.
-- Super+F fills a split column first, then the monitor.

-- Columns are inferred from window x. Hyprland does not expose a column id.
-- A new tiled window on a scrolling workspace equalizes 1, 2, or 3 columns.
-- Past that it is consumed into the column that had focus. Closing a column
-- walks that ladder back. A row that already has four or more columns is
-- not resized.

local focus_hist = {}
-- Highest column count seen on a scrolling workspace. Close uses the
-- window's own x, but this is the fallback when that position is gone.
local column_seen = {}
-- Workspace a tiled window last occupied. A drag fires move, not open,
-- and by then the window is already on the destination.
local window_home = {}
local arrange_hold = 0
-- Split column promoted to its own tile, then to the monitor.
-- Native fullscreen would expel the window into a new column instead.
local column_zoom = nil
-- Unsplit column covered with the default fullscreen handler. The scrolling
-- handler widens that column and leaves the side columns off the tape.
local row_cover = nil

local function pos_x(win)
  local at = win and win.at
  if type(at) ~= "table" then
    return 0
  end
  if at.x ~= nil then
    return at.x
  end
  return at[1] or 0
end

local function pos_y(win)
  local at = win and win.at
  if type(at) ~= "table" then
    return 0
  end
  if at.y ~= nil then
    return at.y
  end
  return at[2] or 0
end

local function tiled_on(ws, ignore)
  local found = {}
  for _, win in ipairs(ws:get_windows() or {}) do
    if win.mapped and not win.floating and not win.hidden and win.address ~= ignore then
      table.insert(found, win)
    end
  end
  return found
end

local function columns_of(ws, ignore)
  local windows = tiled_on(ws, ignore)
  table.sort(windows, function(a, b)
    return pos_x(a) < pos_x(b)
  end)
  local cols = {}
  for _, win in ipairs(windows) do
    local col = cols[#cols]
    if col and math.abs(pos_x(col[1]) - pos_x(win)) < 48 then
      table.insert(col, win)
    else
      table.insert(cols, { win })
    end
  end
  return cols
end

local function column_index(cols, addr)
  if not addr then
    return nil
  end
  for i, col in ipairs(cols) do
    for _, win in ipairs(col) do
      if win.address == addr then
        return i
      end
    end
  end
  return nil
end

local function focus_addr(addr)
  if not addr or addr == "" then
    return false
  end
  hl.dispatch(hl.dsp.focus({ window = "address:" .. addr }))
  local active = hl.get_active_window()
  return active ~= nil and active.address == addr
end

local function remember_home(win)
  if not win or not win.address or not win.workspace or win.workspace.special or win.floating then
    return
  end
  window_home[win.address] = win.workspace.id
end

local function note_focus(win)
  remember_home(win)
  if not win or not win.workspace or win.workspace.special then
    return
  end
  local id = win.workspace.id
  local addr = win.address
  if not id or not addr then
    return
  end
  local slot = focus_hist[id]
  if not slot then
    focus_hist[id] = { current = addr }
    return
  end
  if slot.current == addr then
    return
  end
  slot.previous = slot.current
  slot.current = addr
end

local function remember_columns(ws)
  if arrange_hold > 0 or not ws or not ws.id or ws.special or ws.tiled_layout ~= "scrolling" then
    return
  end
  local n = #columns_of(ws)
  local prev = column_seen[ws.id]
  if not prev or n >= prev then
    column_seen[ws.id] = n
  end
end

note_focus(hl.get_active_window())
for _, win in ipairs(hl.get_windows({ mapped = true }) or {}) do
  remember_home(win)
end
hl.on("window.active", function(win)
  note_focus(win)
  remember_columns(win and win.workspace)
end)

local function workspace_by_id(id)
  for _, ws in ipairs(hl.get_workspaces()) do
    if ws.id == id then
      return ws
    end
  end
  return nil
end

-- layout messages hit the monitor's active workspace. On dwindle,
-- colresize / consume / swapcol are errors and Hyprland toasts them.
local function layout_msg(ws, msg)
  if not ws or ws.tiled_layout ~= "scrolling" then
    return false
  end
  local active = hl.get_active_workspace()
  if not active or active.id ~= ws.id or active.tiled_layout ~= "scrolling" then
    return false
  end
  hl.dispatch(hl.dsp.layout(msg))
  return true
end

local function resize_all(ws, frac)
  local active = hl.get_active_workspace()
  local on_ws = active and active.id == ws.id
  local keep = hl.get_active_window()
  local keep_addr = keep and keep.address
  if not on_ws then
    local cols = columns_of(ws)
    local addr = cols[1] and cols[1][1] and cols[1][1].address
    if not addr or not focus_addr(addr) then
      return
    end
  end
  layout_msg(ws, "colresize all " .. frac)
  if not on_ws and keep_addr then
    local still = hl.get_window("address:" .. keep_addr)
    if still then
      focus_addr(keep_addr)
    end
  end
end

local function others_tiled(ws, addr)
  local n = 0
  for _, win in ipairs(tiled_on(ws)) do
    if win.address ~= addr then
      n = n + 1
    end
  end
  return n
end

-- consume pulls the next column into the focused one. Park the new
-- column on the target's right, focus the target, then consume.
-- Stop if a swap does not move it, so wrap cannot spin.
local function stack_into(ws, addr, target)
  if ws.tiled_layout ~= "scrolling" then
    return
  end
  for _ = 1, 8 do
    local cols = columns_of(ws)
    local new_i = column_index(cols, addr)
    local tgt_i = column_index(cols, target)
    if not new_i then
      return
    end
    if not tgt_i then
      if new_i <= 1 then
        return
      end
      tgt_i = new_i - 1
      local left = cols[tgt_i] and cols[tgt_i][1]
      target = left and left.address
      if not target then
        return
      end
    end
    if new_i == tgt_i then
      return
    end
    if new_i == tgt_i + 1 then
      local tgt = cols[tgt_i] and cols[tgt_i][1]
      local tgt_addr = tgt and tgt.address
      if not focus_addr(tgt_addr) then
        return
      end
      layout_msg(ws, "consume")
      focus_addr(addr)
      return
    end
    if not focus_addr(addr) then
      return
    end
    if new_i > tgt_i then
      layout_msg(ws, "swapcol l")
    else
      layout_msg(ws, "swapcol r")
    end
    -- The row scrolls with the focused column, so the window can sit at the
    -- same x after a swap. Its place in the row tells whether it moved.
    if column_index(columns_of(ws), addr) == new_i then
      return
    end
  end
end

-- consume adds a window at the bottom of the stack. Walk this one back down
-- to the place it had, counted from the top.
local function sink_to(ws, addr, index)
  if not index or index <= 1 then
    return
  end
  for _, col in ipairs(columns_of(ws)) do
    if column_index({ col }, addr) then
      table.sort(col, function(a, b)
        return pos_y(a) < pos_y(b)
      end)
      local at = nil
      for i, win in ipairs(col) do
        if win.address == addr then
          at = i
        end
      end
      local want = math.min(index, #col)
      if at and want > at and focus_addr(addr) then
        for _ = at + 1, want do
          hl.dispatch(hl.dsp.window.move({ direction = "d" }))
        end
      end
      return
    end
  end
end

local function holds(win, point)
  if not win or not point or type(win.size) ~= "table" then
    return false
  end
  local x, y = pos_x(win), pos_y(win)
  local w = win.size.x or win.size[1] or 0
  local h = win.size.y or win.size[2] or 0
  return point.x >= x and point.x <= x + w and point.y >= y and point.y <= y + h
end

local function hold_arrange(ms)
  arrange_hold = arrange_hold + 1
  hl.timer(function()
    arrange_hold = math.max(0, arrange_hold - 1)
  end, { timeout = ms, type = "oneshot" })
end

local function move_silent(win, workspace)
  if not win then
    return
  end
  hl.dispatch(hl.dsp.window.move({
    window = win,
    workspace = workspace,
    follow = false,
  }))
end

-- fit all also resets the scroll offset, so a shorter row cannot stay centered.
local function fill_row(ws)
  if not ws or ws.tiled_layout ~= "scrolling" then
    return
  end
  local cols = columns_of(ws)
  local n = #cols
  if n == 0 or n > 3 then
    return
  end
  for _, win in ipairs(tiled_on(ws)) do
    if (tonumber(win.fullscreen) or 0) >= 2 then
      return
    end
  end
  local active = hl.get_active_workspace()
  local on_ws = active and active.id == ws.id
  local keep = hl.get_active_window()
  local keep_addr = keep and keep.address
  if not on_ws then
    local addr = cols[1] and cols[1][1] and cols[1][1].address
    if not addr or not focus_addr(addr) then
      return
    end
  end
  layout_msg(ws, "fit all")
  if not on_ws and keep_addr then
    local still = hl.get_window("address:" .. keep_addr)
    if still then
      focus_addr(keep_addr)
    end
  end
  if ws.id then
    column_seen[ws.id] = #columns_of(ws)
  end
end

local function schedule_fit(id)
  hl.timer(function()
    if arrange_hold > 0 then
      return
    end
    local live = workspace_by_id(id)
    if not live or live.tiled_layout ~= "scrolling" then
      return
    end
    if #columns_of(live) > 3 then
      return
    end
    fill_row(live)
  end, { timeout = 80, type = "oneshot" })
end

-- Declared below. A new column is often not mapped, or not focused, on the
-- first tick. Giving up there leaves it at half the screen, so the third
-- column hangs off the monitor.
local schedule_arrange

local function arrange_open(addr, from_move, attempt)
  attempt = attempt or 0
  local function again()
    if attempt < 6 then
      schedule_arrange(addr, from_move, attempt + 1)
    end
  end
  if arrange_hold > 0 then
    again()
    return
  end
  local win = hl.get_window("address:" .. addr)
  if not win or not win.mapped or win.floating or win.hidden or not win.workspace then
    if win and not win.mapped and not win.floating and not win.hidden then
      again()
    end
    return
  end
  local ws = win.workspace
  if ws.special then
    return
  end
  if ws.tiled_layout ~= "scrolling" then
    -- A drag onto a dwindle workspace should not flip that workspace
    -- over to scrolling. Opening the first window there still does.
    if from_move or others_tiled(ws, addr) > 0 then
      return
    end
    hl.workspace_rule({
      workspace = tostring(ws.id),
      layout = "scrolling",
    })
    hl.exec_scheduled_prop_refresh_immediately()
    again()
    return
  end
  if not ws.id then
    return
  end
  local n = #columns_of(ws)
  if n <= 1 then
    column_seen[ws.id] = math.max(column_seen[ws.id] or 0, n)
    return
  end
  if n <= 3 then
    if not focus_addr(addr) then
      schedule_fit(ws.id)
      again()
      return
    end
    resize_all(ws, n == 2 and "0.5" or "0.333")
    focus_addr(addr)
    column_seen[ws.id] = n
    schedule_fit(ws.id)
    return
  end
  column_seen[ws.id] = n
  local slot = focus_hist[ws.id] or {}
  local target = slot.current
  if target == addr then
    target = slot.previous
  end
  stack_into(ws, addr, target)
  schedule_fit(ws.id)
end

schedule_arrange = function(addr, from_move, attempt)
  hl.timer(function()
    arrange_open(addr, from_move, attempt or 0)
  end, { timeout = 80, type = "oneshot" })
end

-- Other windows in the focused column, top to bottom, and the place the
-- focused one has among them, counted from the top. A group is one tile.
local function column_siblings(ws, addr)
  for _, col in ipairs(columns_of(ws)) do
    local hit = false
    local grouped = false
    for _, win in ipairs(col) do
      if win.group then
        grouped = true
      end
      if win.address == addr then
        hit = true
      end
    end
    if hit then
      if grouped or #col < 2 then
        return nil
      end
      table.sort(col, function(a, b)
        return pos_y(a) < pos_y(b)
      end)
      local mates = {}
      local index = nil
      for i, win in ipairs(col) do
        if win.address == addr then
          index = i
        elseif win.address then
          table.insert(mates, win.address)
        end
      end
      if #mates == 0 then
        return nil
      end
      return mates, index
    end
  end
  return nil
end

local function is_monitor_fullscreen(win)
  return win and ((tonumber(win.fullscreen) or 0) >= 2 or win.fullscreen == true)
end

local function set_fullscreen(win, action, layout_aware)
  local request = {
    window = win,
    mode = "fullscreen",
    action = action,
  }
  if layout_aware ~= nil then
    request.layout_aware = layout_aware
  end
  hl.dispatch(hl.dsp.window.fullscreen(request))
end

-- Put the parked windows back into their column, in the order they had.
-- `back` is the window to end on: the one focus moved to. Without it the
-- zoomed window keeps focus.
local function restore_siblings(zoom, back)
  if not zoom or not zoom.siblings then
    return
  end
  -- Focusing a window also moves the pointer to its centre. Remember where
  -- the pointer is, to put it back when the mouse brought focus here.
  local pointer = back and hl.get_cursor_pos()
  hold_arrange(250)
  -- With misc:on_focus_under_fullscreen = 1 the window focus moved to has
  -- taken the full screen over. While it covers the monitor every focus
  -- below would hand the full screen on, and its column cannot be read from
  -- its position. Lift it for the restore and put it back at the end.
  local cover = nil
  local row = workspace_by_id(zoom.id)
  for _, win in ipairs(row and tiled_on(row) or {}) do
    if win.address ~= zoom.focus and is_monitor_fullscreen(win) then
      cover = win.address
      set_fullscreen(win, "unset", false)
      set_fullscreen(win, "unset", true)
    end
  end
  -- A window joining a row lands right after the focused column. Focus the
  -- zoomed window first, so its mates land next to it and not next to
  -- whatever has focus now.
  local home = zoom.focus and hl.get_window("address:" .. zoom.focus)
  if home and home.mapped and home.workspace and home.workspace.id == zoom.id then
    focus_addr(zoom.focus)
  end
  for _, addr in ipairs(zoom.siblings) do
    move_silent(hl.get_window("address:" .. addr), tostring(zoom.id))
  end
  hl.timer(function()
    local live = workspace_by_id(zoom.id)
    if not live then
      return
    end
    local anchor = zoom.focus
    if not hl.get_window("address:" .. tostring(anchor or "")) then
      anchor = nil
      for _, addr in ipairs(zoom.siblings) do
        local win = hl.get_window("address:" .. addr)
        if win and win.mapped and win.workspace and win.workspace.id == zoom.id then
          anchor = addr
          break
        end
      end
    end
    if anchor then
      for _, addr in ipairs(zoom.siblings) do
        if addr ~= anchor then
          local win = hl.get_window("address:" .. addr)
          if win and win.workspace and win.workspace.id == zoom.id and not win.floating then
            stack_into(live, addr, anchor)
          end
        end
      end
      if anchor == zoom.focus then
        sink_to(live, anchor, zoom.index)
      end
    end
    -- The moves above scroll the row. Fit it again, as a close does.
    fill_row(live)
    local covering = cover and hl.get_window("address:" .. cover)
    if covering then
      row_cover = cover
      set_fullscreen(covering, "set", false)
    end
    local last = back and hl.get_window("address:" .. back) and back or anchor
    if last then
      focus_addr(last)
    end
    if back and last == back and holds(hl.get_window("address:" .. back), pointer) then
      hl.dispatch(hl.dsp.cursor.move({ x = pointer.x, y = pointer.y }))
    end
  end, { timeout = 80, type = "oneshot" })
end

local function schedule_row_restore(id)
  hl.timer(function()
    if arrange_hold > 0 then
      return
    end
    local live = workspace_by_id(id)
    if not live then
      return
    end
    fill_row(live)
  end, { timeout = 80, type = "oneshot" })
end

-- First press fills the column. Second fills the monitor. Third restores the split.
local function super_fullscreen()
  local win = hl.get_active_window()
  if not win or not win.address then
    return
  end
  if column_zoom and win.address ~= column_zoom.focus then
    local zoom = column_zoom
    column_zoom = nil
    if zoom.monitor then
      local covered = hl.get_window("address:" .. zoom.focus)
      if covered then
        set_fullscreen(covered, "unset", false)
        set_fullscreen(covered, "unset", true)
      end
    end
    -- This press is on a window that took the full screen over. It stops
    -- covering, and the row comes back in the same press.
    if is_monitor_fullscreen(win) then
      row_cover = nil
      set_fullscreen(win, "unset", false)
      set_fullscreen(win, "unset", true)
    end
    restore_siblings(zoom, win.address)
    return
  end
  if column_zoom and win.address == column_zoom.focus then
    if column_zoom.monitor or is_monitor_fullscreen(win) then
      local zoom = column_zoom
      column_zoom = nil
      set_fullscreen(win, "unset", false)
      set_fullscreen(win, "unset", true)
      hl.timer(function()
        restore_siblings(zoom)
      end, { timeout = 80, type = "oneshot" })
      return
    end
    -- Cover the monitor. The scrolling handler would widen this column
    -- and leave the columns to its left off the tape.
    column_zoom.monitor = true
    set_fullscreen(win, "set", false)
    return
  end
  if win.floating or win.group then
    set_fullscreen(win, "toggle")
    return
  end
  if is_monitor_fullscreen(win) or row_cover == win.address then
    row_cover = nil
    local ws = win.workspace
    set_fullscreen(win, "unset", false)
    set_fullscreen(win, "unset", true)
    if ws and not ws.special and ws.id and ws.tiled_layout == "scrolling" then
      schedule_row_restore(ws.id)
    end
    return
  end
  local ws = win.workspace
  if not ws or ws.special or ws.tiled_layout ~= "scrolling" then
    set_fullscreen(win, "toggle")
    return
  end
  local mates, index = column_siblings(ws, win.address)
  if not mates then
    row_cover = win.address
    set_fullscreen(win, "set", false)
    return
  end
  column_zoom = { id = ws.id, focus = win.address, siblings = mates, index = index }
  hold_arrange(200)
  for _, addr in ipairs(mates) do
    move_silent(hl.get_window("address:" .. addr), "special:column-zoom")
  end
end

hl.on("window.open", function(win)
  if not win or not win.address or not win.workspace or win.workspace.special or win.floating or win.hidden then
    return
  end
  remember_home(win)
  local addr = win.address
  hl.timer(function()
    if arrange_hold > 0 then
      return
    end
    arrange_open(addr)
  end, { timeout = 80, type = "oneshot" })
end)

hl.on("window.active", function(win)
  if arrange_hold > 0 or not column_zoom then
    return
  end
  -- Focus on nothing is a menu opening, or Hyprland handing the full screen
  -- from one window to the next. It is not a move to another window. The
  -- event then carries a window without an address.
  if not win or not win.address or win.address == column_zoom.focus then
    return
  end
  local zoom = column_zoom
  column_zoom = nil
  if zoom.monitor then
    local covered = hl.get_window("address:" .. zoom.focus)
    if covered then
      set_fullscreen(covered, "unset", false)
      set_fullscreen(covered, "unset", true)
    end
  end
  restore_siblings(zoom, win.address)
end)

-- fit all needs a focused window on that workspace. After a drag the
-- focused window has already left, so the workspace can still be the
-- active one and the message is dropped.
local function refill_after_leave(id)
  local ws = workspace_by_id(id)
  if not ws or ws.special or ws.tiled_layout ~= "scrolling" then
    return
  end
  local cols = columns_of(ws)
  local n = #cols
  if n == 0 or n > 3 then
    return
  end
  local addr = cols[1] and cols[1][1] and cols[1][1].address
  if not addr or not focus_addr(addr) then
    return
  end
  layout_msg(ws, "fit all")
end

-- window.open does not fire for a window that already exists, so a drag
-- onto this monitor used to keep the default half-width column and shove
-- another column off the screen.
hl.on("window.move_to_workspace", function(win, dest)
  if arrange_hold > 0 or not win or not win.address then
    return
  end
  local addr = win.address
  local old_id = window_home[addr]
  dest = dest or win.workspace
  local new_id = dest and not dest.special and dest.id or nil
  if old_id == new_id then
    return
  end
  if new_id then
    window_home[addr] = new_id
  else
    window_home[addr] = nil
  end
  hl.timer(function()
    if arrange_hold > 0 then
      return
    end
    local keep = hl.get_active_window()
    local keep_addr = keep and keep.address
    if old_id then
      refill_after_leave(old_id)
    end
    if not new_id then
      if keep_addr then
        focus_addr(keep_addr)
      end
      return
    end
    local moved = hl.get_window("address:" .. addr)
    if not moved or not moved.mapped or moved.floating or moved.hidden then
      if keep_addr then
        focus_addr(keep_addr)
      end
      return
    end
    arrange_open(addr, true)
    moved = hl.get_window("address:" .. addr)
    if moved and moved.mapped then
      focus_addr(addr)
    elseif keep_addr then
      focus_addr(keep_addr)
    end
  end, { timeout = 80, type = "oneshot" })
end)

hl.on("window.close", function(win)
  if not win or not win.address then
    return
  end
  local addr = win.address
  window_home[addr] = nil
  if column_zoom and addr == column_zoom.focus then
    local zoom = column_zoom
    column_zoom = nil
    hl.timer(function()
      restore_siblings(zoom)
    end, { timeout = 80, type = "oneshot" })
    return
  end
  if not win.workspace or win.workspace.special or win.floating then
    return
  end
  local ws = win.workspace
  local id = ws.id
  if not id or ws.tiled_layout ~= "scrolling" then
    return
  end
  -- The closed window is already out of the tiled set. Its x says whether
  -- a sibling still holds that column.
  local remaining = columns_of(ws, addr)
  local n_now = #remaining
  local known = type(win.at) == "table"
  local shared = false
  if known then
    local px = pos_x(win)
    for _, col in ipairs(remaining) do
      if col[1] and math.abs(pos_x(col[1]) - px) < 48 then
        shared = true
        break
      end
    end
  end
  local before = known and (shared and n_now or (n_now + 1)) or column_seen[id]
  if not before or before > 3 then
    return
  end
  hl.timer(function()
    if arrange_hold > 0 then
      return
    end
    local live = workspace_by_id(id)
    if not live or live.tiled_layout ~= "scrolling" then
      return
    end
    local now = #columns_of(live)
    column_seen[id] = now
    if now == 0 or now >= before or now > 3 then
      return
    end
    fill_row(live)
  end, { timeout = 80, type = "oneshot" })
end)

hl.unbind("SUPER + F")
hl.bind("SUPER + F", super_fullscreen, { description = "Full screen, column first when it is split" })

hl.unbind("SUPER + RETURN")
hl.bind("SUPER + RETURN", function()
  local ws = hl.get_active_workspace()
  if not ws then
    hl.dispatch(hl.dsp.exec_cmd("omarchy-launch-terminal"))
    return
  end
  if not ws.special and ws.tiled_layout ~= "scrolling" then
    hl.workspace_rule({
      workspace = tostring(ws.id),
      layout = "scrolling",
    })
    hl.exec_scheduled_prop_refresh_immediately()
  end
  hl.dispatch(hl.dsp.exec_cmd("omarchy-launch-terminal"))
end, { description = "Terminal" })

-- Super+Alt+G: pull this tab out, or press again to rejoin the window beside it.
local function hypr_vec2(value)
  if type(value) ~= "table" then
    return 0, 0
  end
  if value.x ~= nil then
    return value.x, value.y or 0
  end
  return value[1] or 0, value[2] or 0
end

local function hypr_window_center(window)
  local x, y = hypr_vec2(window.at)
  local w, h = hypr_vec2(window.size)
  return x + w / 2, y + h / 2
end

local function hypr_adjacent_dir(active)
  local workspace = active.workspace
  if not workspace then
    return nil
  end

  local ax, ay = hypr_window_center(active)
  local best_dist, best_dir = nil, nil

  for _, window in ipairs(hl.get_workspace_windows(workspace) or {}) do
    if window.address ~= active.address and window.mapped and not window.hidden and not window.floating then
      local x, y = hypr_window_center(window)
      local dx, dy = x - ax, y - ay
      local dist = dx * dx + dy * dy
      if dist > 1 and (not best_dist or dist < best_dist) then
        best_dist = dist
        if math.abs(dx) >= math.abs(dy) then
          best_dir = dx > 0 and "r" or "l"
        else
          best_dir = dy > 0 and "d" or "u"
        end
      end
    end
  end

  return best_dir
end

hl.unbind("SUPER + ALT + G")
o.bind("SUPER + ALT + G", "Split tab out / rejoin adjacent", function()
  local active = hl.get_active_window()
  if not active then
    return
  end

  if active.group then
    hl.dispatch(hl.dsp.window.move({ out_of_group = true }))
    return
  end

  local dir = hypr_adjacent_dir(active)
  if not dir then
    return
  end

  hl.dispatch(hl.dsp.window.move({ into_or_create_group = dir }))
end)

local hypr_last_ungrouped = {}

local function hypr_window_by_address(addr)
  if not addr then
    return nil
  end
  local window = hl.get_window("address:" .. addr)
  if window then
    return window
  end
  window = hl.get_window(addr)
  if window then
    return window
  end
  for _, candidate in ipairs(hl.get_windows({ mapped = true }) or {}) do
    if candidate.address == addr then
      return candidate
    end
  end
  return nil
end

local function hypr_add_window(list, seen, window)
  if not window or not window.address or seen[window.address] then
    return
  end
  seen[window.address] = true
  table.insert(list, window)
end

local function hypr_group_windows(active)
  local list, seen = {}, {}
  hypr_add_window(list, seen, active)
  local group = active and active.group
  if not group then
    return list
  end

  local members = group.members
  if type(members) == "table" then
    pcall(function()
      for _, window in pairs(members) do
        -- Group members are window userdata, not tables.
        if type(window) == "userdata" or type(window) == "table" then
          hypr_add_window(list, seen, window)
        end
      end
    end)
  end

  if group.size and #list < group.size then
    pcall(function()
      for _, window in ipairs(hl.get_windows({ mapped = true }) or {}) do
        if window.group == group then
          hypr_add_window(list, seen, window)
        end
      end
    end)
  end

  return list
end

local function hypr_join_windows(windows)
  if #windows == 0 then
    return
  end
  local first = hypr_window_by_address(windows[1].address) or windows[1]
  if not first.group then
    hl.dispatch(hl.dsp.group.toggle({ window = first }))
    first = hypr_window_by_address(first.address) or first
  end
  local dirs = { "l", "r", "u", "d" }
  for i = 2, #windows do
    local window = hypr_window_by_address(windows[i].address) or windows[i]
    -- group:add reports a hard error (and toasts) when a window cannot join.
    -- into_group in a direction with no group is a no-op.
    if window and not window.group then
      for _, dir in ipairs(dirs) do
        window = hypr_window_by_address(window.address) or window
        if not window or window.group then
          break
        end
        hl.dispatch(hl.dsp.window.move({ window = window, into_group = dir }))
      end
    end
  end
end

-- Was Omarchy "Toggle window grouping" (togglegroup).
hl.unbind("SUPER + G")
o.bind("SUPER + G", "Ungroup all / regroup them", function()
  local active = hl.get_active_window()
  if not active then
    return
  end

  if active.group then
    local members = hypr_group_windows(active)
    hypr_last_ungrouped = {}
    for _, window in ipairs(members) do
      table.insert(hypr_last_ungrouped, window.address)
    end
    hl.dispatch(hl.dsp.group.toggle({ window = active }))
    for i = #members, 1, -1 do
      local window = hypr_window_by_address(members[i].address)
      if window and window.group then
        hl.dispatch(hl.dsp.window.move({ window = window, out_of_group = true }))
      end
    end
    return
  end

  local remembered = {}
  local focused_in_set = false
  for _, addr in ipairs(hypr_last_ungrouped) do
    local window = hypr_window_by_address(addr)
    if window and window.mapped and not window.hidden then
      table.insert(remembered, window)
      if window.address == active.address then
        focused_in_set = true
      end
    end
  end

  if focused_in_set and #remembered >= 2 then
    hypr_join_windows(remembered)
    return
  end

  hl.dispatch(hl.dsp.group.toggle({ window = active }))
end)

-- Omarchy group navigation toasts when the index is past the end of the
-- tab bar. Skip that instead of sending it. Next/prev on a window that
-- is not a group is a no-op here too.
local function hypr_group_size(window)
  local group = window and window.group
  if not group then
    return 0
  end
  return tonumber(group.size) or 0
end

local function hypr_group_step(forward)
  local active = hl.get_active_window()
  if hypr_group_size(active) < 2 then
    return
  end
  if forward then
    hl.dispatch(hl.dsp.group.next())
  else
    hl.dispatch(hl.dsp.group.prev())
  end
end

local function hypr_group_index(index)
  local active = hl.get_active_window()
  local size = hypr_group_size(active)
  if index < 1 or index > size then
    return
  end
  hl.dispatch(hl.dsp.group.active({ index = index }))
end

hl.unbind("SUPER + ALT + TAB")
hl.unbind("SUPER + ALT + SHIFT + TAB")
o.bind("SUPER + ALT + TAB", "Next window in group", function()
  hypr_group_step(true)
end)
o.bind("SUPER + ALT + SHIFT + TAB", "Previous window in group", function()
  hypr_group_step(false)
end)

hl.unbind("SUPER + CTRL + LEFT")
hl.unbind("SUPER + CTRL + RIGHT")
o.bind("SUPER + CTRL + LEFT", "Previous window in group", function()
  hypr_group_step(false)
end)
o.bind("SUPER + CTRL + RIGHT", "Next window in group", function()
  hypr_group_step(true)
end)

hl.unbind("SUPER + ALT + mouse_down")
hl.unbind("SUPER + ALT + mouse_up")
o.bind("SUPER + ALT + mouse_down", "Next window in group", function()
  hypr_group_step(true)
end)
o.bind("SUPER + ALT + mouse_up", "Previous window in group", function()
  hypr_group_step(false)
end)

-- Leave Super+Alt+1..4 alone. 5 still jumps to that group tab.
hl.unbind("SUPER + ALT + code:14")
o.bind("SUPER + ALT + code:14", "Switch to group window 5", function()
  hypr_group_index(5)
end)
