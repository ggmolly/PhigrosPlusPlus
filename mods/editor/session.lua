-- an open project and its history, as web/src/editor/session.ts. a gesture previews its ops as often as it likes, each
-- preview replacing the last, then commits them as one step to undo. the document is changed in place: changed(dirty)
-- follows each change with the ids of the lines to bake again (none for a new selection), heard(ops) each committed
-- step (undo and redo included) as the ops to apply elsewhere. ops from elsewhere come in through remote(), under a
-- running gesture

local model = require("model")

return function(doc, changed, heard)
  local S = { doc = doc, selection = {}, line = doc.lines[1] and doc.lines[1].id }
  local active, held, back = false, {}, {}
  local undone, redone = {}, {}

  local function place()
    for i, line in ipairs(doc.lines) do
      if line.id == S.line then return i end
    end
  end

  -- the line edited, gone with the ops (undone, or deleted in the browser), passes to the one at its place or the last
  local function apply(ops, dirty)
    local at = place() or 1
    local inv, more = model.apply(doc, ops)
    for id in pairs(more) do dirty[id] = true end
    if not place() then
      local line = doc.lines[at] or doc.lines[#doc.lines]
      S.line = line and line.id
    end
    return inv
  end

  -- ops, or what gives them from the document as it was before the gesture
  function S.preview(ops)
    local dirty = {}
    if active then apply(back, dirty) end
    if type(ops) == "function" then ops = ops(doc) end
    active, held = true, ops
    back = apply(ops, dirty)
    changed(dirty)
  end

  function S.cancel()
    if not active then return end
    active = false
    local dirty = {}
    apply(back, dirty)
    changed(dirty)
  end

  -- ends the gesture as one step, of ops when given instead of the last preview
  function S.commit(ops)
    if ops then S.preview(ops) end
    if not active then return end
    active = false
    if #held == 0 then return end
    undone[#undone + 1], redone = back, {}
    heard(held)
  end

  -- a step of history: its ops are applied and what takes them back joins the other pile
  local function step(from, to)
    S.cancel()
    local ops = table.remove(from)
    if not ops then return end
    local dirty = {}
    to[#to + 1] = apply(ops, dirty)
    changed(dirty)
    heard(ops)
  end

  function S.undo() step(undone, redone) end
  function S.redo() step(redone, undone) end
  function S.canUndo() return #undone > 0 end
  function S.canRedo() return #redone > 0 end
  function S.busy() return active end

  function S.remote(ops)
    local dirty = {}
    if active then apply(back, dirty) end
    apply(ops, dirty)
    if active then back = apply(held, dirty) end
    changed(dirty)
  end

  -- the selection is a set of ids, of the notes of the line being edited
  function S.select(ids, line)
    S.selection, S.line = {}, line or S.line
    for _, id in ipairs(ids) do S.selection[id] = true end
    changed({})
  end

  function S.selected()
    local ids = {}
    for id in pairs(S.selection) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
  end

  return S
end
