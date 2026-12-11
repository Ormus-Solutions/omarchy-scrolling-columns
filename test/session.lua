-- Config for the hidden test session that test/run.sh starts.
-- It mirrors the settings the plugin depends on, loads hypr.lua, and
-- exports the Super+F handler so the tests can press it without a keyboard.

local function config_dir()
  local source = debug.getinfo(1, "S").source
  local path = source:sub(1, 1) == "@" and source:sub(2) or source
  return path:match("^(.*)/[^/]*$") or "."
end

local PLUGIN = os.getenv("SC_PLUGIN")
if not PLUGIN or PLUGIN == "" then
  PLUGIN = config_dir() .. "/../hypr.lua"
end

-- Two virtual screens that run.sh creates. Every real output stays off,
-- so the session never shows on a monitor.
hl.monitor({ output = "SCTEST", mode = "5120x1440@60", position = "0x0", scale = "1" })
hl.monitor({ output = "SCTEST2", mode = "1920x1080@60", position = "5120x0", scale = "1" })
hl.monitor({ output = "", disabled = true })

hl.config({
  general = { gaps_in = 5, gaps_out = 10, border_size = 2, layout = "dwindle" },
  decoration = { rounding = 0, shadow = { enabled = false }, blur = { enabled = false } },
  animations = { enabled = true },
  dwindle = { preserve_split = true, force_split = 2 },
  scrolling = { column_width = 0.5, fullscreen_on_one_column = true },
  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    disable_scale_notification = true,
    focus_on_activate = true,
    -- Omarchy's default: a window focused under a full-screen one takes
    -- the full screen over. Alt+Tab and a link opening both do this.
    on_focus_under_fullscreen = 1,
    initial_workspace_tracking = 0,
  },
  binds = { hide_special_on_workspace_change = true },
  group = { auto_group = false, drag_into_group = 0, merge_groups_on_drag = false },
  ecosystem = { no_update_news = true, no_donation_nag = true },
  xwayland = { enabled = false },
})

hl.curve("easeOutQuint", { type = "bezier", points = { { 0.23, 1 }, { 0.32, 1 } } })
hl.curve("linear", { type = "bezier", points = { { 0, 0 }, { 1, 1 } } })
hl.curve("quick", { type = "bezier", points = { { 0.15, 0 }, { 0.1, 1 } } })
hl.animation({ leaf = "global", enabled = true, speed = 10, bezier = "default" })
hl.animation({ leaf = "windows", enabled = true, speed = 3.79, bezier = "easeOutQuint" })
hl.animation({ leaf = "windowsIn", enabled = true, speed = 4.1, bezier = "easeOutQuint", style = "popin 87%" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 1.49, bezier = "linear", style = "popin 87%" })
hl.animation({ leaf = "fade", enabled = true, speed = 3.03, bezier = "quick" })
hl.animation({ leaf = "workspaces", enabled = false })
hl.animation({ leaf = "specialWorkspace", enabled = true, speed = 3, bezier = "easeOutQuint", style = "slidevert" })

-- Workspaces 1 to 4 sit on the wide screen and scroll. 9 is the side screen.
for n = 1, 4 do
  hl.workspace_rule({ workspace = tostring(n), monitor = "SCTEST", layout = "scrolling", default = n == 1 })
end
hl.workspace_rule({ workspace = "9", monitor = "SCTEST2", default = true })

-- Omarchy's bind helper, cut down to what the plugin uses.
o = o or {}
o.bind = function(keys, desc, action, opts)
  opts = opts or {}
  opts.description = desc
  if type(action) == "string" then
    action = hl.dsp.exec_cmd(action)
  end
  return hl.bind(keys, action, opts)
end

-- The plugin unbinds these before it binds its own. Give it something to unbind.
for _, keys in ipairs({
  "SUPER + F",
  "SUPER + RETURN",
  "SUPER + G",
  "SUPER + ALT + G",
  "SUPER + ALT + TAB",
  "SUPER + ALT + SHIFT + TAB",
  "SUPER + CTRL + LEFT",
  "SUPER + CTRL + RIGHT",
  "SUPER + ALT + mouse_down",
  "SUPER + ALT + mouse_up",
  "SUPER + ALT + code:14",
}) do
  hl.bind(keys, hl.dsp.exec_cmd("true"), { description = "placeholder" })
end

-- Load the plugin text as it is, plus one export. The export reads the
-- plugin's own locals, so it has to live inside the same chunk.
local file = assert(io.open(PLUGIN, "r"))
local source = file:read("*a")
file:close()
source = source .. [[

_G.sc = {
  super_fullscreen = super_fullscreen,
  state = function()
    local z = column_zoom
    return string.format(
      "row_cover=%s zoom=%s hold=%d",
      tostring(row_cover),
      z and string.format("{focus=%s monitor=%s mates=%d}", tostring(z.focus), tostring(z.monitor), #(z.siblings or {})) or "nil",
      arrange_hold
    )
  end,
}
]]
local chunk, err = load(source, "@" .. PLUGIN)
assert(chunk, err)
chunk()
