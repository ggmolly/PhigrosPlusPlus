-- bundle.c and bundle.zig open the same roots and check the same files alike. args: the signed release bundle, a dir
local signed, dir = ...
local function read(path)
  local f = assert(io.open(path, "rb"))
  local data = f:read("a")
  f:close()
  return data
end
local function flip(s, at) return s:sub(1, at - 1) .. string.char(s:byte(at) ~ 1) .. s:sub(at + 1) end

local release = read(signed)
local inputs = {
  {"release", release}, {"flipped body", flip(release, #release // 2)}, {"flipped signature", flip(release, 10)},
  {"wrong key", sign(release:sub(65))}, {"short", release:sub(1, 63)}, {"empty", ""}, {"no signature", release:sub(65)},
}
local roots = {"none", "release", "flipped body", "wrong key", "empty"}
for _, name in ipairs(roots) do
  local root = dir .. "/" .. name
  os.execute("mkdir -p '" .. root .. "'")
  for _, input in ipairs(inputs) do
    if input[1] == name then
      local f = assert(io.open(root .. "/bundle", "wb"))
      f:write(input[2])
      f:close()
    end
  end
end

local function describe(side, root)
  local t, list = open(side, root)
  local lines = {("version %s app %s native %d game %s, %d files"):format(t.version, t.app, t.native, t.game, #list // 2)}
  local bytes = 0
  for i = 1, #list, 2 do
    assert(t.bundle[list[i]] == list[i + 1], list[i])
    bytes = bytes + #list[i + 1]
    lines[#lines + 1] = list[i] .. " " .. #list[i + 1] .. " " .. list[i + 1]
  end
  lines[1] = lines[1] .. ", " .. bytes .. " bytes"
  for _, mod in ipairs({"tutorial", "nothing"}) do
    local found, chunk = package.searchers[3](mod)
    lines[#lines + 1] = ("search %s: %s %s"):format(mod, type(found), type(found) == "string" and found or chunk)
  end
  for _, input in ipairs(inputs) do
    local version, why = t.check(input[2])
    lines[#lines + 1] = ("check %s: %s %s"):format(input[1], version, why)
  end
  return lines
end

local failed = 0
for _, name in ipairs(roots) do
  local c, z = describe("c", dir .. "/" .. name), describe("zig", dir .. "/" .. name)
  local same = table.concat(c, "\n") == table.concat(z, "\n")
  if not same then failed = failed + 1 end
  print(("%s %s: %s"):format(same and "same" or "DIFFERENT", name, z[1]))
  for _, line in ipairs(z) do if line:find("^check") or line:find("^search") then print("  " .. line) end end
end

-- next_file over hand made files, the C's text followed by its zero as in its buffers
local texts = {
  "a\n3\nabc", "a\n 3\nabc", "a\n+3\nabc", "a\n-0\n", "a\n\nb", "a\n\n", "a\n99999999999999999999\nx",
  "a\n18446744073709551615\nx", "a\n-1\nx", "a\n4\nabc", "a\n3x\nabc", "no newline", "", "\n", "a\n3", "a\n3\n",
  "a\n0\nb\n1\nc", "a\n 2 \nxy", "a\n\t2\nxy", "a\n\n2\nxy", "a\n2\nxyb\n1\nz",
}
for _, text in ipairs(texts) do
  local c, z = files("c", text), files("zig", text)
  local same = #c == #z
  for i = 1, #c do same = same and c[i] == z[i] end
  if not same then
    failed = failed + 1
    print(("DIFFERENT next_file %q: c %d, zig %d"):format(text, #c, #z))
  end
end
print(("%d next_file texts, %d differences in all"):format(#texts, failed))
assert(failed == 0)
