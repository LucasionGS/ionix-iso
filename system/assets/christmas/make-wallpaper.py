#!/usr/bin/env python3
# Writes system/assets/christmas/wallpaper.svg: an original snowy night for the
# christmas theme. Pine-covered hills under a clear sky, and one tall tree hung with
# lights whose star is the Ion logo. Generated rather than hand-drawn because every
# tree, star and flake is the same shape placed again; re-run it after changing the
# numbers. A fixed seed keeps the output identical from run to run.
#   system/assets/christmas/make-wallpaper.py > system/assets/christmas/wallpaper.svg

import math
import random

W, H = 3840, 2160
rng = random.Random(1225)

# The Ion mark, from system/assets/ionix-logo.svg (a 512 box centred on 256,256).
LOGO_BODY = (
  "M256.0,28.0L202.7,112.4L224.0,176.7L224.0,176.7L173.9,256.0L221.5,331.4L213.7,348.6L155.2,256.0"
  "L198.5,187.4L192.6,128.3L112.0,256.0L256.0,484.0L309.3,399.6L288.0,335.3L288.0,335.3L338.1,256.0"
  "L290.5,180.6L298.3,163.4L356.8,256.0L313.5,324.6L319.4,383.7L400.0,256.0L256.0,28.0Z"
  "M256.0,192.2L296.3,256.0L256.0,319.8L215.7,256.0Z"
)

# (baseline as a fraction of the height, amplitude, phase, frequency, snow top, snow foot, trees)
HILLS = [
  (0.62, 70, 0.7, 1.2, "#2a4150", "#1b2d38", 26),
  (0.71, 90, 2.4, 0.9, "#3c5866", "#253b47", 18),
  (0.81, 80, 4.2, 1.1, "#5f7f8c", "#3a5664", 11),
  (0.91, 60, 1.6, 0.8, "#a9c3cc", "#6f8f9b", 0),
]

# Where the big tree stands, and how tall it is.
TREE_X, TREE_BASE, TREE_H = 0.73 * W, 0.90 * H, 0.56 * H


def hill_y(base, amplitude, phase, frequency, x):
  t = x / W * math.pi * 2
  return H * base + amplitude * (math.sin(t * frequency + phase) + 0.3 * math.sin(t * frequency * 2.7 + phase * 1.3))


def hill_path(base, amplitude, phase, frequency):
  points = [(W * i / 80, hill_y(base, amplitude, phase, frequency, W * i / 80)) for i in range(81)]
  # Catmull-Rom through the samples, written as cubic Beziers.
  d = [f"M{points[0][0]:.0f} {points[0][1]:.0f}"]
  for i in range(len(points) - 1):
    p0, p1, p2 = points[max(i - 1, 0)], points[i], points[i + 1]
    p3 = points[min(i + 2, len(points) - 1)]
    c1 = (p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6)
    c2 = (p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6)
    d.append(f"C{c1[0]:.0f} {c1[1]:.0f} {c2[0]:.0f} {c2[1]:.0f} {p2[0]:.0f} {p2[1]:.0f}")
  d.append(f"L{W} {H}L0 {H}Z")
  return "".join(d)


def pine(x, base, height, tiers, spread=0.42):
  # Stacked tiers, each a little wider than the one above and drooping at its tips.
  # Returns (needles, snow): the tree and the snow lying along each tier's lower edge.
  needles, snow = [], []
  width = height * spread
  top = base - height
  for k in range(tiers):
    t0 = k / tiers
    t1 = (k + 1.25) / tiers
    y0 = top + height * t0 * 0.92
    y1 = min(base - height * 0.08, top + height * t1 * 0.92)
    half = width * (0.25 + 0.75 * (k + 1) / tiers) / 2
    droop = height * 0.025
    needles.append(
      f"M{x:.0f} {y0:.0f}"
      f"L{x + half:.0f} {y1:.0f}Q{x + half * 0.55:.0f} {y1 - droop:.0f} {x:.0f} {y1 - droop * 0.4:.0f}"
      f"Q{x - half * 0.55:.0f} {y1 - droop:.0f} {x - half:.0f} {y1:.0f}Z"
    )
    cap = droop * 0.9
    snow.append(
      f"M{x + half:.0f} {y1:.0f}Q{x + half * 0.55:.0f} {y1 - droop:.0f} {x:.0f} {y1 - droop * 0.4:.0f}"
      f"Q{x - half * 0.55:.0f} {y1 - droop:.0f} {x - half:.0f} {y1:.0f}"
      f"Q{x - half * 0.5:.0f} {y1 - droop - cap:.0f} {x:.0f} {y1 - droop * 0.4 - cap:.0f}"
      f"Q{x + half * 0.5:.0f} {y1 - droop - cap:.0f} {x + half:.0f} {y1:.0f}Z"
    )
  trunk = height * 0.06
  needles.append(f"M{x - trunk / 2:.0f} {base - height * 0.1:.0f}h{trunk:.0f}v{height * 0.1:.0f}h{-trunk:.0f}Z")
  return "".join(needles), "".join(snow)


out = []
out.append(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}">')
out.append("""  <defs>
    <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#050c10"/>
      <stop offset="0.45" stop-color="#0b1c22"/>
      <stop offset="0.75" stop-color="#173038"/>
    </linearGradient>
    <radialGradient id="moonGlow">
      <stop offset="0" stop-color="#f4f1e6" stop-opacity="0.35"/>
      <stop offset="1" stop-color="#f4f1e6" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="starGlow">
      <stop offset="0" stop-color="#f2c46d" stop-opacity="0.75"/>
      <stop offset="0.35" stop-color="#f2c46d" stop-opacity="0.22"/>
      <stop offset="1" stop-color="#f2c46d" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="treeGlow">
      <stop offset="0" stop-color="#f2c46d" stop-opacity="0.16"/>
      <stop offset="1" stop-color="#f2c46d" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="gold" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#fff1c4"/>
      <stop offset="1" stop-color="#e0a83e"/>
    </linearGradient>
    <linearGradient id="aurora" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#2ecc71" stop-opacity="0"/>
      <stop offset="0.35" stop-color="#2ecc71" stop-opacity="0.16"/>
      <stop offset="0.7" stop-color="#48dbfb" stop-opacity="0.1"/>
      <stop offset="1" stop-color="#48dbfb" stop-opacity="0"/>
    </linearGradient>
    <filter id="soft" x="-50%" y="-50%" width="200%" height="200%">
      <feGaussianBlur stdDeviation="60"/>
    </filter>
    <filter id="bulb" x="-200%" y="-200%" width="500%" height="500%">
      <feGaussianBlur stdDeviation="6" result="b"/>
      <feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge>
    </filter>
  </defs>""")
out.append(f'  <rect width="{W}" height="{H}" fill="url(#sky)"/>')

# A faint aurora ribbon low over the far hills.
out.append(
  f'  <path d="M0 {H * 0.36:.0f}C{W * 0.25:.0f} {H * 0.22:.0f} {W * 0.55:.0f} {H * 0.42:.0f} {W} {H * 0.26:.0f}'
  f'L{W} {H * 0.34:.0f}C{W * 0.55:.0f} {H * 0.5:.0f} {W * 0.25:.0f} {H * 0.3:.0f} 0 {H * 0.44:.0f}Z" '
  f'fill="url(#aurora)" filter="url(#soft)"/>'
)

# Stars, denser near the top, none behind the moon.
moon = (0.18 * W, 0.17 * H, 95)
stars = []
for _ in range(420):
  x, y = rng.uniform(0, W), H * 0.62 * rng.random() ** 1.6
  if math.hypot(x - moon[0], y - moon[1]) < moon[2] * 2.2:
    continue
  r = rng.choice([1.2, 1.6, 2.0, 2.0, 2.6, 3.4])
  stars.append(f'<circle cx="{x:.0f}" cy="{y:.0f}" r="{r}" opacity="{rng.uniform(0.35, 0.95):.2f}"/>')
out.append(f'  <g fill="#e4eee8">{"".join(stars)}</g>')

# The moon, with a soft halo.
out.append(f'  <circle cx="{moon[0]:.0f}" cy="{moon[1]:.0f}" r="{moon[2] * 5:.0f}" fill="url(#moonGlow)"/>')
out.append(f'  <circle cx="{moon[0]:.0f}" cy="{moon[1]:.0f}" r="{moon[2]}" fill="#f4f1e6"/>')
out.append(f'  <circle cx="{moon[0] + 34:.0f}" cy="{moon[1] - 22:.0f}" r="{moon[2] * 0.93:.0f}" fill="#0a1a20" opacity="0.18"/>')

# Hills, far to near, each with its own row of pines darker than the snow under it.
for index, (base, amp, phase, freq, top, foot, trees) in enumerate(HILLS):
  grad = f"hill{index}"
  out.append(
    f'  <linearGradient id="{grad}" x1="0" y1="0" x2="0" y2="1">'
    f'<stop offset="0" stop-color="{top}"/><stop offset="1" stop-color="{foot}"/></linearGradient>'
  )
  shade = ["#0c1c1a", "#0e2620", "#113026"][min(index, 2)]
  needles, snow = [], []
  for _ in range(trees):
    x = rng.uniform(0, W)
    # Keep the near hills' trees clear of the big tree.
    if index >= 1 and abs(x - TREE_X) < 260 + index * 60:
      continue
    h = rng.uniform(0.7, 1.25) * (70 + index * 70)
    n, s = pine(x, hill_y(base, amp, phase, freq, x) + h * 0.06, h, 4 + index)
    needles.append(n)
    snow.append(s)
  out.append(f'  <path d="{"".join(needles)}" fill="{shade}"/>')
  out.append(f'  <path d="{"".join(snow)}" fill="{top}" opacity="0.85"/>')
  out.append(f'  <path d="{hill_path(base, amp, phase, freq)}" fill="url(#{grad})"/>')

# The big tree: a warm glow behind it, the tree, snow on its tiers, lights, the star.
top_y = TREE_BASE - TREE_H
out.append(f'  <ellipse cx="{TREE_X:.0f}" cy="{TREE_BASE - TREE_H * 0.45:.0f}" rx="{TREE_H * 0.55:.0f}" ry="{TREE_H * 0.62:.0f}" fill="url(#treeGlow)"/>')
needles, snow = pine(TREE_X, TREE_BASE, TREE_H, 7, spread=0.54)
out.append(f'  <path d="{needles}" fill="#0f2a1f"/>')
out.append(f'  <path d="{snow}" fill="#d9e8ec" opacity="0.92"/>')

# Strings of lights wound round the tree: shallow curves that cross it as they fall.
bulbs = []
colours = ["#e5484d", "#f2c46d", "#f7fbf8", "#2ecc71", "#48dbfb", "#f2c46d"]
for k in range(6):
  y_left = top_y + TREE_H * (0.16 + k * 0.13)
  y_right = y_left + TREE_H * 0.07
  for i in range(14):
    t = i / 13
    y = y_left + (y_right - y_left) * t + math.sin(t * math.pi) * TREE_H * 0.025
    half = TREE_H * 0.54 / 2 * (0.25 + 0.75 * (y - top_y) / TREE_H) * 0.92
    x = TREE_X - half + 2 * half * t
    bulbs.append(f'<circle cx="{x:.0f}" cy="{y:.0f}" r="{rng.uniform(5.5, 8):.1f}" fill="{rng.choice(colours)}"/>')
out.append(f'  <g filter="url(#bulb)">{"".join(bulbs)}</g>')

# Snow banked round the trunk, and presents on it.
out.append(f'  <ellipse cx="{TREE_X:.0f}" cy="{TREE_BASE + 6:.0f}" rx="{TREE_H * 0.2:.0f}" ry="{TREE_H * 0.03:.0f}" fill="#c4d8de"/>')
# (offset from the trunk, width, height, box colour, ribbon colour)
GIFTS = [(-150, 110, 86, "#c0392b", "#f2c46d"), (-40, 74, 120, "#1f6b45", "#f7fbf8"), (60, 120, 70, "#e0a83e", "#c0392b"), (170, 70, 56, "#8e1b24", "#f2c46d")]
for dx, gw, gh, box, ribbon in GIFTS:
  gx, gy = TREE_X + dx - gw / 2, TREE_BASE + 4 - gh
  out.append(
    f'  <g><rect x="{gx:.0f}" y="{gy:.0f}" width="{gw}" height="{gh}" rx="4" fill="{box}"/>'
    f'<rect x="{gx + gw / 2 - 7:.0f}" y="{gy:.0f}" width="14" height="{gh}" fill="{ribbon}"/>'
    f'<rect x="{gx:.0f}" y="{gy + gh * 0.3:.0f}" width="{gw}" height="12" fill="{ribbon}"/>'
    f'<path d="M{gx + gw / 2:.0f} {gy:.0f}c-26 -30 -40 -4 0 0c26 -30 40 -4 0 0" fill="none" stroke="{ribbon}" stroke-width="8"/></g>'
  )

# The Ion logo as the star, with its own glow.
size = 170
out.append(f'  <circle cx="{TREE_X:.0f}" cy="{top_y - 20:.0f}" r="{size * 1.6:.0f}" fill="url(#starGlow)"/>')
out.append(
  f'  <path d="{LOGO_BODY}" transform="translate({TREE_X - size / 2:.0f} {top_y - 20 - size / 2:.0f}) scale({size / 512:.4f})" '
  f'fill="url(#gold)" fill-rule="evenodd" stroke="#08130f" stroke-width="6" stroke-linejoin="round"/>'
)

# A few flakes already in the air. Snowfall in the shell adds the moving ones.
flakes = []
for _ in range(260):
  x, y = rng.uniform(0, W), rng.uniform(0, H)
  flakes.append(f'<circle cx="{x:.0f}" cy="{y:.0f}" r="{rng.choice([2, 2.5, 3, 4, 5]):.1f}" opacity="{rng.uniform(0.25, 0.7):.2f}"/>')
out.append(f'  <g fill="#f7fbf8">{"".join(flakes)}</g>')

out.append("</svg>")
print("\n".join(out))
