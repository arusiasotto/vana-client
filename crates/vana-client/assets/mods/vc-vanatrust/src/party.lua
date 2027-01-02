local M = {}

M.TRUST_ID = 0x01000000

function M.key(name)
  local s = (name or ""):lower():gsub("%W", "")
  return s:sub(1, 32)
end

local ROMAN = { i = true, ii = true, iii = true, iv = true, v = true, vi = true, vii = true, viii = true, ix = true,
  x = true }
function M.pretty(key)
  local words = {}
  for w in (key or ""):gmatch("[^_%s]+") do
    words[#words + 1] = ROMAN[w] and w:upper() or (w:sub(1, 1):upper() .. w:sub(2))
  end
  return table.concat(words, " ")
end

function M.trusts(party, job)
  local out = {}
  for _, m in ipairs(party() or {}) do
    if m.party == 0 and m.id and m.id >= M.TRUST_ID then
      out[#out + 1] = { id = m.id, index = m.index, name = m.name, job_id = m.main_job, job = job(m.main_job) or "",
        level = m.main_level or 0, sub_id = m.sub_job, sub = job(m.sub_job or 0) or "" }
    end
  end
  return out
end

return M