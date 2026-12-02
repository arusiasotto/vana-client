-- Shared XIV-like chrome (colour only — no xiv-ui renderer or status/cast logic).

local F = require("modules.frame")

return {
  EDGE = { 196, 176, 120, 140 },
  EDGE_MUTED = { 120, 110, 90, 90 },
  INK = { 235, 230, 215, 255 },
  MUTED = { 160, 155, 145, 255 },
  GOLD = { 228, 192, 119, 255 },
  AWAY = { 140, 140, 150, 255 },
  TP_MAX = 3000,
  ROW_H = 40,
  PAD = 3,
  ROW_GAP = 1,
  NAME_DY = 3,
  BAR_DY = 16,
  FRAME_W = F.FRAME_W,
  BAR_H = 5,
  BAR_GAP = 2,
  ICON = 12,
  ICON_GAP = 1,
  ICON_ROW_GAP = 2,
  FILL_HP = { 210, 55, 55, 255 },
  FILL_MP = { 65, 125, 220, 255 },
  FILL_TP = { 240, 240, 245, 255 },
  TRACK = { 0, 0, 0, 120 },
}