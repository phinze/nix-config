-- A rig's web window as a Rex block, drawn with Rex's own Lua toolkit: its
-- briefing, tours, docs and pull requests, each repo's stack and diff, and the
-- comments and answers that go back to the agent. No terminal program is
-- behind it.
--
-- Recto still renders the pages and rig still keeps the comments. pages.py
-- turns what they serve into data, and this file lays it out and takes keys
-- and taps. rex.nix declares it with settings.data (that program) and
-- settings.mermaid (the one that draws a diagram).
local st, T = rex.tui.style, rex.text
local function c(l, d) return { light = l, dark = d } end
local ink, dim, blue, green, amber, mauve, red =
  c("#4c4f69", "#cdd6f4"), c("#7c7f93", "#8a8fa8"), c("#1e66f5", "#89b4fa"),
  c("#2f8a1e", "#a6e3a1"), c("#b35c00", "#f9c97c"), c("#8839ef", "#cba6f7"), c("#c01838", "#f38ba8")
local codebg, selbg = c("#e6e9ef", "#292c3c"), c("#dce6fb", "#2f3a56")
local addbg, delbg, hlbg, pickbg = c("#dff3dc", "#223528"), c("#fae0e4", "#3b2630"), c("#fdf0c8", "#4a4128"), c("#d5dcf7", "#3d4a75")

---------------------------------------------------------------- looks and text

local styles = {}
local function sty(o, bg)
  bg = o.bg or bg
  local k = table.concat({ o.fg and o.fg.dark or "", bg and bg.dark or "", o.bold and "b" or "",
    o.italic and "i" or "", o.strike and "s" or "", o.link or "" }, "|")
  local s = styles[k]
  if not s then
    s = st{ fg = o.fg, bg = bg, bold = o.bold, italic = o.italic, strike = o.strike, link = o.link }
    styles[k] = s
  end
  return s
end
local function with(o, x) local r = {} for k, v in pairs(o) do r[k] = v end for k, v in pairs(x) do r[k] = v end return r end
local DIM, INK, HEAD = { fg = dim }, { fg = ink }, { fg = blue, bold = true }

-- Recto colors code for a dark page. On a light one the same hue goes darker.
local shades = {}
local function shade(hex)
  local s = shades[hex]
  if not s then
    local out = "#"
    for h in hex:sub(2):gmatch("%x%x") do out = out .. ("%02x"):format(math.floor(tonumber(h, 16) * 0.5)) end
    s = { fg = c(out, hex) }; shades[hex] = s
  end
  return s
end

local flagged = { b = { bold = true }, i = { italic = true }, s = { strike = true }, d = { fg = dim }, g = { fg = green },
  r = { fg = red }, y = { fg = amber }, c = { fg = mauve, bg = codebg } }

-- Wrap pieces { text, look, tap } to width, keeping each word's looks and never
-- splitting between glued pieces.
local function wrap(pieces, width)
  width = math.max(4, width)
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
          if cut == 0 and used == 0 then cut = #t end
          if cut > 0 then line[#line + 1] = { t:sub(1, cut), p[2], p[3] } end
          lines[#lines + 1] = line; line, used, t = {}, 0, t:sub(cut + 1)
        end
      end
      if t ~= "" then line[#line + 1] = { t, p[2], p[3] }; used = used + T.width(t) end
    end
    word, wordw, gap = {}, 0, nil
  end
  for _, p in ipairs(pieces) do
    local pos = 1
    while pos <= #p[1] do
      local a, b = p[1]:find("%s+", pos)
      local w = p[1]:sub(pos, (a or #p[1] + 1) - 1)
      if w ~= "" then word[#word + 1] = { w, p[2], p[3] }; wordw = wordw + T.width(w) end
      if not a then break end
      flush(); gap = { " ", p[2], p[3] }; pos = b + 1
    end
  end
  flush()
  if #line > 0 then lines[#lines + 1] = line end
  return lines
end

-- Code keeps its spaces and breaks wherever the line runs out.
local function chop(pieces, width)
  local lines, line, used = {}, {}, 0
  for _, p in ipairs(pieces) do
    local t = p[1]
    while T.width(t) > width - used do
      local cut, w = 0, 0
      for ch in t:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local cw = T.width(ch) if w + cw > width - used then break end
        w, cut = w + cw, cut + #ch
      end
      if cut > 0 then line[#line + 1] = { t:sub(1, cut), p[2] } elseif used == 0 then break end
      lines[#lines + 1] = line; line, used, t = {}, 0, t:sub(cut + 1)
    end
    if t ~= "" then line[#line + 1] = { t, p[2] }; used = used + T.width(t) end
  end
  lines[#lines + 1] = line
  return lines
end

local function words(pieces) if type(pieces) == "string" then return pieces end local t = {} for i, p in ipairs(pieces or {}) do t[i] = p[1] end return table.concat(t) end
local function wide(pieces) local n = 0 for _, p in ipairs(pieces) do n = n + T.width(p[1]) end return n end

---------------------------------------------------------------- state

-- self.state lasts across restarts: where the reader is, what's folded, and
-- anything half-written. self.cache is the page and its layout.
local layout, relayout, refresh, go, compose, call, finish_draft

local function rig_of(self) return self.state.rig or self.cache.home end
local function data(self) return self.cache.data or { pages = {}, comments = {}, peers = {}, rigs = {}, anchors = {}, lens = {}, focus = {} } end
local function current(self)
  local pages = data(self).pages
  for n, p in ipairs(pages) do if p.id == self.state.page then return p, n end end
  return pages[1], 1
end
local function views(self) local all = self.state.views; local r = rig_of(self); all[r] = all[r] or {}; return all[r] end
local function say(self, text, bad)
  local C = self.cache
  C.msg = text and { text = text, bad = bad } or nil
  local m = C.msg
  if m then self:after(bad and 12 or 5, function() if C.msg == m then C.msg = nil; self:redraw() end end) end
  self:redraw()
end

-- Ask settings.data for something and hand its reply to done(ok, data). It
-- answers in a file, because waiting on it here would hold up every key, and Rex
-- stops a command when the callback that started it returns. So it puts itself in
-- the background, for a minute at most.
local function job(self, args, done)
  local C = self.cache
  C.jobs = (C.jobs or 0) + 1
  local out = ("%s/%s-%d-%d.json"):format(C.dir, self.id:gsub("%W", ""), math.floor(rex.time.now() * 1000), C.jobs)
  local argv = { rex.settings.data, out }
  for _, a in ipairs(args) do argv[#argv + 1] = a end
  local r, err = rex.exec(argv, { timeout = 5 })
  if not r or not r.ok then return done(false, "couldn't start rex-pages-data: " .. tostring(err or r.stderr)) end
  local tries = 0
  local function look()
    tries = tries + 1
    if not rex.fs.exists(out) then
      if tries > 600 then return done(false, "no reply after half a minute") end
      return self:after(0.05, look)
    end
    local raw = rex.fs.read(out); rex.fs.remove(out)
    local r = raw and rex.json.decode(raw)
    if not r then return done(false, "unreadable reply") end
    done(r.ok, r.ok and r.data or r.error)
  end
  self:after(0.05, look)
end

local function commented(self, rig) if rig and rig ~= rig_of(self) then return data(self).peers[rig] or {} end return data(self).comments end
local function unsent(x) return x.state == "held" or x.state == "failed" end
local state_words = { held = "held", failed = "not delivered", sent = "sent", start = "on it", done = "handled" }
local state_look = { held = amber, failed = red, sent = blue, start = mauve, done = green }

-- The answer deciding an ask, and one waiting to be sent that would change it.
local function answer(self, ask)
  local settled, delivered, held, failed
  for _, x in ipairs(commented(self, ask.rig)) do
    if x.anchor.kind == "ask" and x.anchor.section == ask.mark then
      if x.settled then settled = x elseif not unsent(x) then delivered = delivered or x
      elseif x.state == "held" then held = x else failed = x end
    end
  end
  local now = settled or delivered
  if now and failed and failed.at < now.at then failed = nil end
  if now then return now, held, failed end
  return held, nil, failed
end

local function asks(self)
  local out = {}
  for _, p in ipairs(data(self).pages) do for _, it in ipairs(p.items) do
    if it.k == "ask" then out[#out + 1] = { page = p, ask = it, open = not answer(self, it) } end
  end end
  return out
end
local function open_asks(self, page)
  local n = 0
  for _, a in ipairs(asks(self)) do if a.open and (not page or a.page == page) then n = n + 1 end end
  return n
end
local function waiting(self, kind)
  local ids = {}
  for _, x in ipairs(data(self).comments) do
    if unsent(x) and (not kind or (x.anchor.kind == "ask") == (kind == "ask")) then ids[#ids + 1] = x.id end
  end
  return ids
end

---------------------------------------------------------------- talking to rig

function call(self, path, body, done)
  job(self, { "call", "POST", path, body }, function(ok, r)
    if not ok then say(self, tostring(r), true) end
    if done then done(ok, r) end
    refresh(self)
  end)
end
local function send(self, rig, ids)
  if self.cache.sending then return end
  self.cache.sending = true
  say(self, "sending…")
  local q = {}
  for i, id in ipairs(ids) do q[i] = rex.json.encode(id) end
  call(self, "/v1/comments/" .. rig .. "/send", '{"ids":[' .. table.concat(q, ",") .. "]}", function(ok)
    self.cache.sending = nil
    if ok then say(self, "sent to the agent") end
  end)
end
local function post(self, rig, x, done)
  x.client = "rex-block"
  call(self, "/v1/comments/" .. rig, rex.json.encode(x), done)
end
local function discard(self, rig, id, done) call(self, "/v1/comments/" .. rig .. "/" .. id .. "/discard", "{}", done) end

-- Hold an answer. The last open one on the page sends them all, and so does
-- the last one of another rig's on the chief of staff's page, as in the window.
local function submit(self, ask)
  local S = self.state
  local key = (ask.rig or "") .. ask.mark
  local d = S.drafts[key] or {}
  local text = (d.text or ""):match("^%s*(.-)%s*$")
  if not d.choice and text == "" then return say(self, "pick a choice or write something first") end
  local body = d.choice and ("Choice: " .. d.choice .. (text ~= "" and "\n" .. text or "")) or text
  local rig = ask.rig or rig_of(self)
  local others, ids = 0, {}
  for _, a in ipairs(asks(self)) do
    if (a.ask.rig or "") == (ask.rig or "") and a.ask ~= ask then
      if a.open then others = others + 1 end
      local now, change = answer(self, a.ask)
      local x = change or now
      if x and unsent(x) then ids[#ids + 1] = x.id end
    end
  end
  post(self, rig, { anchor = data(self).anchors[ask.a], quote = ask.words, body = body, via = ask.rig and "cos-page" or "window" },
    function(ok, r)
      if not ok then return end
      S.drafts[key], S.redo[key] = nil, nil
      if others > 0 then return say(self, "held; it goes when you send") end
      ids[#ids + 1] = type(r) == "table" and (r.id or (r.comment or {}).id) or nil
      send(self, rig, ids)
    end)
end

---------------------------------------------------------------- moving around

local function key_of(self) return self.state.mode == "page" and rig_of(self) .. "/" .. tostring(self.state.page) or self.state.mode end
local function keep(self) local S = self.state; S.pos[key_of(self)] = { S.top, S.cur } end
local function restore(self) local S = self.state; local p = S.pos[key_of(self)] or { 1, 1 }; S.top, S.cur = p[1], p[2] end
local function mode(self, m)
  local S = self.state
  if S.mode == m then m = "page" end
  keep(self); S.mode = m; self.cache.sel = nil
  if m == "page" then restore(self) else S.top, S.cur = 1, 1 end
  relayout(self)
  if m ~= "page" then for n, r in ipairs(self.cache.rows) do if r.here then S.cur = n break end end; relayout(self) end
end
local function clamp(self)
  local S, C = self.state, self.cache
  local n, h = #(C.rows or {}), C.h or 20
  S.cur = math.max(1, math.min(S.cur, math.max(1, n)))
  S.top = math.max(1, math.min(S.top, math.max(1, n - h + 1)))
end
-- Bring the cursor's row on screen, with a few rows around it.
local function show(self, center)
  local S, C = self.state, self.cache
  local h = C.h or 20
  local pad = center and math.floor(h / 3) or math.min(4, math.floor(h / 4))
  if S.cur < S.top + pad then S.top = S.cur - pad elseif S.cur > S.top + h - 1 - pad then S.top = S.cur - h + 1 + pad end
  clamp(self); self:redraw()
end
local function move(self, n) self.state.cur = self.state.cur + n; clamp(self); show(self) end
local function scroll(self, n)
  local S, h = self.state, self.cache.h or 20
  S.top = S.top + n; clamp(self)
  S.cur = math.max(S.top, math.min(S.cur, S.top + h - 1)); clamp(self); self:redraw()
end
local function find(self, test) for n, r in ipairs(self.cache.rows or {}) do if test(r) then return n end end end

function go(self, page, id, lines)
  local S, C = self.state, self.cache
  keep(self)
  S.mode, C.sel = "page", nil
  if page and page ~= S.page then S.page = page; restore(self) end
  if id and lines then S.open[id] = true end
  relayout(self)
  if not id then return end
  local n = lines and find(self, function(r) return r.d and r.d.file == id and r.d.n and r.d.n >= lines[1] and r.d.n <= lines[2] end)
    or find(self, function(r) return r.id == id end)
  if n then S.cur = n; C.rows.moved = true; S.top = n - math.floor((C.h or 20) / 3); clamp(self) end
  self:redraw()
  return n
end
local function mark_back(self)
  local S = self.state
  S.back[#S.back + 1] = { S.rig or false, S.page, S.top, S.cur }
  if #S.back > 20 then table.remove(S.back, 1) end
end
local function back(self)
  local S = self.state
  if S.mode ~= "page" then return mode(self, "page") end
  local b = table.remove(S.back)
  if not b then return say(self, "nothing to go back to") end
  local rig = b[1] or nil
  local moved = rig ~= S.rig
  S.rig, S.page, S.top, S.cur = rig, b[2], b[3], b[4]
  self.cache.hl = nil
  if moved then self.cache.data = nil; return refresh(self) end
  relayout(self)
end
local function code_page(self, index) for _, p in ipairs(data(self).pages) do if p.index == tostring(index) then return p end end end
-- A focus is "repo:file:first:last". When the view in hand hides those lines,
-- widen to the whole stack and try again once it's drawn.
local function go_focus(self, spec, quiet)
  local i, file, a, b = spec:match("^(%d+):([^:]+):(%d+):(%d+)$")
  local p = i and code_page(self, i)
  if not p then return end
  if not quiet then mark_back(self) end
  local id, lines = "f" .. i .. "-" .. file, { tonumber(a), tonumber(b) }
  self.cache.hl = { id, lines[1], lines[2] }
  if go(self, p.id, id, lines) and find(self, function(r) return r.d and r.d.file == id and r.d.n == lines[1] end) then return end
  local v = views(self)
  if (v[i] or data(self).lens[i] or "") ~= "" then v[i] = ""; self.cache.pending = spec; refresh(self) end
end
local function set_view(self, index, view)
  views(self)[index] = view
  local p = code_page(self, index)
  if p and p.id ~= self.state.page then mark_back(self); go(self, p.id) end
  self.cache.pending = "lens"
  say(self, "loading…"); refresh(self)
end
local function visit(self, rig)
  if rig == rig_of(self) then return mode(self, "page") end
  mark_back(self); keep(self)
  local S = self.state
  S.rig = rig ~= self.cache.home and rig or nil
  S.mode, S.page, S.top, S.cur, self.cache.data, self.cache.hl, self.cache.sel = "page", nil, 1, 1, nil, nil, nil
  relayout(self); refresh(self)
end
local function to_session(self, rig)
  job(self, { "call", "POST", "/v1/show/" .. rig, "{}" }, function(ok, r)
    if ok then say(self, "showing " .. rig) else say(self, tostring(r), true) end
  end)
end
local function next_need(self, dir)
  local S, list, at = self.state, {}, nil
  local _, here = current(self)
  local order = {}
  for n, p in ipairs(data(self).pages) do order[p.id] = n end
  for _, a in ipairs(asks(self)) do if a.open then list[#list + 1] = a end end
  if #list == 0 then return say(self, "nothing needs you here") end
  for n, a in ipairs(list) do
    local row = a.page == current(self) and S.mode == "page" and find(self, function(r) return r.id == "ask-" .. (a.ask.rig or "") .. a.ask.mark end)
    if dir > 0 and not at and (order[a.page.id] > here or (row and row > S.cur)) then at = n end
    if dir < 0 and (order[a.page.id] < here or (row and row < S.cur)) then at = n end
  end
  local a = list[at or (dir > 0 and 1 or #list)]
  go(self, a.page.id, "ask-" .. (a.ask.rig or "") .. a.ask.mark)
end
local function go_comment(self, x)
  local a = x.anchor
  mark_back(self)
  for _, p in ipairs(data(self).pages) do for _, it in ipairs(p.items) do
    if a.kind == "ask" and it.k == "ask" and it.mark == a.section then return go(self, p.id, "ask-" .. (it.rig or "") .. it.mark) end
    if a.kind == "diff" and it.k == "file" and it.path == a.path and it.repo == a.repo then
      return go(self, p.id, it.id, a.start and { a.start, a["end"] or a.start } or { 1, 1e9 })
    end
    if a.section and it.k == "h" and (it.mark or words(it.t)) == a.section then return go(self, p.id, it.id) end
    if it.k == "draft" and a.kind == "draft" and data(self).anchors[it.a].section == a.section then return go(self, p.id, it.id) end
  end end
  table.remove(self.state.back)
  say(self, "that isn't on the page any more")
end

-- Rex's Lua blocks can't draw pictures yet (1.1.0-preview.3), so a diagram or
-- picture opens in Rex's viewer beside this block, in place of the last one.
local function viewer(self, path)
  local C = self.cache
  local me = rex.block(self.id)
  if self.state.viewer then rex.call("block.close", { session_id = me.session_id, block_id = self.state.viewer }) end
  local w, err = rex.call("session.new_split", {
    session_id = me.session_id, anchor_id = self.id, side = "after",
    direction = (C.fw or 80) < 100 and "vertical" or "horizontal",
    layout = rex.layout.block{ flavor = "com.superlogical.viewer.file", options = { path = path } },
  })
  if not w then return say(self, "couldn't open it: " .. tostring(err), true) end
  self.state.viewer = w.block_ids and w.block_ids[1]
  say(self, nil)
end
local function diagram(self, source)
  say(self, "drawing…")
  self:after(0.05, function()
    local r, err = rex.exec({ rex.settings.mermaid, source, (self.cache.fw or 80) < 100 and "narrow" or "wide" }, { timeout = 30 })
    if not r or not r.ok then return say(self, "couldn't draw it: " .. tostring(err or r.stderr):sub(1, 120), true) end
    viewer(self, (r.stdout:gsub("%s+$", "")))
  end)
end
local function picture(self, href)
  say(self, "opening…")
  job(self, { "image", rig_of(self), href }, function(ok, r) if ok then viewer(self, r) else say(self, tostring(r), true) end end)
end

local function follow(self, link)
  if link:find("^rig:") then return visit(self, link:sub(5)) end
  if link:find("^img:") then return picture(self, link:sub(5)) end
  if link:find("^#") then
    local id = link:sub(2)
    for _, p in ipairs(data(self).pages) do for _, it in ipairs(p.items) do
      if it.id == id then mark_back(self); if it.k == "file" then self.state.open[id] = true end return go(self, p.id, id) end
    end end
  end
end

---------------------------------------------------------------- layout

-- A page becomes rows: { p = pieces, bar =, fill =, act =, a = anchor, q = the
-- text a comment quotes, d = code line, id = }. Code rows keep their source and
-- are colored when drawn, so a long diff lays out quickly.
local function builder(self, width)
  local B = { rows = {}, W = math.min(width - 2, 96), full = width - 2 }
  local S = self.state
  local ctx = {}

  function B.put(pieces, o)
    local r = o or {}
    r.p, r.bar, r.a, r.q = pieces, r.bar or ctx.bar, r.a or ctx.a, r.q or ctx.q
    B.rows[#B.rows + 1] = r
    return r
  end
  function B.gap()
    local r = B.rows[#B.rows]
    if r and (#r.p > 0 or r.d) then B.put({}) end
  end
  function B.pieces(t, base)
    local out = {}
    for i, p in ipairs(t or {}) do
      local o = base or INK
      for f in (p[2] or ""):gmatch(".") do if flagged[f] then o = with(o, flagged[f]) end end
      local link, act = p[3], nil
      if link and link ~= "" then
        if link:find("^https?:") or link:find("^mailto:") then o = with(o, { fg = blue, link = link })
        elseif link:find("^rig:") or link:find("^img:") or link:find("^#") then
          o = with(o, { fg = blue }); act = function() follow(self, link) end
        end
      end
      out[i] = { p[1], o, act }
    end
    return out
  end
  -- Wrapped text, with a lead (a bullet, a mark) that later lines hang under.
  function B.para(pieces, o)
    o = o or {}
    local ind, lead = o.ind or 0, o.lead
    local lw = lead and T.width(lead[1]) or 0
    local first
    for n, l in ipairs(wrap(pieces, B.W - ind - lw - (ctx.bar and 2 or 0))) do
      local r = {}
      if ind > 0 then r[1] = { (" "):rep(ind), INK } end
      if lw > 0 then r[#r + 1] = n == 1 and lead or { (" "):rep(lw), INK } end
      for _, x in ipairs(l) do r[#r + 1] = x end
      local row = B.put(r, { act = o.act, hint = o.hint, fill = o.fill, id = n == 1 and o.id or nil, here = o.here })
      first = first or row
    end
    return first
  end
  function B.within(o, f)
    local was = ctx
    ctx = with(ctx, o); f(); ctx = was
  end
  -- Buttons on one row: { label, act, lively? }
  function B.buttons(list)
    local p = {}
    for i, b in ipairs(list) do
      if i > 1 then p[#p + 1] = { "  ", INK } end
      p[#p + 1] = { " " .. b[1] .. " ", { fg = b[3] == false and dim or blue, bg = selbg, bold = b[3] ~= false }, b[2] }
    end
    B.put(p, { act = list[1][2], hint = list[1][1] })
  end
  function B.group(name) B.gap(); B.put({ { name, { fg = dim, bold = true } } }) end

  -- What someone said about the lines or section above, and where it stands.
  function B.note(x)
    B.within({ bar = { fg = state_look[x.state] or dim }, a = false }, function()
      local t = { { (state_words[x.state] or x.state) .. "  ", { fg = state_look[x.state] or dim, bold = true } }, { x.body, INK } }
      if x.outdated then t[#t + 1] = { "  outdated", { fg = amber } } end
      B.para(t, { act = function() self.cache.look = x.id; mode(self, "comments") end, hint = "open comment" })
    end)
  end

  function B.code_row(row, file, o)
    local gutter = 6
    local bytes = 0
    for _, p in ipairs(row.t) do bytes = bytes + #p[1] end
    local room = B.full - gutter - (ctx.bar and 2 or 0)
    local n = 1
    if bytes > room then
      local t = {} for i, p in ipairs(row.t) do t[i] = { p[1], INK } end
      n = #chop(t, room)
    end
    local fill = row.s == "+" and addbg or row.s == "-" and delbg or o.fill
    for seg = 1, n do
      B.put({}, { d = { row = row, seg = seg, room = room, n = row.n, o = row.o, file = file.id, path = file.path, repo = file.repo, quote = o.quote },
        fill = fill, act = o.act, hint = o.hint, a = false })
    end
  end
  function B.code_rows(rows, file, o)
    local on = {}
    for _, x in ipairs(data(self).comments) do
      local a = x.anchor
      if a.kind == "diff" and a.repo == file.repo and a.path == file.path and a.start and not x.outdated then on[#on + 1] = x end
    end
    for _, row in ipairs(rows) do
      if row.h then B.put({ { T.truncate(row.h, B.full), DIM } }, { fill = codebg, a = false })
      elseif row.d then B.items(row.d)
      else
        B.code_row(row, file, o)
        for _, x in ipairs(on) do
          if row.n == (x.anchor["end"] or x.anchor.start) then B.note(x) end
        end
      end
    end
  end

  function B.table(it)
    local cols, need = 0, {}
    for _, r in ipairs(it.rows) do cols = math.max(cols, #r); for i, cell in ipairs(r) do need[i] = math.max(need[i] or 3, math.min(60, T.width(words(cell)))) end end
    if cols == 0 then return end
    local room = B.W - (cols - 1) * 3 - (ctx.bar and 2 or 0)
    local total = 0
    for i = 1, cols do need[i] = need[i] or 3; total = total + need[i] end
    while total > room do
      local most = 1
      for i = 2, cols do if need[i] > need[most] then most = i end end
      if need[most] <= 6 then break end
      need[most] = need[most] - 1; total = total - 1
    end
    for n, r in ipairs(it.rows) do
      local cells, tall = {}, 1
      for i = 1, cols do cells[i] = wrap(B.pieces(r[i] or {}, it.head and n == 1 and { fg = ink, bold = true } or INK), need[i]); tall = math.max(tall, #cells[i]) end
      for l = 1, tall do
        local p = {}
        for i = 1, cols do
          local w = 0
          for _, x in ipairs(cells[i][l] or {}) do p[#p + 1] = x; w = w + T.width(x[1]) end
          if i < cols then p[#p + 1] = { (" "):rep(math.max(0, need[i] - w)) .. " │ ", DIM } end
        end
        B.put(p, { q = words(r[1]) })
      end
      if n < #it.rows then
        local p = {}
        for i = 1, cols do p[i] = { ("─"):rep(need[i]) .. (i < cols and "─┼─" or ""), DIM } end
        B.put(p)
      end
    end
  end

  function B.ask(it)
    local key = (it.rig or "") .. it.mark
    local d = S.drafts[key] or {}
    local now, change, failed = answer(self, it)
    local redo = S.redo[key] and not change
    local look = { fg = now and not (now.state == "held") and green or now and blue or amber }
    B.gap()
    B.within({ bar = look, a = it.a, q = it.words, tight = true }, function()
      local head = { { it.todo and "TO DO" or "QUESTION", { fg = look.fg, bold = true } }, { "  " .. it.id, DIM } }
      if now then head[#head + 1] = { "  " .. (now.state == "held" and "ready to send" or now.settled and "decided" or state_words[now.state]), { fg = look.fg } } end
      B.put(head, { id = "ask-" .. key, ask = it })
      B.items(it.q)
      if it.pick then
        B.put({})
        B.put({ { "Agent's pick", { fg = dim, bold = true } } })
        B.items(it.pick)
      end
      B.put({})
      local function given(x, name)
        B.para({ { x.body:gsub("^Choice: ", ""), { fg = green, bold = true } } }, { lead = { "● ", { fg = green } } })
        local via = ({ pane = "given in the pane", relay = "relayed by " .. (x.from or "another rig"), ["cos-page"] = "from the chief of staff page" })[x.via]
        local note = name or via
        if x.state ~= "held" and not name then note = (state_words[x.state] or x.state) .. (via and ", " .. via or "") .. (x.supersedes and ", changing an earlier answer" or "") end
        if note then B.para({ { note, { fg = dim, italic = true } } }, { ind = 2 }) end
      end
      if now and not redo then
        given(now)
        local function edit(x)
          return function()
            local choice, rest = x.body:match("^Choice: ([^\n]*)\n?(.*)$")
            S.drafts[key] = { choice = choice, text = rest or (not choice and x.body) or "" }
            if x ~= now then S.redo[key] = true end
            discard(self, it.rig or rig_of(self), x.id)
          end
        end
        if change then B.put({}); given(change, "your new answer, ready to send"); B.buttons{ { "change", edit(change) } }
        elseif now.state == "held" then B.buttons{ { "change", edit(now) } }
        else B.buttons{ { "change my mind", function() S.redo[key] = true; relayout(self) end, false } } end
        return
      end
      for n, ch in ipairs(it.choices or {}) do
        local on = d.choice == ch[1]
        local o = { fg = on and green or ink, bold = on }
        B.para({ { ch[1], o }, { ch[2] and " (agent's pick)" or "", DIM } }, { lead = { (on and "● " or "○ ") .. n .. "  ", { fg = on and green or blue } }, hint = on and "unpick" or "pick",
          act = function() d.choice = not on and ch[1] or nil; S.drafts[key] = d; relayout(self) end }).choice = n
      end
      local text = d.text or ""
      B.para({ { text ~= "" and text or (it.todo and "add a note…" or "in my own words…"), { fg = text ~= "" and green or dim, italic = text == "" } } },
        { lead = { text ~= "" and "● ✎  " or "○ ✎  ", { fg = text ~= "" and green or blue } }, hint = "write",
          act = function() compose(self, { ask = key, label = data(self).anchors[it.a].label, quote = it.words, text = text }) end })
      if failed then
        B.put({})
        B.para({ { "Not delivered: ", { fg = red, bold = true } }, { failed.body:gsub("^Choice: ", ""), INK } })
        if failed.error then B.para({ { failed.error, { fg = red } } }) end
        B.buttons{ { "send it again", function() send(self, it.rig or rig_of(self), { failed.id }) end } }
      end
      B.put({})
      local open, ready = 0, 0
      for _, a in ipairs(asks(self)) do if (a.ask.rig or "") == (it.rig or "") and a.ask ~= it then
        if a.open then open = open + 1 end
        local x, y = answer(self, a.ask)
        if (y and unsent(y)) or (x and unsent(x)) then ready = ready + 1 end
      end end
      local filled = d.choice or text ~= ""
      local list = { { open > 0 and "answer" or ready > 0 and "send " .. ready + 1 .. " answers" or "send", function() submit(self, it) end, filled and true or false } }
      if redo then list[2] = { "never mind", function() S.redo[key], S.drafts[key] = nil, nil; relayout(self) end, false } end
      B.buttons(list)
    end)
    B.put({}, { a = false })
  end

  function B.revs(it)
    local index = (current(self) or {}).index
    local open = S.open[it.id]; if open == nil then open = it.open end
    B.put({ { open and "▾ " or "▸ ", { fg = blue } }, { it.t, { fg = ink, bold = true } } }, { id = it.id, hint = "fold", act = function() S.open[it.id] = not open; relayout(self) end })
    if not open then return end
    local folded
    for _, r in ipairs(it.rows) do
      if r.more then
        local k = it.id .. "-" .. r.key
        folded = not S.open[k]
        B.put({ { ("  "):rep(r.depth + 1) .. (folded and "▸ " or "▾ ") .. r.more, DIM } }, { hint = "fold", act = function() S.open[k] = not S.open[k]; relayout(self) end })
      elseif not (r.fold and folded) then
        local p = { { ("  "):rep(r.depth + 1) .. (r.active and "● " or "  "), { fg = green } } }
        if r.id ~= "" then p[#p + 1] = { r.id .. " ", { fg = mauve } } end
        local tail = { { r.landed and " landed" or "", { fg = green } }, { r.when ~= "" and " " .. r.when or "", DIM },
          { r.add and " +" .. r.add or "", { fg = green } }, { r.rm and " −" .. r.rm or "", { fg = red } } }
        local room = B.W - wide(p) - wide(tail)
        p[#p + 1] = { T.truncate(r.sum, math.max(8, room)), { fg = r.foreign and dim or ink, bold = r.active or r.layer } }
        for _, x in ipairs(tail) do if x[1] ~= "" then p[#p + 1] = x end end
        B.put(p, { fill = r.active and selbg or nil, hint = "view", act = function() set_view(self, index, r.v) end })
      end
    end
  end

  function B.file(it)
    local open = S.open[it.id]; if open == nil then open = it.open end
    local p = { { open and "▾ " or "▸ ", { fg = blue } }, { it.st .. " ", { fg = it.st == "A" and green or it.st == "D" and red or amber, bold = true } } }
    local tail = { { "  +" .. (it.add or 0), { fg = green } }, { " −" .. (it.rm or 0), { fg = red } } }
    p[#p + 1] = { T.truncate_left(it.path, math.max(8, B.full - wide(p) - wide(tail))), { fg = ink, bold = true } }
    p[#p + 1], p[#p + 2] = tail[1], tail[2]
    B.put({}, { a = false })
    B.put(p, { id = it.id, fill = selbg, hint = open and "fold" or "open", act = function() S.open[it.id] = not open; relayout(self) end,
      anchor = { kind = "diff", repo = it.repo, path = it.path, label = (it.repo ~= "" and it.repo .. "/" or "") .. it.path }, q = it.path })
    -- A comment whose lines have since changed has nowhere better to go.
    for _, x in ipairs(data(self).comments) do
      if x.outdated and x.state ~= "done" and x.anchor.path == it.path and x.anchor.repo == it.repo then B.note(x) end
    end
    if open then B.code_rows(it.rows, it, {}) end
  end

  local kinds = {}
  function kinds.h(it)
    B.gap()
    if it.l <= 2 and #B.rows > 0 then B.put({}) end
    local t = B.pieces(it.t, it.l <= 2 and HEAD or { fg = ink, bold = true })
    for _, x in ipairs(data(self).comments) do
      if x.anchor.section and x.anchor.kind ~= "ask" and x.anchor.kind ~= "diff" and x.anchor.section == (it.mark or words(it.t)) then
        t[#t + 1] = { "  " .. (state_words[x.state] or x.state), { fg = state_look[x.state] or dim } }
      end
    end
    B.para(t, { id = it.id, act = it.go and function() follow(self, it.go) end, hint = it.go and "open rig" })
    -- On the chief of staff's page, a rig's held answers go together.
    local slug, ids = it.go and it.go:match("^rig:(.*)$"), {}
    for _, a in ipairs(slug and asks(self) or {}) do if a.ask.rig == slug then
      local now, change = answer(self, a.ask)
      local x = change or now
      if x and unsent(x) then ids[#ids + 1] = x.id end
    end end
    if #ids > 0 then B.buttons{ { "send " .. #ids .. " to " .. words(it.t), function() send(self, slug, ids) end } } end
    if it.l <= 2 then B.put({ { ("─"):rep(math.min(B.W, math.max(12, T.width(words(it.t))))), DIM } }) end
  end
  function kinds.p(it)
    if it.raw then return B.put(B.pieces(it.t)) end
    local prev = B.rows[#B.rows]
    if prev and #prev.p > 0 and (it.ind or 0) == 0 and not ctx.tight then B.gap() end
    B.para(B.pieces(it.t), { ind = it.ind })
  end
  function kinds.li(it)
    if (it.ind or 0) == 0 and B.last ~= "li" then B.gap() end
    B.para(B.pieces(it.t), { ind = it.ind, lead = { it.lead, { fg = blue } } })
  end
  function kinds.rule() B.put({ { ("─"):rep(B.W), DIM } }) end
  function kinds.bq(it) B.gap(); B.within({ bar = { fg = dim }, tight = false }, function() B.items(it.items) end) end
  function kinds.code(it)
    B.gap()
    for _, l in ipairs(it.lines) do
      for _, x in ipairs(chop({ { (l:gsub("\t", "    ")), { fg = ink } } }, B.full - 1 - (ctx.bar and 2 or 0))) do B.put(x, { fill = codebg, q = l }) end
    end
  end
  function kinds.diagram(it)
    B.gap()
    local act = function() diagram(self, it.src) end
    B.put({ { "◇ Diagram  ", HEAD }, { "enter or tap to see it drawn", { fg = dim, italic = true } } }, { act = act, hint = "draw", fill = codebg, q = it.src })
    for l in it.src:gsub("%s+$", ""):gmatch("[^\n]+") do B.put({ { T.truncate(l, B.W), DIM } }, { fill = codebg, q = it.src }) end
  end
  kinds.table = function(it) B.gap(); B.table(it) end
  function kinds.quote(it)
    B.gap()
    local act = it.focus and function() go_focus(self, it.focus) end or it.go and function() follow(self, it.go) end or nil
    local cap = B.pieces(it.cap, { fg = blue, bold = true })
    for _, p in ipairs(cap) do p[3] = nil end
    table.insert(cap, 1, { "❝ ", HEAD })
    B.para(cap, { act = act, hint = "see it in the diff", fill = codebg })
    if it.rows then B.code_rows(it.rows, { path = it.path, repo = it.repo or "" }, { fill = codebg, quote = true })
    elseif it.note then B.para({ { it.note, { fg = dim, italic = true } } }, { fill = codebg }) end
  end
  function kinds.ask(it) B.ask(it) end
  function kinds.review(it)
    B.gap()
    B.within({ bar = { fg = mauve }, a = it.a, q = words(it.t) }, function() B.para(B.pieces(it.t)); B.items(it.items) end)
    B.put({}, { a = false })
  end
  function kinds.draft(it)
    B.within({ bar = { fg = mauve }, a = it.a, q = words(it.t) }, function()
      local t = B.pieces(it.t, { fg = mauve })
      for _, x in ipairs(data(self).comments) do
        if x.anchor.kind == "draft" and x.anchor.section == data(self).anchors[it.a].section then t[#t + 1] = { "  " .. (state_words[x.state] or x.state), { fg = state_look[x.state] or dim } } end
      end
      B.para(t, { id = it.id }); B.items(it.items)
    end)
  end
  function kinds.talk(it)
    B.gap()
    local id = (current(self) or {}).id .. "/" .. it.id
    local open = S.open[id]; if open == nil then open = not it.fold end
    local t = B.pieces(it.t, { fg = it.bot and dim or ink })
    table.insert(t, 1, { open and "▾ " or "▸ ", { fg = blue } })
    B.para(t, { hint = "fold", act = function() S.open[id] = not open; relayout(self) end })
    if open then B.within({ bar = { fg = dim } }, function() B.items(it.items) end) end
  end
  function kinds.lens(it)
    local index = (current(self) or {}).index
    local function step(glyph, v) return { " " .. glyph .. " ", { fg = v and blue or dim, bg = selbg, bold = true }, v and function() set_view(self, index, v) end } end
    local p = { step("‹", it.older), { " ", INK } }
    local crumbs = B.pieces(it.t)
    local ups = {}
    for _, u in ipairs(it.up or {}) do ups[words(u[1])] = u[2] end
    for _, x in ipairs(crumbs) do
      local v = ups[x[1]:match("^%s*(.-)%s*$")]
      if not v and x[1]:find("^stack") then v = ups.stack end
      if v then x[2], x[3] = with(x[2], { fg = blue }), function() set_view(self, index, v) end end
    end
    local room = B.W - 8
    local line = wrap(crumbs, room)
    B.gap()
    for _, x in ipairs(line[1] or {}) do p[#p + 1] = x end
    p[#p + 1] = { (" "):rep(math.max(1, room - wide(line[1] or {}) + 1)), INK }
    p[#p + 1] = step("›", it.newer)
    local row = B.put(p, { hint = "newer change" })
    row.id = "lens"
    if it.newer then row.act = function() set_view(self, index, it.newer) end else row.hint = nil end
    for n = 2, #line do table.insert(line[n], 1, { "    ", INK }); B.put(line[n]) end
    self.cache.steps = { older = it.older, newer = it.newer, index = index }
  end
  function kinds.revs(it) B.revs(it) end
  function kinds.file(it)
    if B.last ~= "file" then
      B.gap()
      B.buttons{ { "open or fold every file", function()
        local all = true
        local p = current(self)
        for _, f in ipairs(p.items) do if f.k == "file" then local o = S.open[f.id]; if o == nil then o = f.open end; all = all and o end end
        for _, f in ipairs(p.items) do if f.k == "file" then S.open[f.id] = not all end end
        relayout(self)
      end, false } }
    end
    B.file(it)
  end
  function kinds.button(it)
    if it.act == "view" then
      local index, v = it.arg:match("^(%d+):(.*)$")
      return B.buttons{ { it.t, function() set_view(self, index, v) end } }
    end
    local sure = self.cache.sure == it.arg
    B.buttons{ { sure and "press again to start " .. it.arg .. " from trunk now" or "start here", function()
      if not sure then self.cache.sure = it.arg; say(self, "What landed before now leaves this diff. rig baseline can move it back."); return relayout(self) end
      self.cache.sure = nil
      call(self, "/v1/baseline/" .. rig_of(self) .. "/" .. it.arg, "{}", function(ok) relayout(self); if ok then say(self, it.arg .. " starts from trunk now") end end)
    end, sure } }
  end
  function B.items(list)
    for _, it in ipairs(list or {}) do
      B.within({ a = it.a or ctx.a, q = it.t and words(it.t) or ctx.q }, function() if kinds[it.k] then kinds[it.k](it) end end)
      B.last = it.k
    end
  end
  return B
end

-- Everything on the rig's pages, for the contents list and the rail.
local function contents(self, B)
  local S = self.state
  local here = current(self)
  local group
  for n, p in ipairs(data(self).pages) do
    local name = ({ page = "PAGES", pr = "PULL REQUESTS", code = "CODE" })[p.kind]
    if name ~= group then B.group(name); group = name end
    local on = p == here
    local t = { { p.name, { fg = on and blue or ink, bold = true } } }
    local need = open_asks(self, p)
    if need > 0 then t[#t + 1] = { "  " .. need .. " need" .. (need == 1 and "s" or "") .. " you", { fg = amber, bold = true } } end
    if p.kind == "code" and p.files and p.files > 0 then
      t[#t + 1] = { "  +" .. p.add, { fg = green } }; t[#t + 1] = { " −" .. p.rm, { fg = red } }
    end
    B.para(t, { lead = { on and "● " or "  ", { fg = blue } }, here = on, hint = "read", act = function() if S.mode == "page" then mark_back(self) end; go(self, p.id) end })
    for _, it in ipairs(p.items) do
      local function line(pieces, act)
        local r = B.put(pieces, { act = act, hint = "go" })
        local room, w = B.W, 0
        for i, x in ipairs(r.p) do
          if w + T.width(x[1]) > room then x[1] = T.truncate(x[1], math.max(1, room - w)); for j = #r.p, i + 1, -1 do r.p[j] = nil end break end
          w = w + T.width(x[1])
        end
      end
      if it.k == "h" and it.l <= 2 and it.id and p.kind ~= "code" then
        line({ { "    " .. words(it.t), DIM } }, function() mark_back(self); go(self, p.id, it.id) end)
      elseif on and it.k == "file" then
        line({ { "    " .. it.st .. " ", { fg = it.st == "A" and green or it.st == "D" and red or amber } }, { T.truncate_left(it.path, math.max(6, B.W - 18)), DIM },
          { "  +" .. (it.add or 0), { fg = green } }, { " −" .. (it.rm or 0), { fg = red } } },
          function() mark_back(self); S.open[it.id] = true; go(self, p.id, it.id) end)
      elseif on and it.k == "revs" then
        for _, r in ipairs(it.rows) do if not r.more and not r.fold then
          line({ { "   " .. (r.active and "●" or " ") .. " " .. ("  "):rep(r.depth), { fg = green } }, { r.id ~= "" and r.id .. " " or "", { fg = mauve } }, { r.sum, { fg = r.active and ink or dim, bold = r.layer } } },
            function() set_view(self, p.index, r.v) end)
        end end
      end
    end
  end
end

local modes = {}
function modes.page(self, B)
  local p, n = current(self)
  if not p then return B.para({ { self.cache.error or "Loading…", { fg = self.cache.error and red or dim } } }) end
  self.cache.steps = nil
  if n > 0 and self.state.page ~= p.id then self.state.page = p.id end
  B.items(p.items)
  local nxt = data(self).pages[n + 1]
  if nxt then B.gap(); B.buttons{ { "next: " .. nxt.name .. " ›", function() keep(self); self.state.pos[rig_of(self) .. "/" .. nxt.id] = nil; go(self, nxt.id) end } } end
end
function modes.contents(self, B) contents(self, B) end
function modes.comments(self, B)
  local all = data(self).comments
  local rig = rig_of(self)
  local answers, every = waiting(self, "ask"), waiting(self)
  B.put({ { "Comments", HEAD } })
  if #every > 0 then
    B.put({})
    local list = {}
    if #answers > 0 then list[1] = { "send " .. #answers .. (#answers == 1 and " answer" or " answers"), function() send(self, rig, answers) end } end
    if #every > #answers then list[#list + 1] = { "send all " .. #every, function() send(self, rig, every) end } end
    B.buttons(list)
  end
  local groups = {
    { "ANSWERS READY", function(x) return unsent(x) and x.anchor.kind == "ask" end }, { "WAITING TO SEND", function(x) return unsent(x) and x.anchor.kind ~= "ask" end },
    { "WITH THE AGENT", function(x) return x.state == "sent" or x.state == "start" end }, { "HANDLED", function(x) return x.state == "done" end } }
  for _, g in ipairs(groups) do
    local first = true
    for i = #all, 1, -1 do
      local x = all[i]
      if g[2](x) then
        if first then B.group(g[1]); first = false end
        B.within({ bar = { fg = state_look[x.state] or dim } }, function()
          local open = function() go_comment(self, x) end
          B.para({ { x.anchor.label, { fg = blue } }, { "  " .. (state_words[x.state] or x.state), { fg = state_look[x.state] or dim, bold = true } } }, { act = open, hint = "go there", here = self.cache.look == x.id })
          B.para({ { x.body, INK } }, { act = open, hint = "go there" })
          if x.error then B.para({ { x.error, { fg = red } } }) end
          if unsent(x) then
            local b = { { "send", function() send(self, rig, { x.id }) end } }
            if x.anchor.kind ~= "ask" then b[2] = { "edit", function()
              compose(self, { anchor = x.anchor, quote = x.quote or "", label = x.anchor.label, text = x.body, replaces = x.id })
            end, false } end
            b[#b + 1] = { "discard", function() discard(self, rig, x.id, function(ok) if ok then say(self, "discarded") end end) end, false }
            B.buttons(b)
          end
        end)
        B.put({})
      end
    end
  end
  self.cache.look = nil
  if #all == 0 then B.put({}); B.para({ { "None yet. Put the cursor on a line or paragraph and press c.", DIM } }) end
end
function modes.rigs(self, B)
  B.put({ { "Rigs", HEAD } }); B.put({})
  for n, r in ipairs(data(self).rigs) do
    local on, home = r.slug == rig_of(self), r.slug == self.cache.home
    local t = { { r.title ~= "" and r.title or r.slug, { fg = on and blue or ink, bold = true } }, { "  " .. (r.status or ""), { fg = r.status == "working" and green or r.status == "waiting" and amber or dim } } }
    if home then t[#t + 1] = { "  this session", DIM } end
    B.para(t, { lead = { (on and "● " or "  ") .. n .. "  ", { fg = blue } }, act = function() visit(self, r.slug) end, hint = "read its pages", here = on }).choice = n
    if not home and r.live then B.para({ { "go to its session ›", { fg = dim } } }, { ind = 5, act = function() to_session(self, r.slug) end, hint = "switch Rex to it" }) end
  end
end
function modes.keys(self, B)
  B.put({ { "Keys", HEAD } }); B.put({})
  for _, k in ipairs{
    { "j k", "move a line; space and page keys move a screen; g G ends" }, { "enter", "do what the row says: pick, open, fold, jump" },
    { "n N", "next or previous thing that needs you" }, { "1-9", "pick a choice inside a question, else go to that page" },
    { "tab", "next page (shift+tab goes back)" }, { "[ ]", "previous or next heading or file" }, { "< >", "older or newer change in a stack" },
    { "o", "contents" }, { "c", "comment on the line, or on what v selected" }, { "v", "start selecting lines, then move" },
    { "t", "comments, what's held and where each stands" }, { "S", "send everything held" }, { "s", "switch rigs" }, { "h", "back to this session's rig" },
    { "u", "back to where you jumped from" }, { "e", "open or fold the file you're in" }, { "r", "refresh" }, { "esc", "close, or clear the selection" } } do
    B.para({ { k[2], INK } }, { lead = { k[1] .. (" "):rep(8 - T.width(k[1])), { fg = mauve, bold = true } } })
  end
  B.put({})
  B.para({ { "By touch: tap ☰ for contents, a button or row to use it, and a line number to select from there to the next one you tap.", DIM } })
end

function modes.compose(self, B)
  local K = self.state.draft
  if not K then return end
  B.put({ { K.ask and "Your answer" or "Comment", HEAD } })
  B.para({ { K.label, DIM } })
  B.put({})
  local shown = 0
  B.within({ bar = { fg = dim } }, function()
    for l in (K.quote or ""):gmatch("[^\n]+") do
      shown = shown + 1
      if shown > 6 then B.put({ { "…", DIM } }) break end
      B.put({ { T.truncate(l:gsub("\t", "    "), B.W - 3), DIM } })
    end
  end)
  B.put({})
  local before, after = K.text:sub(1, K.at), K.text:sub(K.at + 1)
  local ch, rest = after:match("^([%z\1-\127\194-\244][\128-\191]*)(.*)$")
  if not ch or ch == "\n" then rest = after; ch = " " end
  local line = {}
  local function out() for _, x in ipairs(chop(line, B.W - 1)) do B.put(x, { fill = codebg }) end line = {} end
  local function add(t, o)
    local first = true
    for l in (t .. "\n"):gmatch("(.-)\n") do
      if not first then out() end
      first = false
      if l ~= "" then line[#line + 1] = { l, o } end
    end
  end
  add(before, INK)
  line[#line + 1] = { ch, { fg = codebg, bg = blue } }
  self.cache.caret = #B.rows + #chop(line, B.W - 1)
  add(rest, INK); out()
  B.put({})
  local b = {}
  if K.ask then b[1] = { "keep", function() finish_draft(self) end }
  else b[1] = { "hold", function() finish_draft(self) end }; b[2] = { "send now", function() finish_draft(self, true) end } end
  b[#b + 1] = { "cancel", function() self.state.draft = nil; mode(self, "page") end, false }
  B.buttons(b)
  B.put({})
  B.para({ { (K.ask and "enter keeps it" or "enter holds it, ctrl+s sends it now") .. ", shift+enter starts a new line, esc cancels", DIM } })
  B.put({})
  B.buttons{ { "type in Rex's own prompt", function()
    local t = self:input{ title = K.label, value = K.text }
    if t and t ~= "" then K.text, K.at = t, #t; relayout(self) end
  end, false } }
end

function layout(self)
  local C, S = self.cache, self.state
  local width = C.fw or 80
  C.rail = nil
  if width >= 116 and S.mode ~= "compose" and S.mode ~= "contents" then
    local R = builder(self, 36); contents(self, R); C.rail = R.rows; width = width - 38
  end
  local B = builder(self, width)
  ;(modes[S.mode] or modes.page)(self, B)
  C.rows, C.W, C.pw = B.rows, B.W, width
  clamp(self)
end
function relayout(self) if self.cache.fw then layout(self) end self:redraw() end

---------------------------------------------------------------- comments

-- What a comment on the cursor's row, or the selected rows, is about, worked
-- out the way the web window does from a selection.
local function subject(self)
  local C, S = self.cache, self.state
  local a, b = S.cur, S.cur
  if C.sel then a, b = math.min(C.sel, S.cur), math.max(C.sel, S.cur) end
  if S.mode ~= "page" then return end
  local first
  local new, old, quote, seen = {}, {}, {}, {}
  for n = a, b do
    local r = C.rows[n]
    if r and r.d then
      first = first or r
      if first.d and r.d.path == first.d.path and r.d.repo == first.d.repo and r.d.seg == 1 then
        if r.d.n then new[#new + 1] = r.d.n end
        if r.d.o then old[#old + 1] = r.d.o end
        quote[#quote + 1] = words(r.d.row.t)
      end
    elseif r and (r.a or r.anchor) and r.q then
      first = first or r
      if not first.d and not seen[r.q] then seen[r.q] = true; quote[#quote + 1] = r.q end
    end
  end
  if not first then return end
  local anchor
  local function span(t) return t[1] == t[#t] and tostring(t[1]) or t[1] .. "-" .. t[#t] end
  if first.d then
    local d = first.d
    anchor = { kind = "diff", repo = d.repo, path = d.path, label = (d.repo ~= "" and d.repo .. "/" or "") .. d.path }
    local p = current(self)
    if not d.quote and p and p.index then
      local v = views(self)[p.index] or data(self).lens[p.index]
      if v and v ~= "" then anchor.section = v end
    end
    if #new > 0 then anchor.start, anchor["end"] = new[1], new[#new]; anchor.label = anchor.label .. ":" .. span(new)
    elseif #old > 0 then anchor.label = anchor.label .. " (removed lines " .. span(old) .. ")" end
  else anchor = first.anchor or data(self).anchors[first.a] end
  return anchor, table.concat(quote, "\n"), #quote, first
end
function compose(self, K)
  K.text = K.text or ""; K.at = #K.text
  K.rig = rig_of(self)
  self.state.draft = K
  if self.state.mode == "compose" then relayout(self) else mode(self, "compose") end
end
local function comment(self)
  local anchor, quote, _, row = subject(self)
  if not anchor then return say(self, "put the cursor on a line or paragraph first") end
  if anchor.kind == "ask" then
    for _, a in ipairs(asks(self)) do if a.ask.mark == anchor.section then
      if not a.open and not self.state.redo[(a.ask.rig or "") .. a.ask.mark] then return say(self, "that one is answered; use the button on it to change it") end
      local key = (a.ask.rig or "") .. a.ask.mark
      return compose(self, { ask = key, label = anchor.label, quote = a.ask.words, text = (self.state.drafts[key] or {}).text })
    end end
  end
  compose(self, { anchor = anchor, quote = quote:sub(1, 4000), label = anchor.label })
end
function finish_draft(self, now)
  local S = self.state
  local K = S.draft
  local text = K.text:match("^%s*(.-)%s*$")
  if K.ask then
    local d = S.drafts[K.ask] or {}
    d.text = text; S.drafts[K.ask] = d; S.draft = nil
    return mode(self, "page")
  end
  if text == "" then return say(self, "write something first") end
  post(self, K.rig, { anchor = K.anchor, quote = K.quote, body = text }, function(ok, r)
    if not ok then return end
    if S.draft == K then S.draft = nil; if S.mode == "compose" then mode(self, "page") end end
    local id = type(r) == "table" and (r.id or (r.comment or {}).id)
    if K.replaces then discard(self, K.rig, K.replaces) end
    if now and id then send(self, K.rig, { id }) else say(self, "held; S sends everything") end
  end)
end

---------------------------------------------------------------- fetching

-- Fetch the page again. A redraw only happens when something changed, and the
-- cursor stays on the row it was on even when rows above it come or go.
function refresh(self)
  local C, S = self.cache, self.state
  if C.busy then C.again = true return end
  C.busy, C.again, C.asked = true, nil, rex.time.now()
  local rig = rig_of(self)
  local have = C.data and C.data.rig == rig and C.data.have or nil
  if C.sent_views ~= rex.json.encode(views(self)) then have = nil end
  C.sent_views = rex.json.encode(views(self))
  job(self, { "page", rig, rex.json.encode{ views = views(self), have = have } }, function(ok, d)
    C.busy = nil
    if rig ~= rig_of(self) then return refresh(self) end
    if not ok then C.error = tostring(d); if not C.data then relayout(self) else say(self, C.error, true) end
    elseif not d.same then
      C.error = nil
      local was = C.data
      local at, off
      if was and S.mode == "page" then
        for n = math.min(S.cur, #(C.rows or {})), 1, -1 do if C.rows[n].id then at, off = C.rows[n].id, S.cur - n break end end
      end
      local top = S.cur - S.top
      C.data = d
      C.stats = nil
      relayout(self)
      if at then
        local n = find(self, function(r) return r.id == at end)
        if n then S.cur, S.top = n + off, n + off - top; clamp(self) end
      end
      -- When the agent moves the view or points at lines, go there.
      if was and was.rig == d.rig then
        local v = views(self)
        for i, l in pairs(d.lens) do if l ~= was.lens[i] and v[i] ~= nil then v[i] = nil; C.again = true end end
        if S.mode == "page" and not C.pending then
          for i, f in pairs(d.focus) do if f ~= was.focus[i] then go_focus(self, i .. ":" .. f) end end
        end
      end
      self:set_title("pages: " .. rig); self:redraw()
    end
    if C.pending and ok then
      local p = C.pending; C.pending = nil
      if p == "lens" then say(self, nil); local n = find(self, function(r) return r.id == "lens" end); if n then S.cur = n; show(self) end
      else go_focus(self, p, true) end
    end
    if C.again then refresh(self) end
  end)
end

local function poll(self)
  local C = self.cache
  local d = C.data
  local stats = {}
  for i, p in ipairs(d and d.watch or {}) do local s = rex.fs.stat(p); stats[i] = s and rex.json.encode(s) or "-" end
  local now = table.concat(stats, "|")
  local idle = rex.time.now() - (C.touched or 0) > 900
  if C.stats and C.stats ~= now or not d or rex.time.now() - (C.asked or 0) > (idle and 300 or 30) then
    if not C.busy then C.stats = now; refresh(self) end
  end
  C.stats = now
end

---------------------------------------------------------------- keys and taps

local function act(self)
  local r = (self.cache.rows or {})[self.state.cur]
  if not r then return end
  local f = r.act
  if not f then for _, p in ipairs(r.p) do if p[3] then f = p[3] break end end end
  if f then f() elseif r.d or r.a then comment(self) end
end
local function turn(self, d)
  local pages = data(self).pages
  local _, n = current(self)
  if #pages > 0 then self.cache.hl = nil; go(self, pages[(n - 1 + d) % #pages + 1].id) end
end
local function heading(self, d)
  local S, rows = self.state, self.cache.rows
  local n = S.cur + d
  while rows[n] do if rows[n].id then S.cur = n; S.top = n - 2; clamp(self); return self:redraw() end n = n + d end
end
local function digit(self, n)
  local S, rows = self.state, self.cache.rows
  local a = S.cur
  while a > 1 and rows[a] and rows[a].bar and not rows[a].ask do a = a - 1 end
  if S.mode == "rigs" then a = 1 elseif not (rows[a] and rows[a].ask) then
    local p = data(self).pages[n]; if p and S.mode ~= "compose" then mark_back(self); go(self, p.id) end
    return
  end
  for i = a, #rows do
    if i > a and rows[i].ask then return end
    if rows[i].choice == n then S.cur = i; return rows[i].act() end
  end
end
local function fold(self)
  local S, rows = self.state, self.cache.rows
  for n = S.cur, 1, -1 do if rows[n].id and rows[n].anchor then S.cur = n; rows[n].act(); return show(self) end end
end
local function step(self, which)
  local s = self.cache.steps
  if s and s[which] then set_view(self, s.index, s[which]) else say(self, s and "no " .. which .. " change" or "no stack on this page") end
end
local function escape(self)
  local C = self.cache
  if C.sel then C.sel = nil elseif self.state.mode ~= "page" then return mode(self, "page") else C.hl = nil end
  self:redraw()
end

local keys = {
  j = function(s) move(s, 1) end, k = function(s) move(s, -1) end, g = function(s) move(s, -1e6) end, ["shift+g"] = function(s) move(s, 1e6) end,
  enter = act, tab = function(s) turn(s, 1) end, ["shift+tab"] = function(s) turn(s, -1) end,
  space = function(s) scroll(s, (s.cache.h or 20) - 2) end, ["shift+space"] = function(s) scroll(s, 2 - (s.cache.h or 20)) end,
  ["ctrl+d"] = function(s) scroll(s, math.floor((s.cache.h or 20) / 2)) end, ["ctrl+u"] = function(s) scroll(s, -math.floor((s.cache.h or 20) / 2)) end,
  n = function(s) next_need(s, 1) end, ["shift+n"] = function(s) next_need(s, -1) end,
  o = function(s) mode(s, "contents") end, t = function(s) mode(s, "comments") end, s = function(s) mode(s, "rigs") end, ["?"] = function(s) mode(s, "keys") end,
  c = comment, v = function(s) s.cache.sel = not s.cache.sel and s.state.cur or nil; s:redraw() end,
  ["shift+s"] = function(s) local w = waiting(s); if #w > 0 then send(s, rig_of(s), w) else say(s, "nothing is held") end end,
  h = function(s) visit(s, s.cache.home) end, u = back, e = fold, r = function(s) s.cache.sent_views = nil; say(s, "refreshing…"); refresh(s) end,
  ["["] = function(s) heading(s, -1) end, ["]"] = function(s) heading(s, 1) end, ["<"] = function(s) step(s, "older") end, [">"] = function(s) step(s, "newer") end,
  esc = escape,
}
keys.down, keys.up, keys.page_down, keys.page_up, keys.home = keys.j, keys.k, keys.space, keys["shift+space"], keys.g
keys["end"], keys.pagedown, keys.pageup, keys.escape = keys["shift+g"], keys.space, keys["shift+space"], escape
for n = 1, 9 do keys[tostring(n)] = function(s) digit(s, n) end end

local function type_in(self, t)
  local K = self.state.draft
  K.text = K.text:sub(1, K.at) .. t .. K.text:sub(K.at + 1); K.at = K.at + #t
end
local function edit(self, ev)
  local K = self.state.draft
  if not K then return mode(self, "page") end
  local function left() local n = K.at; while n > 0 do n = n - 1; local b = K.text:byte(n + 1); if b < 128 or b >= 192 then break end end return n end
  local function wordleft() local s = K.text:sub(1, K.at):gsub("%s+$", ""):gsub("%S+$", ""); return #s end
  local function cut(n) K.text = K.text:sub(1, n) .. K.text:sub(K.at + 1); K.at = n end
  local k = ev.key
  if k == "enter" then return finish_draft(self) elseif k == "ctrl+s" then return finish_draft(self, not K.ask)
  elseif k == "esc" or k == "escape" then self.state.draft = nil; return mode(self, "page")
  elseif k == "shift+enter" or k == "alt+enter" or k == "ctrl+j" then type_in(self, "\n")
  elseif k == "backspace" or k == "shift+backspace" then cut(left()) elseif k == "ctrl+w" or k == "alt+backspace" then cut(wordleft())
  elseif k == "ctrl+u" then cut(0)
  elseif k == "left" then K.at = left() elseif k == "alt+left" then K.at = wordleft()
  elseif k == "right" then K.at = K.at + #(K.text:sub(K.at + 1):match("^[%z\1-\127\194-\244][\128-\191]*") or "")
  elseif k == "alt+right" then K.at = K.at + #(K.text:sub(K.at + 1):match("^%s*%S*") or "")
  elseif k == "ctrl+a" or k == "home" then K.at = 0 elseif k == "ctrl+e" or k == "end" then K.at = #K.text
  elseif ev.text and ev.text ~= "" then type_in(self, ev.text) else return end
  relayout(self)
  local S, C = self.state, self.cache
  if C.caret and C.h and C.caret > C.h - 1 then S.top = C.caret - C.h + 2; clamp(self) end
end

local function tap(self, ev)
  local C, S = self.cache, self.state
  for _, h in ipairs(C.hits or {}) do if ev.y == h[1] and ev.x >= h[2] and ev.x <= h[3] then return h[4]() end end
  if C.rail and ev.x > C.pw then
    local r = C.rail[(C.rtop or 1) + ev.y - 3]
    if r and r.act then r.act() end
    return
  end
  local n = S.top + ev.y - 3
  local r = ev.y > 2 and ev.y <= 2 + C.h and C.rows[n]
  if not r then return end
  if r.d and ev.x <= 7 then
    -- A line number starts a selection, and the next one tapped ends it.
    if C.sel and C.sel ~= n and C.rows[C.sel] and C.rows[C.sel].d and C.sel == S.cur then S.cur = n
    elseif C.sel == n and S.cur == n then C.sel = nil
    else C.sel, S.cur = n, n end
    return self:redraw()
  end
  C.sel, S.cur = nil, n
  local x = 2 + (r.bar and 2 or 0)
  for _, p in ipairs(r.p) do
    local w = T.width(p[1])
    if p[3] and ev.x >= x and ev.x < x + w then return p[3]() end
    x = x + w
  end
  local only = true
  for _, p in ipairs(r.p) do if p[3] then only = false end end
  if r.act and only then return r.act() end
  self:redraw()
end

rex.block_type{
  name = "com.phinze.rig.pages", title = "Rig pages", description = "A rig's briefing, docs, tours, pull requests and diffs, with comments and answers.",
  options = { root = "string", state = "string?" },
  methods = {
    status = { description = "What's on screen", run = function(self)
      local S, C = self.state, self.cache
      local r = (C.rows or {})[S.cur] or { p = {} }
      return { rig = rig_of(self), mode = S.mode, page = S.page, pages = #data(self).pages, rows = #(C.rows or {}), top = S.top, cur = S.cur,
        row = r.d and words(r.d.row.t) or words(r.p), message = C.msg and C.msg.text, error = C.error, busy = C.busy, jobs = C.jobs, open = open_asks(self), held = #waiting(self) }
    end },
  },
  create = function(self)
    local S, C = self.state, self.cache
    -- The first version of this block kept a page number and its own answers.
    if type(S.page) == "number" then S.page, S.answers, S.stop = nil, nil, nil end
    S.top, S.cur, S.mode = S.top or 1, S.cur or 1, S.mode or "page"
    for _, k in ipairs{ "open", "views", "drafts", "redo", "pos", "back" } do S[k] = S[k] or {} end
    if S.mode == "compose" and not S.draft then S.mode = "page" end
    C.home = self.options.root:match("([^/]+)/*$")
    C.dir = rex.fs.home_dir() .. "/.cache/rex-pages/jobs"
    C.touched = rex.time.now()
    self:set_title("pages: " .. rig_of(self))
    refresh(self)
    self:every(1, function() poll(self) end)
  end,
  key = function(self, ev)
    self.cache.touched = rex.time.now()
    if self.state.mode == "compose" then return edit(self, ev) end
    local f = keys[ev.key] or (ev.text and keys[ev.text])
    if f then f(self) end
  end,
  on = {
    paste = function(self, ev) if self.state.mode == "compose" and self.state.draft then type_in(self, (ev.text:gsub("\r\n?", "\n"))); relayout(self) end end,
    mouse = function(self, ev)
      local C = self.cache
      C.touched = rex.time.now()
      if ev.kind == "wheel" then
        if C.rail and ev.x > C.pw then C.rtop = math.max(1, math.min((C.rtop or 1) + ev.dy, #C.rail - C.h + 1)); return self:redraw() end
        return scroll(self, ev.dy)
      end
      if ev.kind == "press" then tap(self, ev) end
    end,
  },
  draw = function(self, f)
    local C, S = self.cache, self.state
    if f.width < 20 or f.height < 6 then return end
    C.h = f.height - 3
    if C.fw ~= f.width then C.fw = f.width; layout(self) end
    clamp(self)
    C.hits = {}
    local function button(x, y, text, o, fn) f:print(x, y, sty(o)(text)); C.hits[#C.hits + 1] = { y, x, x + T.width(text) - 1, fn }; return x + T.width(text) end

    -- Top row: contents, where this is, and what's waiting.
    local need, held = open_asks(self), #waiting(self)
    local right = {}
    if held > 0 then right[1] = { " ✎ " .. held .. " held ", { fg = blue, bg = selbg, bold = true }, function() mode(self, "comments") end } end
    if need > 0 then right[#right + 1] = { " " .. need .. " need" .. (need == 1 and "s" or "") .. " you ", { fg = amber, bg = selbg, bold = true }, function() next_need(self, 1) end } end
    local rx = f.width
    for i = #right, 1, -1 do rx = rx - T.width(right[i][1]) - 1; button(rx + 1, 1, right[i][1], right[i][2], right[i][3]) end
    local x = button(2, 1, " ☰ ", { fg = blue, bg = selbg, bold = true }, function() mode(self, "contents") end) + 1
    local p = current(self)
    local name = S.mode == "page" and (p and p.name or "…") or ({ contents = "Contents", comments = "Comments", rigs = "Rigs", keys = "Keys", compose = "Writing" })[S.mode]
    name = T.truncate(name, math.max(4, rx - x))
    f:print(x, 1, sty(HEAD)(name)); x = x + T.width(name) + 2
    local rig = rig_of(self)
    for _, r in ipairs(data(self).rigs) do if r.slug == rig and r.title and r.title ~= "" then rig = r.title end end
    if rx - x > 6 then button(x, 1, T.truncate(rig, rx - x), S.rig and { fg = amber } or DIM, function() mode(self, "rigs") end) end
    f:print(2, 2, sty(DIM)(("─"):rep(f.width - 2)))

    local lo, hi
    if C.sel then lo, hi = math.min(C.sel, S.cur), math.max(C.sel, S.cur) end
    for y = 1, C.h do
      local n = S.top + y - 1
      local r = C.rows[n]
      if not r then break end
      local bg = r.fill
      if r.d and C.hl and r.d.file == C.hl[1] and r.d.n and r.d.n >= C.hl[2] and r.d.n <= C.hl[3] then bg = hlbg end
      if lo and n >= lo and n <= hi then bg = pickbg elseif n == S.cur and S.mode ~= "compose" and not r.d then bg = selbg end
      local ps = r.p
      if r.d then
        local d = r.d
        ps = { { d.seg == 1 and ("%4s%s "):format(tostring(d.n or d.o or ""):sub(-4), d.row.s) or "      ", { fg = d.row.s == "+" and green or d.row.s == "-" and red or dim } } }
        local t = {}
        for i, q in ipairs(d.row.t) do t[i] = { q[1], q[2] and shade(q[2]) or INK } end
        for _, q in ipairs(chop(t, d.room)[d.seg] or {}) do ps[#ps + 1] = q end
      end
      if bg then f:print(2, y + 2, sty({ bg = bg })((" "):rep(C.pw - 2))) end
      local spans = {}
      if r.bar then spans[1] = sty(r.bar, bg)("▌ ") end
      for _, q in ipairs(ps) do
        local o = q[2]
        if bg and o.bg == codebg then o = with(o, { bg = bg }) end
        spans[#spans + 1] = sty(o, bg)(q[1])
      end
      if #spans > 0 then f:print(2, y + 2, unpack(spans)) end
      if n == S.cur and S.mode ~= "compose" then f:print(1, y + 2, sty{ fg = blue, bold = true }("▎")) end
    end
    if C.rail then
      C.rtop = math.max(1, math.min(C.rtop or 1, math.max(1, #C.rail - C.h + 1)))
      for y = 1, C.h do
        f:print(C.pw + 1, y + 2, sty(DIM)("│"))
        local r = C.rail[C.rtop + y - 1]
        local spans = {}
        for i, q in ipairs(r and r.p or {}) do spans[i] = sty(q[2])(q[1]) end
        if #spans > 0 then f:print(C.pw + 3, y + 2, unpack(spans)) end
      end
    end

    -- Bottom row: a message, or what can be done from here.
    if C.msg then
      f:print(2, f.height, sty{ fg = C.msg.bad and red or green }(T.truncate(C.msg.text:gsub("%s+", " "), f.width - 2)))
      return
    end
    local pct = #C.rows <= C.h and "" or math.floor(100 * math.min(1, (S.top + C.h - 1) / #C.rows)) .. "%"
    f:print_right(f.height, sty(DIM)(pct .. " "))
    x = 2
    local limit = f.width - T.width(pct) - 2
    local function offer(text, fn, o)
      text = " " .. text .. " "
      if x + T.width(text) <= limit then x = button(x, f.height, text, o or { fg = blue, bg = selbg }, fn) + 1 end
    end
    if S.mode == "compose" then return end
    local r = C.rows[S.cur]
    if S.mode ~= "page" then offer("‹ close", function() mode(self, "page") end) end
    local anchor, _, count = subject(self)
    if C.sel and anchor then offer("✎ comment on " .. count .. (count == 1 and " line" or " lines"), function() comment(self) end) end
    if r and r.act and r.hint and not C.sel then offer("⏎ " .. r.hint, function() act(self) end) end
    if anchor and not C.sel and anchor.kind ~= "ask" then offer("✎ comment", function() comment(self) end) end
    if held > 0 then offer("send " .. held, function() send(self, rig_of(self), waiting(self)) end, { fg = green, bg = selbg, bold = true }) end
    if S.rig then offer("‹ " .. C.home, function() visit(self, C.home) end) end
    if #S.back > 0 and S.mode == "page" then offer("↩ back", function() back(self) end) end
    offer("? keys", function() mode(self, "keys") end, DIM)
  end,
}
