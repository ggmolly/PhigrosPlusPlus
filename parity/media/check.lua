-- `pcm <files>`: a line per file, its channels, rate, samples and their sha256, or its error
-- `fuzz <n> <files>`: decodes n copies of the files cut short or with bits flipped, then counts each outcome
local function decode(path)
  local job = phigrospp.decode(path)
  repeat
    local pcm, channels, rate = job:poll()
    if pcm then return pcm, channels, rate end
  until false
end

if arg[1] == "pcm" then
  for i = 2, #arg do
    local ok, pcm, channels, rate = pcall(decode, arg[i])
    if ok then
      local hash, samples = sha(pcm)
      print(channels, rate, samples, hash)
    else
      print(pcm)
    end
  end
  return
end

local files, outcomes, tmp = {}, {}, os.tmpname()
for i = 3, #arg do
  local f = assert(io.open(arg[i], "rb"))
  files[#files + 1] = f:read("a")
  f:close()
end
math.randomseed(6)
for i = 1, tonumber(arg[2]) do
  local data = files[(i - 1) % #files + 1]
  if i % 2 == 0 then
    data = data:sub(1, math.random(0, #data - 1))
  else
    -- half the flips land in the first 4 KB, where the headers are
    for _ = 1, math.random(8) do
      local at = math.random(math.random(2) == 1 and math.min(#data, 4096) or #data)
      data = data:sub(1, at - 1) .. string.char(data:byte(at) ~ 1 << math.random(0, 7)) .. data:sub(at + 1)
    end
  end
  local f = assert(io.open(tmp, "wb"))
  f:write(data)
  f:close()
  local ok, err = pcall(decode, tmp)
  local outcome = ok and "decoded" or err:match(": (.*)")
  outcomes[outcome] = (outcomes[outcome] or 0) + 1
  collectgarbage()
end
os.remove(tmp)
for outcome, n in pairs(outcomes) do print(n, outcome) end
