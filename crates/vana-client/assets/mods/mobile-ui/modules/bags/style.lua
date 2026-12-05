-- Bags grid chrome (retail layout: 5 columns; hotbar-sized 52 px tiles, 6 px gap).

local P = require("modules.party.style")

local CELL, GAP, COLS = 52, 6, 5

return {
  EDGE = P.EDGE,
  EDGE_MUTED = P.EDGE_MUTED,
  INK = P.INK,
  MUTED = P.MUTED,
  GOLD = P.GOLD,
  OUTLINE = { 0, 0, 0, 170 },
  TRACK = P.TRACK,
  PAD = P.PAD,
  FRAME_W = P.FRAME_W,
  CELL = CELL,
  GAP = GAP,
  COLS = COLS,
  MAX_VIEW_ROWS = 6,
  SBAR_GAP = 6,
  SBAR_W = 10,
  THUMB_MIN = 22,
}