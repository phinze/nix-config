-- A rig's Recto pages (briefing, docs, tour) as a Rex block, drawn with Rex's
-- own Lua toolkit: no terminal program behind it. An experiment from the
-- recto-on-rex-blocks rig. It only reads what Recto saved, and answers chosen
-- here stay here until sending them is built.
--
-- rex.nix declares it with settings.mermaid, the program that draws a diagram.
local st, T = rex.tui.style, rex.text
local function c(l, d) return { light = l, dark = d } end
local ink, dim, blue, green, amber, mauve =
  c("#4c4f69", "#cdd6f4"), c("#7c7f93", "#8a8fa8"), c("#1e66f5", "#89b4fa"),
  c("#40a02b", "#a6e3a1"), c("#b35c00", "#f9c97c"), c("#8839ef", "#cba6f7")
local codebg, selbg = c("#e6e9ef", "#292c3c"), c("#dce6fb", "#2f3a56")
local cache = {}
-- Styles are made once per look: a draw builds a lot of spans.
local function sty(o)
  local k = table.concat({ o.fg and o.fg.dark or "", o.bg and o.bg.dark or "", o.bold and "b" or "",
    o.italic and "i" or "", o.link or "" }, "|")
  local s = cache[k]
  if not s then s = st{ fg = o.fg, bg = o.bg, bold = o.bold, italic = o.italic, link = o.link }; cache[k] = s end
  return s
end
local function with(o, x) local r = {} for k, v in pairs(o) do r[k] = v end for k, v in pairs(x) do r[k] = v end return r end

-- Inline Markdown to { text, look } pieces.
local function inline(s, base)
  local out, i = {}, 1
  local function add(t, o) if t ~= "" then out[#out + 1] = { t, o } end end
  while i <= #s do
    local best, kind, a, b, x, y
    for _, p in ipairs{ { "code", "`([^`]+)`" }, { "bold", "%*%*(.-)%*%*" }, { "link", "%[([^%]]+)%]%(([^%)]+)%)" }, { "ital", "%*([^%s%*][^%*]*)%*" } } do
      local f, l, m, n = s:find(p[2], i)
      if f and (not best or f < best) then best, kind, a, b, x, y = f, p[1], f, l, m, n end
    end
    if not best then add(s:sub(i), base) break end
    add(s:sub(i, a - 1), base)
    if kind == "code" then add(x, with(base, { fg = mauve, bg = codebg, bold = false }))
    elseif kind == "bold" then for _, p in ipairs(inline(x, with(base, { bold = true }))) do out[#out + 1] = p end
    elseif kind == "ital" then add(x, with(base, { italic = true }))
    else add(x, with(base, { fg = blue, link = y:find("^https?://") and y or nil })) end
    i = b + 1
  end
  return out
end

-- Wrap pieces to width, keeping each word's looks and never splitting between glued pieces.
local function wrap(pieces, width)
  local lines, line, used, word, wordw, gap = {}, {}, 0, {}, 0, nil
  local function flush()
    if #word == 0 then return end
    if gap and used > 0 and used + 1 + wordw > width then lines[#lines + 1] = line; line, used, gap = {}, 0, nil end
    if gap and used > 0 then line[#line + 1] = gap; used = used + 1 end
    for _, p in ipairs(word) do
      local t = p[1]
      while used + T.width(t) > width do
        local n = width - used
        if n < 1 then lines[#lines + 1] = line; line, used = {}, 0
        else
          local cut, w = 0, 0
          for ch in t:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            local cw = T.width(ch) if w + cw > n then break end
            w, cut = w + cw, cut + #ch
          end
          if cut == 0 then cut = #t end
          line[#line + 1] = { t:sub(1, cut), p[2] }; lines[#lines + 1] = line; line, used, t = {}, 0, t:sub(cut + 1)
        end
      end
      if t ~= "" then line[#line + 1] = { t, p[2] }; used = used + T.width(t) end
    end
    word, wordw, gap = {}, 0, nil
  end
  for _, p in ipairs(pieces) do
    local pos = 1
    while pos <= #p[1] do
      local a, b = p[1]:find("%s+", pos)
      local w = p[1]:sub(pos, (a or #p[1] + 1) - 1)
      if w ~= "" then word[#word + 1] = { w, p[2] }; wordw = wordw + T.width(w) end
      if not a then break end
      flush(); gap = { " ", p[2] }; pos = b + 1
    end
  end
  flush()
  if #line > 0 then lines[#lines + 1] = line end
  return lines
end

local function read_json(path)
  local s = rex.fs.read(path)
  return s and rex.json.decode(s) or nil
end

local function load(self)
  local s = read_json(self.cache.file)
  if not s then self.cache.pages = { { name = "Briefing", body = "Nothing saved for this rig yet." } } return end
  local pages = {}
  if s.brief then pages[1] = { name = "Briefing", body = s.brief } end
  for _, d in ipairs(s.docs or {}) do pages[#pages + 1] = { name = d.name == "tour" and "Tour" or d.name, body = d.body } end
  if #pages == 0 then pages[1] = { name = "Briefing", body = "No briefing yet." } end
  -- draw can't touch the disk, so quoted files are read here.
  local files = {}
  for _, p in ipairs(pages) do for path in p.body:gmatch("```recto ([^%s:]+)") do
    if not files[path] then files[path] = rex.fs.read(self.options.root .. "/" .. path) end end end
  self.cache.pages, self.cache.files, self.cache.width = pages, files, nil
end

-- Lay a page out as rows: { pieces, bar=look?, stop=index?, fill=look? }
local function layout(self, width)
  local C, S = self.cache, self.state
  local page = C.pages[S.page] or C.pages[1]
  local rows, stops = {}, {}
  local W = math.min(width - 2, 92)
  local function put(pieces, o) o = o or {}; o.p = pieces; rows[#rows + 1] = o end
  local function gap() if #rows > 0 and (#rows[#rows].p > 0 or rows[#rows].bar) then put({}) end end
  local function para(text, base, lead, hang, o)
    lead, hang = lead or {}, hang or 0
    for n, l in ipairs(wrap(inline(text, base), W - hang - (o and o.bar and 2 or 0))) do
      local r = {}
      if n == 1 and #lead > 0 then for _, x in ipairs(lead) do r[#r + 1] = x end
      elseif hang > 0 then r[1] = { (" "):rep(hang), base } end
      for _, x in ipairs(l) do r[#r + 1] = x end
      local ro = {} for k, v in pairs(o or {}) do ro[k] = v end
      put(r, ro)
    end
  end
  local prose
  function prose(lines, base, o)
    local buf = {}
    local function out() if #buf > 0 then para(table.concat(buf, " "), base, nil, 0, o); buf = {} end end
    local item
    local function outitem() if item then para(table.concat(item.t, " "), base, { { item.lead, { fg = blue } } }, T.width(item.lead), o); item = nil end end
    for _, l in ipairs(lines) do
      local ind, mark, rest = l:match("^(%s*)([-*])%s+(.*)$")
      if not mark then ind, mark, rest = l:match("^(%s*)(%d+%.)%s+(.*)$") end
      if mark then out(); outitem(); item = { lead = ind .. (mark:find("%d") and mark or "•") .. " ", t = { rest } }
      elseif l:match("^%s*$") then out(); outitem(); if o then put({}, { bar = o.bar }) else gap() end
      elseif item then item.t[#item.t + 1] = l:match("^%s*(.*)$")
      else buf[#buf + 1] = l end
    end
    out(); outitem()
  end
  local function stop(kind, x) x.kind = kind; stops[#stops + 1] = x; return #stops end
  local function ask(kind, id, lines)
    local q, choices, pick = {}, {}, nil
    for _, l in ipairs(lines) do
      if l:match("^pick:") then pick = l:match("^pick:%s*(.*)$")
      elseif kind == "ask" and l:match("^%- ") then choices[#choices + 1] = l:sub(3)
      else q[#q + 1] = l end
    end
    local ans = S.answers[page.name .. "/" .. id]
    local bar = { fg = ans and green or amber }
    gap()
    put({ { kind == "do" and "TO DO  " or "QUESTION  ", { fg = bar.fg, bold = true } }, { id, { fg = dim } } }, { bar = bar })
    prose(q, { fg = ink }, { bar = bar })
    if pick then put({}, { bar = bar }); para("**Agent's pick:** " .. pick, { fg = dim }, nil, 0, { bar = bar }) end
    put({}, { bar = bar })
    if kind == "do" then choices = { "done" } end
    for n, ch in ipairs(choices) do
      local on = ans == ch
      local k = stop("choice", { key = page.name .. "/" .. id, value = ch })
      local lead = (on and "● " or "○ ") .. n .. "  "
      para(ch, { fg = on and green or ink, bold = on }, { { lead, { fg = on and green or blue } } }, T.width(lead), { bar = bar, stop = k })
    end
    local own = ans and not (function() for _, ch in ipairs(choices) do if ch == ans then return true end end end)()
    local k = stop("own", { key = page.name .. "/" .. id, value = own and ans or "", title = id })
    para(own and ans or (kind == "do" and "add a note…" or "in my own words…"), { fg = own and green or dim, italic = not own },
      { { own and "● ✎  " or "○ ✎  ", { fg = own and green or blue } } }, 5, { bar = bar, stop = k })
    if ans then para("Held here, not sent to the agent yet. u takes it back.", { fg = dim, italic = true }, nil, 0, { bar = bar }) end
    put({})
  end
  local lines, i = {}, 1
  for l in (page.body .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = l end
  local buf = {}
  local function out() if #buf > 0 then prose(buf, { fg = ink }); buf = {} end end
  while i <= #lines do
    local l = lines[i]
    local fence = l:match("^```(.*)$")
    local h, t = l:match("^(#+)%s+(.*)$")
    if fence then
      out(); local body = {}; i = i + 1
      while i <= #lines and not lines[i]:match("^```%s*$") do body[#body + 1] = lines[i]; i = i + 1 end
      local w1, w2 = fence:match("^(%S*)%s*(%S*)")
      if w1 == "ask" or w1 == "do" then ask(w1, w2, body)
      elseif w1 == "recto" then
        gap(); local path, a, b = w2:match("^(.-):(%d+)%-?(%d*)$")
        put({ { path and "❝ " .. w2 or w2, { fg = blue, bold = true } } }, { fill = codebg })
        local src = path and (C.files or {})[path]
        if src then
          a = tonumber(a); b = tonumber(b) or a; local n = 0
          for s in (src .. "\n"):gmatch("(.-)\n") do n = n + 1
            if n > b then break end
            if n >= a then put({ { ("%5d  "):format(n), { fg = dim, bg = codebg } }, { (T.truncate((s:gsub("\t", "    ")), W - 8)), { fg = ink, bg = codebg } } }, { fill = codebg }) end
          end
        end
        put({})
      else
        gap()
        if w1 == "mermaid" then
          local k = stop("diagram", { key = "diagram", source = table.concat(body, "\n") })
          put({ { "◇ Diagram  ", { fg = blue, bold = true } }, { C.drawing or "enter or tap to open it", { fg = C.failed and amber or dim, italic = true } } }, { stop = k, fill = codebg })
        end
        for _, s in ipairs(body) do put({ { (T.truncate((s:gsub("\t", "    ")), W - 1)), { fg = w1 == "mermaid" and dim or ink, bg = codebg } } }, { fill = codebg }) end
        put({})
      end
    elseif h then
      out(); gap(); if #h <= 2 and #rows > 0 then put({}) end
      para(t, { fg = #h <= 2 and blue or ink, bold = true })
      if #h <= 2 then put({ { ("─"):rep(math.min(W, math.max(12, T.width(t)))), { fg = dim } } }) end
    else buf[#buf + 1] = l end
    i = i + 1
  end
  out()
  C.rows, C.stops, C.width = rows, stops, width
  S.stop = math.max(1, math.min(S.stop or 1, math.max(1, #stops)))
end

local function clamp(self) local C = self.cache; self.state.top = math.max(1, math.min(self.state.top, math.max(1, #(C.rows or {}) - (C.h or 1) + 1))) end
local function span_of(self, k) local a, b; for n, r in ipairs(self.cache.rows or {}) do if r.stop == k then a = a or n; b = n end end return a, b end
local function scroll(self, n) self.state.top = self.state.top + n; clamp(self); self:redraw() end
-- Step to the next choice when it's near; otherwise scroll toward it, so prose isn't jumped over.
local function step(self, dir)
  local S, C = self.state, self.cache
  local h = C.h or 20
  local k = S.stop
  local a = span_of(self, k)
  if not (a and (dir > 0 and a < S.top or dir < 0 and a > S.top + h - 1)) then k = k + dir end
  local x, y = span_of(self, k)
  if not x then return scroll(self, dir) end
  if x < S.top - 1 or y > S.top + h then return scroll(self, dir) end
  S.stop = k
  if x < S.top + 1 then S.top = x - 1 elseif y > S.top + h - 2 then S.top = y - h + 2 end
  clamp(self); self:redraw()
end
local function relayout(self) self.cache.width = nil; self:redraw() end
-- Lua blocks can't draw pictures on 1.1.0-preview.3 (no image method, and the
-- placeholder Kitty uses is replaced), so a diagram opens in Rex's viewer.
local function diagram(self, source)
  local C = self.cache
  if C.drawing and not C.failed then return end
  local narrow = (C.width or 80) < 100
  local function say(t, failed) C.drawing, C.failed = t, failed; relayout(self) end
  say("drawing…")
  local r, err = rex.exec({ rex.settings.mermaid, source, narrow and "narrow" or "wide" }, { timeout = 30 })
  if not r or not r.ok then return say("couldn't draw it: " .. tostring(err or r.stderr):sub(1, 80), true) end
  local me = rex.block(self.id)
  if C.viewer then rex.call("block.close", { session_id = me.session_id, block_id = C.viewer }) end
  local w, werr = rex.call("session.new_split", {
    session_id = me.session_id, anchor_id = self.id, side = "after",
    direction = narrow and "vertical" or "horizontal",
    layout = rex.layout.block{ flavor = "com.superlogical.viewer.file", options = { path = (r.stdout:gsub("%s+$", "")) } },
  })
  if not w then return say("couldn't open it: " .. tostring(werr):sub(1, 80), true) end
  C.viewer = w.block_ids and w.block_ids[1]
  say(nil)
end
local function choose(self)
  local s = (self.cache.stops or {})[self.state.stop]
  if not s then return end
  if s.kind == "diagram" then return diagram(self, s.source) end
  if s.kind == "own" then
    local t = self:input{ title = "Answer " .. s.title, value = s.value }
    if t and t ~= "" then self.state.answers[s.key] = t end
  else self.state.answers[s.key] = s.value end
  relayout(self)
end
local function page(self, d) local S = self.state; S.page = (S.page - 1 + d) % #self.cache.pages + 1; S.top, S.stop = 1, 1; relayout(self) end
local function key(n) return function(self) local s = self.cache.stops[self.state.stop]
  if not s then return end
  for k, x in ipairs(self.cache.stops) do if x.key == s.key then self.state.stop = math.min(k + n - 1, #self.cache.stops); if self.cache.stops[self.state.stop].key == s.key then choose(self) end return end end end end

local keys = {
  j = function(s) step(s, 1) end, down = function(s) step(s, 1) end, k = function(s) step(s, -1) end, up = function(s) step(s, -1) end,
  enter = choose, tab = function(s) page(s, 1) end, ["shift+tab"] = function(s) page(s, -1) end,
  space = function(s) scroll(s, (s.cache.h or 20) - 2) end, page_down = function(s) scroll(s, (s.cache.h or 20) - 2) end,
  page_up = function(s) scroll(s, 2 - (s.cache.h or 20)) end, ["ctrl+d"] = function(s) scroll(s, 10) end, ["ctrl+u"] = function(s) scroll(s, -10) end,
  g = function(s) scroll(s, -1e6) end, ["shift+g"] = function(s) scroll(s, 1e6) end,
  u = function(s) local x = s.cache.stops[s.state.stop]; if x then s.state.answers[x.key] = nil; relayout(s) end end,
}
for n = 1, 9 do keys[tostring(n)] = key(n) end

rex.block_type{
  name = "com.phinze.rig.pages", title = "Rig pages", description = "A rig's briefing and docs, with its questions.",
  options = { root = "string", state = "string?" },
  methods = {
    status = { description = "What's on screen", run = function(self) return { page = self.state.page, pages = #self.cache.pages, rows = #(self.cache.rows or {}), top = self.state.top, stop = self.state.stop, answers = self.state.answers, message = self.cache.drawing } end },
  },
  create = function(self)
    local S = self.state
    S.page, S.top, S.stop, S.answers = S.page or 1, S.top or 1, S.stop or 1, S.answers or {}
    self.cache.pages = { { name = "Briefing", body = "Loading…" } }
    -- Recto names a workspace's state by the hash of its path.
    local r = rex.exec({ "/bin/sh", "-c", 'printf %s "$1" | /run/current-system/sw/bin/sha256sum', "sh", self.options.root })
    self.cache.file = (self.options.state or rex.fs.home_dir() .. "/.local/state/recto/workspaces") .. "/" .. r.stdout:match("^%x+") .. ".json"
    load(self); self:set_title("pages: " .. self.options.root:match("[^/]+$")); self:redraw()
    self:every(2, function()
      local s = rex.fs.stat(self.cache.file); local m = s and rex.json.encode(s)
      if m ~= self.cache.mtime then self.cache.mtime = m; load(self); self:redraw() end
    end)
  end,
  keys = keys,
  on = { mouse = function(self, ev)
    if ev.kind == "wheel" then return scroll(self, ev.dy) end
    if ev.kind ~= "press" then return end
    if ev.y == 1 then for n, t in ipairs(self.cache.tabs or {}) do if ev.x >= t[1] and ev.x <= t[2] then self.state.page = n; self.state.top, self.state.stop = 1, 1; return relayout(self) end end return end
    local r = (self.cache.rows or {})[self.state.top + ev.y - 3]
    if r and r.stop then self.state.stop = r.stop; choose(self) end
  end },
  draw = function(self, f)
    local C, S = self.cache, self.state
    if f.width < 10 or f.height < 5 then return end
    if C.width ~= f.width then layout(self, f.width) end
    C.h = f.height - 3; clamp(self)
    local x = 2; C.tabs = {}
    for n, p in ipairs(C.pages) do
      local t = " " .. p.name .. " "; local w = T.width(t)
      if x + w > f.width then break end
      f:print(x, 1, sty(n == S.page and { fg = blue, bg = selbg, bold = true } or { fg = dim })(t)); C.tabs[n] = { x, x + w - 1 }; x = x + w + 1
    end
    local open, seen = 0, {}
    for _, s in ipairs(C.stops) do if s.kind ~= "diagram" and not seen[s.key] then seen[s.key] = true; if not S.answers[s.key] then open = open + 1 end end end
    if open > 0 and x + 14 < f.width then f:print(f.width - 11, 1, sty{ fg = amber, bold = true }(open .. " need you")) end
    for y = 1, C.h do
      local r = C.rows[S.top + y - 1]
      if not r then break end
      local sel = r.stop and r.stop == S.stop
      local bg = sel and selbg or r.fill
      if bg then f:print(2, y + 2, sty{ bg = bg }((" "):rep(math.min(f.width - 2, 92)))) end
      local spans = {}
      if r.bar then spans[1] = sty(with(r.bar, { bg = bg }))("▌ ") end
      for _, p in ipairs(r.p) do spans[#spans + 1] = sty(bg and not p[2].bg and with(p[2], { bg = bg }) or p[2])(p[1]) end
      if #spans > 0 then f:print(2, y + 2, unpack(spans)) end
    end
    local pct = #C.rows <= C.h and "all" or math.floor(100 * math.min(1, (S.top + C.h - 1) / #C.rows)) .. "%"
    f:print(2, f.height, sty{ fg = dim }(T.truncate("j/k move  enter choose  u undo  tab page  " .. pct, f.width - 2)))
  end,
}
