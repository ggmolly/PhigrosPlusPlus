-- every gif given decoded by gifc and gifz, animated and still, then 1000 truncated or bit-flipped copies of the small ones
local function run(gif, bytes, still)
  local atlas
  local r = table.pack(gif(bytes, still, function(pixels, size, w, h) atlas = { capture(pixels, size), w, h } end))
  return r, atlas
end

local function same(name, bytes, still)
  local rc, ac = run(gifc, bytes, still)
  local rz, az = run(gifz, bytes, still)
  local ok = rc.n == rz.n and (ac == nil) == (az == nil)
  for i = 1, math.min(rc.n, 3) do ok = ok and rc[i] == rz[i] end
  if rc.n == 4 then
    ok = ok and #rc[4] == #rz[4]
    for i = 1, #rc[4] do ok = ok and rc[4][i] == rz[4][i] end
  end
  if ac then ok = ok and ac[1] == az[1] and ac[2] == az[2] and ac[3] == az[3] end
  if not ok then error(name .. (still and " (still)" or "") .. ": gif.c and gif.zig differ") end
  return rc
end

local small, decoded = {}, 0
for _, path in ipairs({ ... }) do
  local f = assert(io.open(path, "rb"))
  local bytes = f:read("a")
  f:close()
  local r = same(path, bytes, false)
  same(path, bytes, true)
  if r.n == 4 then decoded = decoded + 1 end
  print(path, r[1], r[2], r[3], r.n == 4 and #r[4] or "unreadable")
  if #bytes < 200000 then small[#small + 1] = bytes end
end
print(#{ ... } .. " files, " .. decoded .. " decoded, same in both")

math.randomseed(1)
for i = 1, 1000 do
  local bytes = small[math.random(#small)]
  if i % 2 == 0 then
    bytes = bytes:sub(1, math.random(0, #bytes - 1))
  else
    local t = { bytes:byte(1, -1) }
    for _ = 1, math.random(1, 8) do
      -- half the flips land in the first bytes, where the screen and first frame are described
      local at = math.random(math.random() < 0.5 and math.min(#t, 64) or #t)
      t[at] = t[at] ~ (1 << math.random(0, 7))
    end
    bytes = string.char(table.unpack(t))
  end
  same("copy " .. i, bytes, i % 7 == 0)
end
print("1000 damaged copies: no crash, same in both")
