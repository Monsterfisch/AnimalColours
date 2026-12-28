-- Animal Colours
--
-- Unit sheets (body_*.gm1) carry ten colour tables. The game picks one from the unit's colour
-- field, a player number: 1 and 4 trade places, then the player's colour (slot table) names the
-- table. Rabbits set that field from their unit number, all other animals share one value, so
-- extra coats in their sheets never show.
--
-- The map drawing copies the field to a global before it queues the unit. Right after that copy
-- this swaps in, for the chosen unit types, the player number that leads to one of the tables
-- 1-8, chosen from the unit's number: a unit keeps its coat. Only the drawing changes, nothing
-- in the unit or the game's state (multiplayer: no desync, everyone sees the same coats).
--
-- Many of the game's sheets only have sound colours in table 0; their tables 1-8 are one and the
-- same junk (cyan speckles). So when the sheet of an animal chosen here has no coats of its own
-- (tables 1 and 2 are alike), the colour choice takes table 0, as the unmodded game does. This is
-- checked on the loaded sheet at every drawing: an animal may change sheets (burning, dying).

-- `cmp word [esi+field5A],0 / je / mov [owner],9 / jmp / mov eax,[esi+colour] / mov [owner],eax /
-- cmp [flag],0`; the `mov eax` may already be another module's jump (map-editor-improvements)
local DRAW_AOB = "66 83 BE ? ? ? ? 00 74 0C C7 05 ? ? ? ? 09 00 00 00 EB 0B ? ? ? ? ? ? A3 ? ? ? ? 83 3D ? ? ? ? 00"
local DRAW = { field = 3, owner = 29, site = 33, flag = 35, size = 7 }
-- the unit drawing: `mov eax,[owner] / mov ecx,[eax*4+slot colours] / shl ecx,8 / lea edx,[edx+ecx*2+58h]`
local SLOTS_AOB = "A1 ? ? ? ? 8B 0C 85 ? ? ? ? C1 E1 08 8D 54 4A 58"

-- `shl ecx,8 / lea edx,[edx+ecx*2+58h]` in there: edx = the sheet's header, its tables start at +58h
local CHOICE = { slots = 8, site = 12, size = 7 }

local UNIT = { marked = 0x5A, colour = 0x10, type = 0x8E }     -- from the unit record's start
local TYPES = 80

local GROUPS = {
  { name = "camels", default = true, types = { 47 } },
  { name = "deer", default = true, types = { 44 } },
  { name = "lions", default = true, types = { 45 } },
  { name = "cows", default = true, types = { 51 } },
  { name = "oxen", default = true, types = { 9 } },
  { name = "chickens", default = true, types = { 62 } },
  { name = "dogs", default = true, types = { 52, 67 } },
  { name = "horses", default = true, types = { 43 } },
  -- peasant, workers, priest, healer, drunkard, innkeeper, jester, mother, child, juggler, fire eater
  { name = "townspeople", default = false, types = { 1, 3, 4, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21,
    31, 32, 33, 34, 35, 36, 53, 57, 63, 64, 65, 66 } },
}

local TEMPLATE = [[
push eax
push ecx
push edx
mov byte [SWAPPED], 0
movzx ecx, word [esi + UNIT_TYPE]
cmp ecx, TYPES
jae ac_done
cmp byte [ecx + FLAGS], 0
je ac_done
mov eax, [OWNER]
cmp eax, [esi + UNIT_COLOUR]
jne ac_done
imul eax, esi, 0x9E3779B1
shr eax, 29
inc eax
mov ecx, 1
ac_find:
cmp [ecx * 4 + SLOTS], eax
je ac_found
inc ecx
cmp ecx, 8
jbe ac_find
mov ecx, eax
ac_found:
cmp ecx, 1
je ac_swap
cmp ecx, 4
jne ac_set
ac_swap:
xor ecx, 5
ac_set:
mov [OWNER], ecx
mov byte [SWAPPED], 1
ac_done:
pop edx
pop ecx
pop eax
cmp dword [FLAG], 0
jmp BACK
]]

local GUARD = [[
shl ecx, 8
cmp byte [SWAPPED], 0
je ag_done
push esi
push edi
push ecx
lea esi, [edx + 0x258]
lea edi, [edx + 0x458]
mov ecx, 128
cld
repe cmpsd
pop ecx
pop edi
pop esi
jne ag_done
xor ecx, ecx
ag_done:
lea edx, [edx + ecx * 2 + 0x58]
jmp BACK
]]

local function scan(pattern, what)
  local ok, address = pcall(core.AOBScan, pattern)
  if not ok or address == nil or address == 0 then
    log(ERROR, "animal-colours: " .. what .. " not found; nothing changed")
    return nil
  end
  return address
end

local M = {}

function M:enable(config)
  config = type(config) == "table" and config or {}
  if config.enabled ~= true then return end
  local draw = scan(DRAW_AOB, "the unit drawing")
  local slots = scan(SLOTS_AOB, "the colour choice")
  if not draw or not slots then return end
  local owner = core.readInteger(draw + DRAW.owner)
  if owner ~= core.readInteger(slots + 1) then
    log(ERROR, "animal-colours: the drawing code is not the one this module knows; nothing changed")
    return
  end
  local flags = core.allocate(TYPES, true)
  local swapped = core.allocate(4, true)
  local chosen = {}
  for _, group in ipairs(GROUPS) do
    local on = config[group.name]
    if on == nil then on = group.default end
    if on == true then
      chosen[#chosen + 1] = group.name
      for _, unitType in ipairs(group.types) do core.writeByte(flags + unitType, 1) end
    end
  end
  if #chosen == 0 then return end
  local units = core.readInteger(draw + DRAW.field) - UNIT.marked
  local stub = core.allocateAssembly(TEMPLATE, {
    UNIT_TYPE = units + UNIT.type, UNIT_COLOUR = units + UNIT.colour, TYPES = TYPES, FLAGS = flags,
    OWNER = owner, SLOTS = core.readInteger(slots + CHOICE.slots), FLAG = core.readInteger(draw + DRAW.flag),
    BACK = draw + DRAW.site + DRAW.size, SWAPPED = swapped,
  })
  local choice = slots + CHOICE.site
  local guard = core.allocateAssembly(GUARD, { SWAPPED = swapped, BACK = choice + CHOICE.size })
  core.writeCode(choice, { 0xE9, core.itob(core.getRelativeAddress(choice, guard, -5)), 0x90, 0x90 })
  local site = draw + DRAW.site
  core.writeCode(site, { 0xE9, core.itob(core.getRelativeAddress(site, stub, -5)), 0x90, 0x90 })
  log(INFO, "animal-colours: coats vary for " .. table.concat(chosen, ", "))
end

function M:disable() end

return M
