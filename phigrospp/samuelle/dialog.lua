-- ui.safeDialog: it shows the player's secrets, or asks for what a mod can't be let choose. it's the game's popup made
-- again over the game (Prompt.java, prompt.m), where no mod reads, covers or taps anything. mods still wait until it's
-- answered, as one could open the game's keyboard over it

local UE = CS.UnityEngine
local samuelle = phigrospp.samuelle

-- from a coroutine: whether yes was picked, and what was typed when there's a text box. panel is the box of the game's
-- popup
function samuelle.ask(options, panel)
  local lean = panel:GetComponent(CS.Lean.Gui.LeanPolygon).Points:get_Item(0).x
  samuelle.hold(true)
  -- a text box of the game told to open the keyboard does it at the end of the frame, without its mod
  local boxes, off = UE.Resources.FindObjectsOfTypeAll(il2cpp.typeof(UE.UI.InputField)), {}
  for i = 0, #boxes - 1 do
    if boxes[i].enabled then
      boxes[i].enabled = false
      off[#off + 1] = boxes[i]
    end
  end
  local grid = options.grid
  phigrospp.prompt({ title = options.title, message = options.message, yes = options.yes, hint = options.input,
    no = options.no ~= false and (options.no or "Cancel") or nil, danger = options.danger or false,
    cells = grid and table.concat(grid.cells, "\n"), columns = grid and grid.columns or 1,
    lean = lean, font = phigrospp.bundle["saira.ttf"] })
  local yes, typed
  repeat
    phigrospp.wait(function(back) after(0, back) end)
    yes, typed = phigrospp.prompted()
  until yes ~= nil
  for _, box in ipairs(off) do
    if il2cpp.alive(box) then box.enabled = true end
  end
  samuelle.hold(false)
  return yes, typed
end
