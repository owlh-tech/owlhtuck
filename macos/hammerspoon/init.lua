-- ============================================================================
-- Stash Mode för Hammerspoon (v84, flera skärmar)
--
-- Varje skärm har egen scen, egna rännor, eget huvudfönster och egen stapel.
-- Vid en kant som gränsar till en annan skärm parkeras rutan över på grannen
-- (macOS vägrar lägga fönster "utanför" en sådan kant). Scen i mitten, rännor på sidorna. Stashade fönster ligger alla på samma
-- tuck line i rännan med en lika bred remsa synlig, på den höjd de stod.
-- Pekaren avgör poserna: vila på en stash -> peek. Vila på scenen -> tillbaka.
--
-- Cmd+Alt+H / Left   : stasha fokuserat fönster till vänster
-- Cmd+Alt+L / Right  : stasha fokuserat fönster till höger
-- Cmd+Alt+Return     : stash fokuserad -> avstasha; scenfönster -> blir huvud, alla andra stashas
-- Cmd+Alt+M          : stasha alla andra (fokuserat fyller scenen). Space är upptagen av macOS
-- Cmd+Alt+U          : avstasha allt
-- Cmd+Alt+Shift+U    : stäng av läget, allt återställs
-- Cmd+Alt+D          : felsökning i Console
-- Cmd+drag           : flytta fönster in i / ut ur / längs rännan (ghost visar landning)
-- Cmd+klick på stash : byt plats med huvudfönstret
-- Skaka under Cmd+drag : stasha alla andra
-- ============================================================================

-- Inställningar --------------------------------------------------------------

local GUTTER_FRAC    = 0.16   -- rännans bredd som andel av skärmbredden
local GUTTER_MIN, GUTTER_MAX = 160, 420   -- bred skärm: rännan hålls inom detta spann (px)
local COMPACT_ASPECT = 1.9    -- aspekt under detta = laptop (remsa + taggar)
local STAGE_MARGIN   = 100    -- compact: fast rännbredd (remsa 76 + tagg)
local STRIP_PX       = 76     -- compact: px av fönstret som sticker in på skärmen (0 = bara taggen)
local STRIP_FRAC_WIDE = 0.12  -- bred skärm: remsan som andel av rännan
local MIN_STAGE_W    = 900
local SIDES          = { left = true, right = true }
local DOCK_W_FRAC, DOCK_H_FRAC = 0.30, 0.40   -- standardstorlek om appen saknar minne
local DOCK_W_MAX, DOCK_H_MAX   = 0.50, 0.90   -- tak som andel av skärmen
local MIN_STASH_H    = 120
local SAMPLE_MS, DWELL = 50, 3
local FOCUS_SETTLE   = 0.14
local CLICK_SLOP     = 6
local HOLD_STILL_PX, HOLD_MS, HOLD_TRAVEL, HOLD_DISARM = 12, 0.45, 80, 48
local SHAKE_REV, SHAKE_MS, SHAKE_LEG, SHAKE_COOLDOWN = 4, 0.7, 60, 1.0
local NUDGE_NEAR, NUDGE_STEP, NUDGE_TRIES = 48, 72, 8
local STACK, STACK_GAP = true, 12   -- stapla rutorna uppifrån i ankomstordning (specen gör det inte)
local SPINES         = true   -- app-etikett på remsan (compact)
local SPINE_RUN, SPINE_RUN_MIN, SPINE_W = 150, 44, 22   -- SPINE_W = taggens tjocklek
local CLICK_HOLD     = false
local BADGES         = true   -- visa Dock-badge (olästa) i taggen
local BADGE_POLL     = 2.0
local STASH_APP_SIBLINGS = true  -- Cmd+Alt+H/L tar med appens övriga fönster till samma sida
local PEEK_MARGIN    = 5      -- px runt en utfälld ruta som fortfarande räknas som rutan
local PEEK_OUTLINE   = false  -- rita ram i marginalen
local MIN_ELIGIBLE_W, MIN_ELIGIBLE_H = 400, 300
local IGNORE_APPS = {
  ["Hammerspoon"] = true, ["SecurityAgent"] = true, ["UserNotificationCenter"] = true,
  ["CoreServicesUIAgent"] = true, ["Notification Center"] = true, ["Control Center"] = true,
  ["Spotlight"] = true, ["Dock"] = true, ["loginwindow"] = true, ["Installer"] = true,
}
local SETTINGS_KEY, SIZES_KEY = "stash.v80", "stash.v83.sizes"

-- Tillstånd ----------------------------------------------------------------
-- rec = { id, win, side, y, w, h, pose, depth, app, pre, real }

local recs, byId = {}, {}
local mains = {}          -- skärm-uuid -> { id, pre }
local enabled = false
local nextDepth = 1
local sizes = hs.settings.get(SIZES_KEY) or {}
local spines = {}
local outline = nil
local badges = {}   -- appnamn -> text
local pendingKey, pendingN, lastKey = nil, 0, nil
local dragging = false
local outRec

-- Hjälp --------------------------------------------------------------------------

local function R(x, y, w, h) return hs.geometry.rect(x, y, w, h) end
local function same(a, b)
  return a and b and math.abs(a.x - b.x) <= 1 and math.abs(a.y - b.y) <= 1
     and math.abs(a.w - b.w) <= 1 and math.abs(a.h - b.h) <= 1
end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function isOut(r) return r.pose == "peek" or r.pose == "held" end

-- Finns en annan skärm direkt till vänster/höger om denna?
local function hasNeighbor(scr, side)
  local f = scr:frame()
  for _, o in ipairs(hs.screen.allScreens()) do
    if o:id() ~= scr:id() then
      local g = o:frame()
      local vert = g.y < f.y + f.h and g.y + g.h > f.y
      if vert then
        if side == "left"  and math.abs((g.x + g.w) - f.x) < 2 then return true end
        if side == "right" and math.abs(g.x - (f.x + f.w)) < 2 then return true end
      end
    end
  end
  return false
end

local function zonesFor(scr)
  local sf = scr:frame()
  local compact = (sf.w / sf.h) < COMPACT_ASPECT
  local G = compact and STAGE_MARGIN or clamp(math.floor(sf.w * GUTTER_FRAC), GUTTER_MIN, GUTTER_MAX)
  local strip = compact and STRIP_PX or math.floor(G * STRIP_FRAC_WIDE)
  local sides = { left = SIDES.left, right = SIDES.right }
  local nb = { left = hasNeighbor(scr, "left"), right = hasNeighbor(scr, "right") }
  local n = (sides.left and 1 or 0) + (sides.right and 1 or 0)
  if n == 2 and sf.w - 2 * G < MIN_STAGE_W then sides.left = false; n = 1 end
  return { uuid = scr:getUUID(), scr = scr, sf = sf, compact = compact, G = G, strip = strip, sides = sides, nb = nb,
           stage = R(sf.x + (sides.left and G or 0), sf.y, sf.w - n * G, sf.h) }
end

local ZS = {}                           -- uuid -> zon
local function rebuildZones()
  ZS = {}
  for _, scr in ipairs(hs.screen.allScreens()) do ZS[scr:getUUID()] = zonesFor(scr) end
end
rebuildZones()

local function zoneOf(r) return ZS[r.scr] or zonesFor(hs.screen.mainScreen()) end
local function zoneAt(pt)
  for _, z in pairs(ZS) do if hs.geometry.point(pt.x, pt.y):inside(z.sf) then return z end end
  return ZS[hs.screen.mainScreen():getUUID()]
end
local function zoneForWin(win)
  local scr = win:screen() or hs.screen.mainScreen()
  return ZS[scr:getUUID()] or zonesFor(scr)
end
local function pickSide(z, side)
  if z.sides[side] then return side end
  return z.sides.left and "left" or z.sides.right and "right" or nil
end

-- Var fönstret ska vara, givet pose. Ren funktion.
local function place(r, z)
  local sf = z.sf
  if isOut(r) then
    local x = (r.side == "left") and sf.x or (sf.x + sf.w - r.w)
    return R(x, clamp(r.y, sf.y, sf.y + sf.h - r.h), r.w, r.h)
  end
  local x = (r.side == "left") and (sf.x - (r.w - z.strip)) or (sf.x + sf.w - z.strip)
  return R(x, r.y, r.w, r.h)
end

-- Rutor på samma skärm och sida
local function sideRecs(side, excludeId, scrUUID)
  local t = {}
  for _, r in ipairs(recs) do
    if r.side == side and r.id ~= excludeId and (scrUUID == nil or r.scr == scrUUID) then t[#t + 1] = r end
  end
  return t
end

local function nudgeY(r, y)
  local cy = y + r.h / 2
  local function clash(c)
    for _, o in ipairs(sideRecs(r.side, r.id, r.scr)) do
      if math.abs((o.y + o.h / 2) - c) < NUDGE_NEAR then return true end
    end
    return false
  end
  if not clash(cy) then return y end
  for i = 1, NUDGE_TRIES do
    local off = NUDGE_STEP * math.ceil(i / 2) * ((i % 2 == 1) and 1 or -1)
    if not clash(cy + off) then return y + off end
  end
  return y
end

-- Längsta obetäckta löpning av ett fönsters remsa (de med högre djup ligger över)
local function runs(r, others, useZ)
  local y0, y1 = r.y, r.y + r.h
  local cuts = {}
  for _, o in ipairs(others) do
    local over = useZ and (o.z or 1e9) < (r.z or 1e9) or (not useZ and o.depth > r.depth)
    if over then cuts[#cuts + 1] = { math.max(y0, o.y), math.min(y1, o.y + o.h) } end
  end
  table.sort(cuts, function(a, b) return a[1] < b[1] end)
  local bestLen, bestY, cur = 0, y0, y0
  for _, c in ipairs(cuts) do
    if c[2] > c[1] then
      if c[1] - cur > bestLen then bestLen, bestY = c[1] - cur, cur end
      cur = math.max(cur, c[2])
    end
  end
  if y1 - cur > bestLen then bestLen, bestY = y1 - cur, cur end
  return bestLen, bestY
end

-- Nyankomst viker: flytta minsta sträckan som låter alla andra visa sitt namn
local function spineSolve(r)
  local Z = zoneOf(r)
  if not (SPINES and Z.compact) then return end
  local others = sideRecs(r.side, r.id, r.scr)
  local function ok(y, need)
    local saved = r.y; r.y = y
    local all = { table.unpack(others) }; all[#all + 1] = r
    local good = true
    for _, o in ipairs(others) do if runs(o, all) < need then good = false break end end
    r.y = saved
    return good
  end
  for _, need in ipairs({ SPINE_RUN, SPINE_RUN_MIN }) do
    if ok(r.y, need) then return end
    local lo, hi = Z.sf.y - r.h / 2, Z.sf.y + Z.sf.h - r.h / 2
    for step = 10, Z.sf.h, 10 do
      for _, y in ipairs({ r.y + step, r.y - step }) do
        if y >= lo and y <= hi and ok(y, need) then r.y = y return end
      end
    end
  end
end

-- Verklig ram --------------------------------------------------------------------

local function readReal(r)
  local ok, f = pcall(function() return r.win:frame() end)
  if ok and f then r.real = f end
  return ok and f
end

local function apply(r)
  local Z = zoneOf(r)
  local target = place(r, Z)
  if same(r.real, target) then return end
  pcall(function() r.win:setFrame(target, 0) end)
  readReal(r)
  if r.real and (math.abs(r.real.w - target.w) > 1 or math.abs(r.real.h - target.h) > 1) then
    r.w, r.h = r.real.w, r.real.h          -- appen vägrade: räkna om med verklig storlek
    local t2 = place(r, Z)
    if not same(r.real, t2) then pcall(function() r.win:setFrame(t2, 0) end); readReal(r) end
  end
end

local function applyAll() for _, r in ipairs(recs) do apply(r) end end

local function drawSpines()
  for _, c in ipairs(spines) do c:delete() end
  spines = {}
  if not (enabled and SPINES) then return end
  for _, r in ipairs(recs) do r.tag = nil end
  for _, r in ipairs(recs) do
    local Z = zoneOf(r)
    local sf, out = Z.sf, outRec(r.scr)
    if Z.compact and not (out and out.side == r.side) then   -- sidan med en utfälld ruta visar inga taggar
      local others = {}
      for _, o in ipairs(sideRecs(r.side, r.id, r.scr)) do if o ~= out then others[#others + 1] = o end end
      local len, y = runs(r, others, false)
      local y0 = math.max(y, sf.y)
      local y1 = math.min(y + len, sf.y + sf.h)
      len = y1 - y0
      if len >= SPINE_RUN_MIN then
        -- Kapsel: appnamn i fetstil, titel dämpad, badge i rött. Lika lång som texten.
        local title = (r.win:title() or ""):gsub("^%s+", "")
        local badge = BADGES and badges[r.app]
        local nameStr = hs.styledtext.new(r.app, { font = { name = ".AppleSystemUIFontBold", size = 11 },
                                                   color = { white = 1, alpha = 0.95 } })
        local parts = { nameStr }
        if badge then
          parts[#parts + 1] = hs.styledtext.new("  " .. badge, { font = { name = ".AppleSystemUIFontBold", size = 11 },
                                                                  color = { red = 1, green = 0.45, blue = 0.4, alpha = 1 } })
        end
        if title ~= "" and title ~= r.app then
          parts[#parts + 1] = hs.styledtext.new("  " .. title, { font = { name = ".AppleSystemUIFont", size = 11 },
                                                                  color = { white = 0.75, alpha = 0.9 } })
        end
        local styled = parts[1]
        for i = 2, #parts do styled = styled .. parts[i] end
        local PADX, PADY = 10, 3
        local maxText = len - 8 - 2 * PADX
        local size = hs.drawing.getTextDrawingSize(styled)
        local textW = math.min(size.w, maxText)
        local capLen = textW + 2 * PADX
        local pad = math.floor((Z.G - Z.strip - SPINE_W) / 2)
        local x = (r.side == "left") and (sf.x + Z.strip + pad) or (sf.x + sf.w - Z.strip - pad - SPINE_W)
        local gx = (r.side == "left") and sf.x or (sf.x + sf.w - Z.G)
        r.tag = R(gx, y0, Z.G, len)
        local c = hs.canvas.new(R(x, y0 + 4, SPINE_W, capLen))
        c:level(hs.canvas.windowLevels.floating)
        -- Båda sidor läses uppifrån och ner (som i referensen): rotera 90 grader
        local m = hs.canvas.matrix.translate(SPINE_W, 0):rotate(90)
        c:appendElements(
          { type = "rectangle", action = "fill", fillColor = { white = 0.11, alpha = 0.92 },
            roundedRectRadii = { xRadius = SPINE_W / 2, yRadius = SPINE_W / 2 } },
          { type = "text", text = styled, textLineBreak = "truncateTail",
            frame = { x = PADX, y = PADY, w = textW, h = SPINE_W - 2 * PADY },
            transformation = m })
        c:show()
        spines[#spines + 1] = c
      end
    end
  end
end

local function drawOutline()
  if outline then outline:delete(); outline = nil end
  if not (enabled and PEEK_OUTLINE) then return end
  local out = outRec()
  if not out or not out.real then return end
  local f = out.real
  outline = hs.canvas.new(R(f.x - PEEK_MARGIN, f.y - PEEK_MARGIN, f.w + 2 * PEEK_MARGIN, f.h + 2 * PEEK_MARGIN))
  outline:level(hs.canvas.windowLevels.floating)
  outline:appendElements({ type = "rectangle", action = "stroke", strokeWidth = 1.5,
    strokeColor = { white = 1, alpha = 0.35 }, roundedRectRadii = { xRadius = 14, yRadius = 14 },
    frame = { x = 1, y = 1, w = f.w + 2 * PEEK_MARGIN - 2, h = f.h + 2 * PEEK_MARGIN - 2 } })
  outline:show()
end

-- Persistens -----------------------------------------------------------------------

local function T(f) return { x = f.x, y = f.y, w = f.w, h = f.h } end
local function save()
  if not enabled then hs.settings.set(SETTINGS_KEY, nil) return end
  local t = { mains = {}, recs = {} }
  for uuid, m in pairs(mains) do t.mains[uuid] = { id = m.id, pre = m.pre and T(m.pre) } end
  for _, r in ipairs(recs) do
    t.recs[#t.recs + 1] = { id = r.id, side = r.side, y = r.y, w = r.w, h = r.h, scr = r.scr,
                            pre = T(r.pre), depth = r.depth, app = r.app }
  end
  hs.settings.set(SETTINGS_KEY, t)
end

-- Modell -------------------------------------------------------------------------

local function eligible(win)
  if not win or not win:isStandard() or win:isMinimized() then return false end
  local ok, fs = pcall(function() return win:isFullScreen() end)
  if ok and fs then return false end
  local app = win:application()
  if app and IGNORE_APPS[app:name()] then return false end
  local ok2, sub = pcall(function() return win:subrole() end)
  if ok2 and sub and sub ~= "AXStandardWindow" then return false end
  local f = win:frame()
  return f and f.w >= MIN_ELIGIBLE_W and f.h >= MIN_ELIGIBLE_H
end

-- Stapel: uppifrån i djupordning per skärm och sida, kaskad om det inte får plats
local function stackSide(z, side)
  local list = sideRecs(side, nil, z.uuid)
  table.sort(list, function(a, b) return a.depth < b.depth end)
  local n = #list
  if n == 0 then return end
  local avail, total = z.sf.h, 0
  for _, r in ipairs(list) do total = total + r.h end
  local step = STACK_GAP
  if n > 1 and total + (n - 1) * STACK_GAP > avail then step = math.floor((avail - total) / (n - 1)) end
  local y = z.sf.y
  for _, r in ipairs(list) do
    r.y = y
    y = y + math.max(r.h + step, SPINE_RUN)
  end
  for _, r in ipairs(list) do r.y = math.min(r.y, z.sf.y + z.sf.h - math.floor(r.h / 2)) end
end
local function stackAll()
  for _, z in pairs(ZS) do stackSide(z, "left"); stackSide(z, "right") end
end

local function refresh()
  table.sort(recs, function(a, b) return a.depth < b.depth end)
  if STACK then stackAll() end
  applyAll()
  if STACK then stackAll(); applyAll() end   -- en gång till med verkliga höjder
  drawSpines()
  save()
  lastKey = nil            -- något ändrades under pekaren: rapportera om vid nästa sampling
end

-- Storleksminne lagras som andel av skärmen, så det skalar mellan laptop och extern skärm
local function arrivalSize(app, z)
  local m = sizes[app]
  local fw, fh = DOCK_W_FRAC, DOCK_H_FRAC
  if m and m.fw then fw, fh = m.fw, m.fh end
  fw, fh = math.min(fw, DOCK_W_MAX), math.min(fh, DOCK_H_MAX)
  return math.floor(z.sf.w * fw), math.max(MIN_STASH_H, math.floor(z.sf.h * fh))
end

-- Stasha fönster till side på den skärm fönstret står. cy = mitthöjd (nil = där fönstret stod)
local function stash(win, side, cy)
  if not eligible(win) then return end
  local Z = zoneForWin(win)
  side = pickSide(Z, side)
  if not side then return end
  local id = win:id()
  local f = win:frame()
  local r = byId[id]
  if r then
    r.side = side; r.scr = Z.uuid
  else
    local m = mains[Z.uuid]
    if m and m.id == id then mains[Z.uuid] = nil end
    local app = win:application()
    r = { id = id, win = win, side = side, scr = Z.uuid, pose = "rest", depth = nextDepth,
          app = app and app:name() or "?", pre = f:copy(), real = f }
    nextDepth = nextDepth + 1
    r.w, r.h = arrivalSize(r.app, Z)
    recs[#recs + 1] = r; byId[id] = r
    r.y = f.y
    apply(r)
  end
  cy = cy or (f.y + f.h / 2)
  r.y = nudgeY(r, math.floor(cy - r.h / 2))
  r.y = clamp(r.y, Z.sf.y - r.h / 2, Z.sf.y + Z.sf.h - r.h / 2)
  spineSolve(r)
  r.pose = "landing"
  refresh()
end

local function unstash(id, dropPoint)
  local r = byId[id]
  if not r then return end
  for i, x in ipairs(recs) do if x == r then table.remove(recs, i) break end end
  byId[id] = nil
  local pre = r.pre
  local Z = zoneOf(r)
  local f = R(pre.x, pre.y, pre.w, pre.h)
  if dropPoint then
    f.x = clamp(dropPoint.x - pre.w / 2, Z.sf.x, Z.sf.x + Z.sf.w - pre.w)
    f.y = clamp(dropPoint.y - pre.h / 2, Z.sf.y, Z.sf.y + Z.sf.h - pre.h)
  end
  pcall(function() r.win:setFrame(f, 0) end)
  refresh()
end

local function stashOthers(keep)
  if not eligible(keep) then return end
  local keepId = keep:id()
  local Z = zoneForWin(keep)
  local list = {}
  for _, w in ipairs(hs.window.visibleWindows()) do
    local id = w:id()
    if id and id ~= keepId and not byId[id] and w:screen() and w:screen():getUUID() == Z.uuid and eligible(w) then
      local f = w:frame()
      if f:intersect(Z.stage).w > 0 then list[#list + 1] = { win = w, f = f } end
    end
  end
  table.sort(list, function(a, b) return a.f.y < b.f.y end)
  for _, e in ipairs(list) do
    local side = (e.f.x + e.f.w / 2 < Z.sf.x + Z.sf.w / 2) and "left" or "right"
    stash(e.win, side, e.f.y + e.f.h / 2)
  end
  if byId[keepId] then unstash(keepId) end
  local m = mains[Z.uuid]
  if not m or m.id ~= keepId then mains[Z.uuid] = { id = keepId, pre = keep:frame():copy() } end
  keep:setFrame(Z.stage, 0)
  keep:focus()
  refresh()
end

local function unstashAll()
  for _, r in ipairs({ table.unpack(recs) }) do unstash(r.id) end
end

local function modeOff()
  unstashAll()
  for _, m in pairs(mains) do
    local w = hs.window.get(m.id)
    if w and m.pre then w:setFrame(m.pre, 0) end
  end
  mains, enabled = {}, false
  drawSpines(); drawOutline()
  hs.settings.set(SETTINGS_KEY, nil)
  hs.alert.show("Stash av")
end

-- Pose-maskin ---------------------------------------------------------------------
-- rest och tucked är samma plats här (allt ligger på tuck line); tabellen behålls från specen

local TABLE = {
  rest    = { enter = "peek", leaveStage = "tucked", stageFocused = "tucked", press = "held", landed = "landing" },
  tucked  = { enter = "peek", press = "held", landed = "landing" },
  peek    = { ["enter:other"] = "rest", leaveStage = "tucked", stageFocused = "tucked", press = "held",
              ["press:other"] = "rest", pressOut = "tucked", zonesChanged = "rest", landed = "landing" },
  held    = { release = "peek", ["press:other"] = "peek", pressOut = "peek", landed = "landing" },
  landing = { ["enter:other"] = "rest", leaveEdge = "rest", leaveStage = "tucked",
              stageFocused = "tucked", press = "held", pressOut = "tucked", zonesChanged = "rest" },
}

outRec = function(scrUUID)
  for _, r in ipairs(recs) do
    if isOut(r) and (scrUUID == nil or r.scr == scrUUID) then return r end
  end
end

local function focusMain(scrUUID)
  local m = scrUUID and mains[scrUUID]
  if not m then return end
  local w = hs.window.get(m.id)
  if w then w:focus() end
end

-- Z-ordning efter återgång: hela sidan i kanonisk djupordning (lägst först), sen huvud.
-- macOS saknar z-API utan fokus, så detta är den enda fokusbursten som tillåts.
local function restack(prev)
  local list = {}
  for _, o in ipairs(sideRecs(prev.side, prev.id, prev.scr)) do
    if o.depth > prev.depth then list[#list + 1] = o end   -- bara de som ska ligga ovanpå den
  end
  table.sort(list, function(a, b) return a.depth < b.depth end)
  for _, o in ipairs(list) do pcall(function() o.win:focus() end) end
  focusMain(prev.scr)
end

-- Ta upp användarens egen resize av en utfälld ruta som dess nya storlek
local function adoptSize(r)
  if not readReal(r) then return end
  local f = r.real
  if math.abs(f.w - r.w) > 8 or math.abs(f.h - r.h) > 8 then
    r.w, r.h = f.w, f.h
    local Z = zoneOf(r)
    sizes[r.app] = { fw = f.w / Z.sf.w, fh = f.h / Z.sf.h }
    hs.settings.set(SIZES_KEY, sizes)
    r.y = clamp(r.y, Z.sf.y - r.h / 2, Z.sf.y + Z.sf.h - r.h / 2)
    spineSolve(r)            -- den som växte viker, så ingen annan tappar sitt namn
    save()
  end
end

local function handle(ev, id)
  local wasOut = outRec()
  if wasOut then adoptSize(wasOut) end
  local changed = false
  for _, r in ipairs(recs) do
    local key = ev
    if id ~= nil then key = (r.id == id) and ev or (ev .. ":other") end
    if ev == "release" and CLICK_HOLD then key = nil end
    local to = key and TABLE[r.pose] and TABLE[r.pose][key]
    if to and to ~= r.pose then r.pose = to; changed = true end
  end
  if not changed then return end
  applyAll()
  local nowOut = outRec()
  if nowOut and nowOut ~= wasOut then
    pcall(function() nowOut.win:focus() end)
  elseif wasOut and not nowOut then
    restack(wasOut)
  end
  drawSpines()
  drawOutline()
end

-- Pekarsampler ----------------------------------------------------------------------

local function classify()
  local pt = hs.mouse.absolutePosition()
  local p = hs.geometry.point(pt.x, pt.y)
  local Z = zoneAt(pt)
  local out = outRec()
  if out and out.real then
    local f = out.real
    if p:inside(R(f.x - PEEK_MARGIN, f.y - PEEK_MARGIN, f.w + 2 * PEEK_MARGIN, f.h + 2 * PEEK_MARGIN)) then
      return "stash", out.id
    end
  end
  for i = #recs, 1, -1 do
    local r = recs[i]
    if not isOut(r) and r.scr == Z.uuid then
      if r.tag and p:inside(r.tag) then return "stash", r.id end
      if Z.strip > 0 and r.real and p:inside(r.real) then return "stash", r.id end
    end
  end
  if p:inside(Z.stage) then return "stage" end
  return "edge"
end

local function sample()
  if not enabled or dragging or #recs == 0 then return end
  local out = outRec()
  if out then
    local before = out.real
    readReal(out)
    if before and out.real and not same(before, out.real) then drawOutline() end
  end
  local kind, id = classify()
  local key = kind .. ":" .. tostring(id)
  if key == pendingKey then pendingN = pendingN + 1 else pendingKey, pendingN = key, 1 end
  if pendingN >= DWELL and key ~= lastKey then
    lastKey = key
    if kind == "stash" then handle("enter", id)
    elseif kind == "stage" then handle("leaveStage")
    else handle("leaveEdge") end
  end
end
Sampler = hs.timer.doEvery(SAMPLE_MS / 1000, sample)

local focusTimer = nil
WinFilter = hs.window.filter.new():setDefaultFilter{}
WinFilter:subscribe(hs.window.filter.windowFocused, function(w)
  if not enabled or not w or byId[w:id()] then return end
  if focusTimer then focusTimer:stop() end
  focusTimer = hs.timer.doAfter(FOCUS_SETTLE, function()
    focusTimer = nil
    if classify() ~= "stash" then handle("stageFocused") end
  end)
end)
WinFilter:subscribe(hs.window.filter.windowDestroyed, function(w)
  local id = w and w:id()
  if id and byId[id] then
    for i, r in ipairs(recs) do if r.id == id then table.remove(recs, i) break end end
    byId[id] = nil; refresh()
  end
  for uuid, m in pairs(mains) do if m.id == id then mains[uuid] = nil; save() end end
end)

-- Mus: press / release, Cmd+drag, Cmd+klick-swap, shake ---------------------------------

local drag = nil

local function dropSide(pt)
  local Z = zoneAt(pt)
  if pt.x < Z.stage.x and Z.sides.left then return "left", Z end
  if pt.x >= Z.stage.x + Z.stage.w and Z.sides.right then return "right", Z end
  return nil, Z
end

local function drawGhost(d)
  local pt = hs.mouse.absolutePosition()
  local side, Z = dropSide(pt)
  local f = d.win:frame()
  local g
  if side then
    local w, h = f.w, f.h
    if not d.rec then w, h = arrivalSize(d.win:application() and d.win:application():name() or "?", Z) end
    local x = (side == "left") and (Z.sf.x - (w - Z.strip)) or (Z.sf.x + Z.sf.w - Z.strip)
    g = R(x, f.y, w, h)
  elseif d.rec and not d.armed then
    g = place(d.rec, zoneOf(d.rec))
  else
    local w, h = d.rec and d.rec.pre.w or f.w, d.rec and d.rec.pre.h or f.h
    g = d.rec and R(pt.x - w / 2, pt.y - h / 2, w, h) or f
  end
  if d.ghost then d.ghost:delete() end
  d.ghost = hs.canvas.new(g)
  d.ghost:level(hs.canvas.windowLevels.overlay)
  d.ghost:appendElements({ type = "rectangle", action = "stroke", strokeWidth = 2,
    strokeColor = { white = 1, alpha = 0.7 }, strokeDashPattern = { 6, 4 },
    roundedRectRadii = { xRadius = 8, yRadius = 8 } })
  d.ghost:show()
end

local lastShake = 0
local function shakeCheck(d, pt)
  local now = hs.timer.secondsSinceEpoch()
  local dx = pt.x - d.lastPt.x
  local dir = dx > 0 and 1 or dx < 0 and -1 or 0
  if dir ~= 0 then
    if d.lastDir and dir ~= d.lastDir then
      if math.abs(pt.x - d.legStart.x) >= SHAKE_LEG then
        d.revs[#d.revs + 1] = now
        while #d.revs > 0 and now - d.revs[1] > SHAKE_MS do table.remove(d.revs, 1) end
        if #d.revs >= SHAKE_REV and now - lastShake > SHAKE_COOLDOWN then
          lastShake = now; d.revs = {}
          stashOthers(d.win)
        end
      end
      d.legStart = pt
    end
    d.lastDir = dir
  end
end

local function swap(r)
  local Z = zoneOf(r)
  local mm = mains[Z.uuid]
  local m = mm and hs.window.get(mm.id)
  local y, depth, side, h = r.y, r.depth, r.side, r.h
  unstash(r.id)
  r.win:setFrame(Z.stage, 0); r.win:focus()
  mains[Z.uuid] = { id = r.id, pre = r.pre }
  if m then
    stash(m, side, y + h / 2)
    local nr = byId[m:id()]
    if nr then nr.y = y; nr.depth = depth end
  end
  refresh()
end

local function endDrag(pt)
  local d = drag; drag = nil; dragging = false
  if d.ghost then d.ghost:delete() end
  if d.holdTimer then d.holdTimer:stop() end
  local moved = math.sqrt((pt.x - d.startPt.x) ^ 2 + (pt.y - d.startPt.y) ^ 2)
  if moved <= CLICK_SLOP then
    pcall(function() d.win:setFrame(d.startFrame, 0) end)
    if d.rec then
      if d.travel < CLICK_SLOP * 2 then swap(d.rec)                   -- klick
      else d.rec.pose = "rest"; apply(d.rec); refresh() end           -- ut och tillbaka: avbrutet
    end
    lastKey = nil
    return
  end
  local side, Zd = dropSide(pt)
  local f = d.win:frame()
  if side then
    if d.rec then
      d.rec.side = side; d.rec.scr = Zd.uuid; d.rec.y = f.y; d.rec.pose = "landing"
      spineSolve(d.rec); refresh()
    else
      stash(d.win, side, f.y + f.h / 2)
    end
  elseif d.rec then
    if d.armed then unstash(d.rec.id, pt) else d.rec.pose = "rest"; apply(d.rec); refresh() end
  end
  lastKey = nil
end

MouseTap = hs.eventtap.new({
  hs.eventtap.event.types.leftMouseDown, hs.eventtap.event.types.leftMouseUp,
  hs.eventtap.event.types.leftMouseDragged }, function(e)
  if not enabled then return false end
  local t = e:getType()
  local pt = hs.mouse.absolutePosition()
  local cmd = e:getFlags().cmd and not e:getFlags().alt

  if t == hs.eventtap.event.types.leftMouseDown then
    if cmd then
      local kind, id = classify()
      local win
      if kind == "stash" then win = byId[id].win
      else
        local p = hs.geometry.point(pt.x, pt.y)
        for _, w in ipairs(hs.window.orderedWindows()) do
          local f = w:frame()
          if f and p:inside(f) and eligible(w) then win = w break end
        end
      end
      if not win then return false end
      dragging = true
      drag = { win = win, rec = byId[win:id()], startPt = pt, startFrame = win:frame():copy(),
               travel = 0, lastPt = pt, revs = {}, legStart = pt, armed = false }
      if drag.rec and not isOut(drag.rec) then drag.rec.pose = "peek"; apply(drag.rec) end
      return true
    end
    local kind, id = classify()
    if kind == "stash" and byId[id] and isOut(byId[id]) then handle("press", id)
    else handle("pressOut") end
    return false
  end

  if t == hs.eventtap.event.types.leftMouseDragged then
    if not drag then return false end
    local d = drag
    local f = d.win:frame()
    local dx, dy = pt.x - d.lastPt.x, pt.y - d.lastPt.y
    d.travel = d.travel + math.sqrt(dx * dx + dy * dy)
    pcall(function() d.win:setTopLeft({ x = f.x + dx, y = f.y + dy }) end)
    shakeCheck(d, pt)
    if d.rec then                                            -- hold to commit över scenen
      if hs.geometry.point(pt.x, pt.y):inside(zoneAt(pt).stage) and d.travel >= HOLD_TRAVEL then
        if d.armPt and math.sqrt((pt.x - d.armPt.x) ^ 2 + (pt.y - d.armPt.y) ^ 2) > HOLD_DISARM then
          d.armed, d.armPt = false, nil
        end
        if not d.armed then
          if not d.stillPt or math.sqrt((pt.x - d.stillPt.x) ^ 2 + (pt.y - d.stillPt.y) ^ 2) > HOLD_STILL_PX then
            d.stillPt = pt
            if d.holdTimer then d.holdTimer:stop() end
            d.holdTimer = hs.timer.doAfter(HOLD_MS, function()
              if drag == d then d.armed = true; d.armPt = hs.mouse.absolutePosition(); drawGhost(d) end
            end)
          end
        end
      else
        d.armed, d.armPt, d.stillPt = false, nil, nil
        if d.holdTimer then d.holdTimer:stop(); d.holdTimer = nil end
      end
    end
    d.lastPt = pt
    drawGhost(d)
    return true
  end

  if t == hs.eventtap.event.types.leftMouseUp then
    if drag then endDrag(pt) return true end
    local out = outRec()
    if out and out.pose == "held" then handle("release", out.id) end
    lastKey = nil
    return false
  end
  return false
end)
MouseTap:start()

-- Storleksminne: fångas i handle() när rutan går tillbaka; timern är backup
ResizeTimer = hs.timer.doEvery(1.0, function()
  if not enabled or dragging then return end
  local out = outRec()
  if out then adoptSize(out) end
end)

-- Badges: Dock-ikonernas siffror via Accessibility, fallback "(3)" i fönstertiteln ----------

local function pollBadges()
  if not (enabled and BADGES) or #recs == 0 then return end
  local found = {}
  local dock = hs.application.get("Dock")
  local ax = dock and hs.axuielement.applicationElement(dock)
  if ax then
    local ok, lists = pcall(function() return ax:attributeValue("AXChildren") end)
    if ok and lists then
      for _, list in ipairs(lists) do
        local ok2, items = pcall(function() return list:attributeValue("AXChildren") end)
        if ok2 and items then
          for _, it in ipairs(items) do
            local t = it:attributeValue("AXTitle")
            local b = it:attributeValue("AXStatusLabel")
            if t and b and b ~= "" then found[t] = b end
          end
        end
      end
    end
  end
  local changed = false
  for _, r in ipairs(recs) do
    local b = found[r.app]
    if not b then
      local title = r.win:title() or ""
      b = title:match("^%((%d+)%)") or title:match("%((%d+)%)")
    end
    if badges[r.app] ~= b then badges[r.app] = b; changed = true end
  end
  if changed then drawSpines() end
end
BadgeTimer = hs.timer.doEvery(BADGE_POLL, pollBadges)

-- Skärmbyten -------------------------------------------------------------------------------

local zoneTimer = nil
local function zonesChanged()
  local old = ZS
  rebuildZones()
  local fallback = hs.screen.primaryScreen():getUUID()
  for _, r in ipairs(recs) do
    if not ZS[r.scr] then r.scr = fallback end            -- skärmen försvann: rädda till primär
    local z = ZS[r.scr]
    local o = old[r.scr]
    if o then
      r.y = math.floor(r.y * (z.sf.h / o.sf.h))
      r.w = math.floor(r.w * (z.sf.w / o.sf.w)); r.h = math.floor(r.h * (z.sf.h / o.sf.h))
    end
    if not z.sides[r.side] then r.side = pickSide(z, r.side) or r.side end
    r.y = clamp(r.y, z.sf.y - r.h / 2, z.sf.y + z.sf.h - r.h / 2)
  end
  for uuid, m in pairs(mains) do
    if not ZS[uuid] then mains[uuid] = nil
    else local w = hs.window.get(m.id); if w then w:setFrame(ZS[uuid].stage, 0) end end
  end
  handle("zonesChanged")
  refresh()
end
ScreenWatcher = hs.screen.watcher.new(function()
  if not enabled then return end
  if zoneTimer then zoneTimer:stop() end
  zoneTimer = hs.timer.doAfter(0.12, zonesChanged)
end)
ScreenWatcher:start()

-- Återta efter Reload Config ----------------------------------------------------------------

do
  local t = hs.settings.get(SETTINGS_KEY)
  if t and t.recs then
    for _, s in ipairs(t.recs) do
      local w = hs.window.get(s.id)
      if w then
        local r = { id = s.id, win = w, side = s.side, scr = s.scr, pose = "rest", depth = s.depth, app = s.app,
                    y = s.y, w = s.w, h = s.h, pre = s.pre }
        if not ZS[r.scr] then r.scr = (w:screen() or hs.screen.mainScreen()):getUUID() end
        recs[#recs + 1] = r; byId[r.id] = r
        nextDepth = math.max(nextDepth, r.depth + 1)
      end
    end
    for uuid, m in pairs(t.mains or {}) do
      if ZS[uuid] and hs.window.get(m.id) then
        mains[uuid] = { id = m.id, pre = m.pre and R(m.pre.x, m.pre.y, m.pre.w, m.pre.h) }
      end
    end
    if #recs > 0 or next(mains) then enabled = true; refresh() end
  end
end

-- Tangenter ---------------------------------------------------------------------------------

local mods = { "cmd", "alt" }
local function on() if not enabled then enabled = true; rebuildZones() end end
local function stashFocused(side)
  on()
  local w = hs.window.focusedWindow()
  if not w then return end
  stash(w, side)
  if STASH_APP_SIBLINGS and w:application() then
    local scr = w:screen()
    for _, o in ipairs(w:application():allWindows()) do
      if o:id() ~= w:id() and not byId[o:id()] and o:screen() == scr and eligible(o) then
        stash(o, side)
      end
    end
  end
end
hs.hotkey.bind(mods, "h",     function() stashFocused("left") end)
hs.hotkey.bind(mods, "left",  function() stashFocused("left") end)
hs.hotkey.bind(mods, "l",     function() stashFocused("right") end)
hs.hotkey.bind(mods, "right", function() stashFocused("right") end)
hs.hotkey.bind(mods, "return", function()
  local w = hs.window.focusedWindow()
  if not w then return end
  if byId[w:id()] then unstash(w:id()) else on(); stashOthers(w) end
end)
hs.hotkey.bind(mods, "m",     function() on(); stashOthers(hs.window.focusedWindow()) end)
hs.hotkey.bind(mods, "space", function() on(); stashOthers(hs.window.focusedWindow()) end)
hs.hotkey.bind(mods, "u", unstashAll)
hs.hotkey.bind({ "cmd", "alt", "shift" }, "u", modeOff)
hs.hotkey.bind(mods, "d", function()
  for uuid, z in pairs(ZS) do
    local m = mains[uuid]
    print(string.format("[stash] skärm %s %dx%d compact=%s G=%d grannar L=%s R=%s scen=%s huvud=%s",
      uuid:sub(1, 8), z.sf.w, z.sf.h, tostring(z.compact), z.G, tostring(z.nb.left), tostring(z.nb.right),
      tostring(z.stage), m and tostring(m.id) or "nil"))
  end
  for _, r in ipairs(recs) do
    local f = r.real or R(0, 0, 0, 0)
    print(string.format("[stash] %s d=%-2d %-5s %-8s %-14s y=%d %dx%d  verklig=%d,%d %dx%d",
      (r.scr or "?"):sub(1, 8), r.depth, r.side, r.pose, r.app:sub(1, 14), r.y, r.w, r.h, f.x, f.y, f.w, f.h))
  end
  hs.alert.show("Stashinfo i Console")
end)

hs.alert.show("Stash laddad")
