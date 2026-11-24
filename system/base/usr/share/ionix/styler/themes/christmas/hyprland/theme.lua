-- ╔══════════════════════════════════════════════════════════════╗
-- ║  christmas — pine, holly and gold                             ║
-- ║  Symlinked to ~/.config/hypr/theme.lua by `ionixtheme`.       ║
-- ╚══════════════════════════════════════════════════════════════╝
--
-- Rendered from ionix-adaptive's template with the Christmas palette, then given
-- the one thing a template cannot say: a three-colour border.
--
-- Geometry is deliberately absent: /etc/hypr/hyprland.lua already has the Ionix
-- shape, and this theme only repaints it.

hl.config({
  general = {
    col = {
      -- Holly, gold and pine round the focused window, the season's three colours
      -- in the one place they never sit behind text.
      active_border = { colors = { "rgb(e5484d)", "rgb(f2c46d)", "rgb(2e8b57)" }, angle = 45 },
      inactive_border = { colors = { "rgb(1b3127)" } },
    },
  },

  decoration = {
    shadow = {
      enabled = true,
      range = 15,
      render_power = 3,
      -- The deepest pine rather than neutral black, so the shadow reads as more
      -- of the same night instead of soot under the window.
      color = "rgba(03080688)",
    },
  },
})

-- ── hyprbars ──────────────────────────────────────────────────
-- Geometry, glyphs and actions stay with /etc/hypr/hyprland.lua; this only
-- repaints. The base config applies the bar from `config.reloaded`, which
-- fires after this file is parsed, so plain assignment is enough.
if ionix_bars then
  local c = ionix_bars.colors

  -- Heavy glass (~90%) over the window background, per the Ionix surface
  -- convention.
  c.bar  = "rgba(0f1f18e6)"
  c.text = "rgba(f7fbf8ff)"

  -- Buttons on unfocused windows drop to the border tone so only the focused
  -- window carries live colour.
  c.inactive_button = "rgba(355640ff)"

  -- Close stays the semantic error red: it is the one destructive control on
  -- the bar. Maximise takes gold, minimise the pine green, so the three buttons
  -- are the border's three colours.
  c.close    = "rgb(e74c3c)"
  c.maximize = "rgb(f2c46d)"
  c.minimize = "rgb(2e8b57)"

  -- Glyphs are punched out of the button in the deepest background.
  c.icon = "rgb(08130f)"
end
