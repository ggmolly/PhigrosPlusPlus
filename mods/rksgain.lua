-- on the result screen, the player bar's RKS shows the one from before the play, then counts up to the new one in
-- amber with the gain under it. it writes the bar's own text in whatever precision it already shows (the game's 2
-- decimals, or 3 with the rks precision mod)

local UE = CS.UnityEngine

local enabled = setting("RKS gain on results", true, { category = "Between songs", hint = "What the play added to your RKS" })

local AMBER = { 0.86, 0.6, 0.16 } -- the number sits on the bar's white box and needs a darker gold than the chip's text
-- seconds: before counting (the screen slides in), the longest wait for the game's new RKS, the count, the warm up
-- to amber, and the cool down once it landed
local SETTLE, GIVE_UP, COUNT, WARM, COOL = 1.5, 6, 1.4, 0.3, 0.6

local before -- the RKS when the last song ended, nil for a replay
local gain -- the bar being animated: { rank, from, to, start, ink, text, decimals }

local function thousandths(v) return math.floor(v * 1000 + 0.5) end

local function easeOut(t)
  t = math.max(0, math.min(1, t))
  return 1 - (1 - t) ^ 3
end

-- what's in the text and isn't ours was written by the game or another mod: its decimals are the ones to keep
local function show(value)
  local current = gain.rank.text
  if current ~= gain.text then gain.decimals = #current:match("%.(%d+)") end
  gain.text = ("%." .. gain.decimals .. "f"):format(value)
  if gain.text ~= current then gain.rank.text = gain.text end
end

local function mix(a, b, u) return { a.r + (b[1] - a.r) * u, a.g + (b[2] - a.g) * u, a.b + (b[3] - a.b) * u, a.a } end

on("finish", function() before = enabled() and not replaying() and rks() or nil end)

hook(CS.PlayerBarControl, "Start", {
  after = function(bar)
    -- a broken record makes the RKS NaN or infinite, written without decimals: there's nothing to count
    if before and bar.rank.text:find("%.%d") and UE.Object.FindObjectOfType(CS.LevelOverControl) then
      gain = { rank = bar.rank, from = before, start = now(), ink = bar.rank.color }
      show(before)
    end
    before = nil
  end,
})

on("update", function()
  if not gain then return end
  if not il2cpp.alive(gain.rank) then
    gain = nil
    return
  end
  local t = now() - gain.start
  if not gain.to then
    local current = rks()
    local delta = thousandths(current) - thousandths(gain.from)
    if delta < 1 or t < SETTLE then
      show(t < GIVE_UP and gain.from or current)
      if t >= GIVE_UP then gain = nil end
      return
    end
    gain.to, gain.start, t = current, now(), 0
    phigrospp.ui.chip(gain.rank, "phigrospp-rks-gain", ("+%d.%03d"):format(delta // 1000, delta % 1000), 0)
  end

  show(gain.from + (gain.to - gain.from) * easeOut(t / COUNT))
  local warm = t < COUNT and easeOut(t / WARM) or 1 - easeOut((t - COUNT - 0.2) / COOL)
  gain.rank.color = mix(gain.ink, AMBER, warm)
  if t >= COUNT + 0.2 + COOL then
    show(gain.to)
    gain = nil -- the chip stays until the screen goes
  end
end)
