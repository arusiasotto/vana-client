-- Bags grid: five columns inside the mobile frame width (party/location panels).

local P = require("modules.party.style")

local COLS, GAP = 5, 6
local FRAME_W = P.FRAME_W
local CELL = math.floor((FRAME_W - (COLS - 1) * GAP) / COLS)

return {
  EDGE = P.EDGE,
  EDGE_MUTED = P.EDGE_MUTED,
  INK = P.INK,
  MUTED = P.MUTED,
  GOLD = P.GOLD,
  OUTLINE = { 0, 0, 0, 170 },
  TRACK = P.TRACK,
  PAD = P.PAD,
  FRAME_W = FRAME_W,
  CELL = CELL,
  GAP = GAP,
  COLS = COLS,
  MAX_VIEW_ROWS = 6,
  SBAR_GAP = 4,
  SBAR_W = 8,
  THUMB_MIN = 18,
}