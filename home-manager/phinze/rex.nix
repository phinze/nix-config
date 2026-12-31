# Rex (Superlogical's terminal multiplexer) configuration.
#
# This writes ~/.config/rex/init.lua, which is Rex's whole account-level
# config: it binds keys with rex.bind, takes them away with rex.unbind, and
# adds command-palette entries with rex.action.
# On macOS Rex is a Homebrew cask (nix-darwin/common.nix), so there is no
# package here, only the config file, the way ghostty.nix does it. On Linux
# it's a server only, installed system-wide by modules/nixos/rex.nix; a host
# gets the agent wiring below when that module runs its login server. The
# Mac's bindings work in foxtrotbase panes too (cmd+shift+r, seen
# 2026-11-04), and a Lua function bound on foxtrotbase also fires from the
# Mac (cmd+v, PERS-63), so foxtrotbase gets a small init.lua of its own for
# what only it can do.
{
  lib,
  pkgs,
  config,
  osConfig,
  inputs,
  ...
}:
let
  # What `rex skill setup` installs, declared here because setup edits
  # ~/.claude/settings.json in place, and that file is ours. The stub defers
  # to `rex __internal skill`, so the guide follows whatever Rex is installed
  # without a rebuild. The SessionStart hook that goes with it lives in
  # claude-code.nix, beside the others.
  rexSkill = pkgs.writeText "rex-SKILL.md" ''
    ---
    name: rex
    description: Use the rex CLI to manage Rex sessions, open tabs, arrange panes, run commands, inspect terminal output, and control connected Rex apps.
    metadata:
      rex-stub: "2"
    ---

    Run `rex __internal skill` and follow the guide it prints. The guide comes from
    the installed Rex CLI, so it describes the commands available in that version.

    If the command fails, the installed Rex version predates the guide. Start with
    `rex whoami --json`, then use `rex --help` and `rex COMMAND --help`.
  '';
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;

  # What rex-pages.lua shows comes from here: pages.py asks rig for a rig's
  # pages and comments the way its web window does (`rig __window`).
  rexPagesData = pkgs.writeShellApplication {
    name = "rex-pages-data";
    text = ''
      export RIG_WINDOW=${inputs.rig.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/rig
      # rig calls recto, rex and jj, which a Rex plugin's own PATH may not have.
      export PATH="$PATH:$HOME/.nix-profile/bin:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin"
      exec ${pkgs.python3}/bin/python3 ${./rex-pages/pages.py} "$@"
    '';
  };

  # Draws a briefing's Mermaid diagrams for rex-pages.lua, with the renderer
  # recto vendors for its web window.
  rexMermaid = pkgs.writeShellApplication {
    name = "rex-mermaid";
    runtimeInputs = with pkgs; [
      chromium
      coreutils
      gnugrep
      gnused
      jq
    ];
    text = ''
      PELE=${inputs.recto}/src/serve/vendor/pele.js
      ${builtins.readFile ./rex-mermaid.sh}
    '';
  };
in
{
  options.phinze.rex.enable = lib.mkOption {
    type = lib.types.bool;
    readOnly = true;
    default = isDarwin || (osConfig.services.rex.loginServer.enable or false);
    description = "Whether this host runs Rex, so agents get its skill and session hooks.";
  };

  config = lib.mkMerge [
    (lib.mkIf config.phinze.rex.enable {
      # Pi reads ~/.claude/skills too, so this covers every agent we run.
      home.file.".claude/skills/rex/SKILL.md".source = rexSkill;
    })

    (lib.mkIf isDarwin {
      # Rex prepends its CLI's directory to every terminal's PATH and also exports
      # it as REX_BIN_DIR, which is the half that survives nix-darwin's PATH reset
      # in /etc/zshenv and fish's login init. Putting it back is Rex's own
      # guidance for that case, and it follows wherever the bundle keeps the CLI:
      # build 1203 renamed `Helpers/Rex Server.app` to `Rex Server.rex` and broke
      # the wrapper that used to live here by naming the path.
      programs.fish.shellInit = ''
        if set -q REX_BIN_DIR
          fish_add_path --global --path --prepend $REX_BIN_DIR
        end
      '';

      xdg.configFile."rex/hop-list.lua".source = ./rex-hop-list.lua;

      xdg.configFile."rex/init.lua".text = ''
        -- tmux muscle memory, rebuilt for rigs that live in Rex rather than tmux
        -- (see tmux.nix for the originals). The prefix is a one-shot mode, which
        -- Rex draws as a which-key popup listing what the next key does.

        -- rig radar, as a floating layer over the session the keypress happened
        -- in. The handler is handed that session, which is the one thing Rex's
        -- API will not tell a caller: focus is client-local state the server
        -- does not hold, so nothing else can ask "which session is on screen".
        --
        -- The layer is made here rather than by `rig radar --popup` because
        -- this action runs in the Mac's server even when the session lives on
        -- foxtrotbase. A rig run from here only knows the Mac's sessions, while
        -- rex.call goes to whichever server owns ctx.session_id, and the
        -- layer's shell starts on that host. So one path covers both: a Mac
        -- session gets the Mac's rig, a foxtrotbase session gets foxtrotbase's.
        -- The login shell is what puts rig on PATH on either host.
        --
        -- Unlike foxtrotbase's radar, this one hands rig the app's label
        -- rather than ctx.client_id. The id is the Mac as this Mac's server
        -- knows it, and means nothing to foxtrotbase, while every server
        -- sees the same label. rig needs it to switch the Mac on enter while
        -- the phone is also connected; without it rig falls back to
        -- switching the one connected app.
        local function client_label(ctx)
          local list = rex.call("client.list", {})
          for _, c in ipairs(list and list.clients or {}) do
            if c.client_id == ctx.client_id then return c.info and c.info.label end
          end
        end

        -- One radar per session. Pressing the key again replaces the radar
        -- rather than focusing it, because the server's focus calls don't move
        -- the focus on screen, and this way the new one always has it. Other
        -- sessions keep theirs, so one left open elsewhere can't get in the
        -- way here. A failed close is ignored: a spare radar beats no radar.
        local function close_radars(session_id)
          local view = rex.call("session.view", { session_id = session_id })
          for _, w in ipairs(view and view.windows or {}) do
            for _, layer in ipairs(w.layers or {}) do
              for _, b in ipairs(layer.blocks or {}) do
                if b.label == "radar" then
                  rex.call("session.close_layer",
                    { session_id = session_id, layer_id = layer.layer_id })
                  break
                end
              end
            end
          end
        end

        local function open_radar(ctx)
          close_radars(ctx.session_id)
          local _, err = rex.call("session.new_layer", {
            session_id = ctx.session_id,
            bounds = { 0.1, 0.1, 0.8, 0.8 },
            focus = true,
            layout = rex.layout.block({
              flavor = "com.superlogical.terminal.shell",
              label = "radar",
              options = {
                command = { "/bin/sh", "-lc", "RIG_REX_CLIENT_LABEL='"
                  .. (client_label(ctx) or ""):gsub("'", "") .. "' RIG_RADAR_BG='#181825' rig radar" },
                exit = { on_completion = true },
                theme = { background = "#181825", foreground = "#cdd6f4" },
              },
            }),
          })
          if err ~= nil then error(err, 0) end
        end

        rex.action({
          name = "rig_radar",
          title = "Rig Radar",
          category = "Rig",
          keywords = "rig radar switch session hop",
          run = open_radar,
        })

        -- Hop to a live rig (bound to the radar keys below). Queries Rex directly
        -- for every connected server's sessions, agent status, and focus history
        -- so the palette opens in ~0.1s without calling `rig`. Parked rigs have no
        -- session, so waking them stays with the radar.
        --
        -- We run hop-list.lua (rex-hop-list.lua here) in its own `rex do` process.
        -- Reading agent status requires attaching to each session; doing that inside
        -- the action would ride the app's own stream, and detaching breaks the
        -- terminal (409). We also use the rex flake's CLI (kept off PATH so it
        -- doesn't shadow the app's) because focus history needs API revision 19
        -- and the app's bundled CLI can lag behind the servers.
        local HOP_LIST = "${config.xdg.configHome}/rex/hop-list.lua"
        local HOP_REX = "${inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex}/bin/rex"
        local REX_CLI = [[
          r="''${REX_BIN_DIR:+$REX_BIN_DIR/}rex"
          command -v "$r" >/dev/null 2>&1 || r="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
          exec "$r" "$@"
        ]]

        rex.action({
          name = "rig_hop",
          title = "Hop to Rig…",
          category = "Rig",
          keywords = "rig hop jump switch session radar",
          run = function(ctx)
            local r, err = rex.exec({ HOP_REX, "do", HOP_LIST,
              "client=" .. (ctx.client_id or "") }, { timeout = 10 })
            if r == nil then error("rig hop: " .. tostring(err), 0) end
            if not r.ok then error("rig hop: " .. r.stderr, 0) end
            local list = rex.json.decode(r.stdout) or {}
            -- rex.ui.pick rejects duplicate ids, so deduplicate sessions that
            -- several servers report.
            local items, server_of, seen = {}, {}, {}
            for _, row in ipairs(list.rows or {}) do
              if row.id ~= ctx.session_id and not seen[row.id] then
                seen[row.id] = true
                server_of[row.id] = row.server
                items[#items + 1] = { id = row.id, title = row.title,
                  subtitle = row.subtitle, detail = row.detail, icon = row.icon }
              end
            end
            local target, why = rex.ui.pick({
              title = "Hop to rig",
              placeholder = "Filter rigs",
              confirm = "Hop",
              items = items,
            })
            if target == nil then
              if why == "cancelled" then return end
              error("rig hop: " .. tostring(why), 0)
            end
            local server = server_of[target]
            if server == nil then
              rex.client.queue("session.select", { session_id = target })
              return
            end
            -- rex.client.queue only finds sessions on this Mac's server. Select a
            -- remote session via its host, passing that host's id for this app.
            local app = (list.apps or {})[server]
            if app == nil then error("rig hop: can't tell which app to switch on " .. server, 0) end
            local s, serr = rex.exec({ "/bin/sh", "-c", REX_CLI, "rex", "-S", server, "-C", app,
              "do", "session.select", "session_id=" .. target }, { timeout = 10 })
            if s == nil then error("rig hop: " .. tostring(serr), 0) end
            if not s.ok then error("rig hop on " .. server .. ": " .. s.stderr, 0) end
          end,
        })

        -- The foreground program of the block a key landed in, with nix's
        -- .foo-wrapped and .foo-unwrapped dressing stripped.
        local function foreground(ctx)
          if not ctx.block_id then return nil end
          local p = rex.call("com.superlogical.terminal.process",
            { session_id = ctx.session_id, block_id = ctx.block_id })
          local name = p and p.foreground and p.foreground.name
          if not name then return nil end
          return (name:gsub("^%.", ""):gsub("%-unwrapped$", ""):gsub("%-wrapped$", ""))
        end

        rex.mode("prefix", { exclusive = true })

        -- A block running tmux gets its prefix and navigator keys handed straight
        -- down the pty, so tmux keeps owning them. ssh and mosh don't count: a
        -- plain ssh to a host has no tmux to hand them to, and passing them
        -- along left no way to change panes. Over ssh, ctrl+a a reaches a remote
        -- tmux, and ctrl+hjkl move Rex panes even when the remote program is nvim.
        local function nested(fg)
          return fg == "tmux"
        end
        local function passthrough(ctx, byte)
          rex.call("com.superlogical.terminal.write",
            { session_id = ctx.session_id, block_id = ctx.block_id, args = { data = byte } })
        end

        -- Both keys below are Lua actions rather than plain bindings because
        -- they choose at press time. rex.client.queue is how an action asks the
        -- client to do the other branch, and it only works inside an action (a
        -- bare function bound to a key errors).
        rex.action({
          name = "leader",
          title = "Leader",
          category = "Keys",
          run = function(ctx)
            if nested(foreground(ctx)) then
              passthrough(ctx, "\1")
            else
              rex.client.queue("client.mode.enter", { name = "prefix", once = true })
            end
          end,
        })
        rex.bind("ctrl+a", "leader")

        -- ctrl+hjkl is vim-tmux-navigator with Rex standing in for tmux. In nvim
        -- the key goes to nvim, which moves between its own splits and calls
        -- `rex do pane.focus.*` at its edges (nixvim-config does that half).
        --
        -- One trap found the hard way: don't reach for session.focus_direction,
        -- which moves the server's focus rather than the client-local focus on
        -- screen. The keys are bound physically ([KeyJ]) because that's what was
        -- in place when this first worked; the logical form may be fine, but it
        -- hasn't been retested.
        local ctrl_byte = { h = "\8", j = "\10", k = "\11", l = "\12" }
        for key, dir in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
          rex.action({
            name = "nav_" .. dir,
            title = "Navigate " .. dir:gsub("^%l", string.upper),
            category = "Keys",
            run = function(ctx)
              local fg = foreground(ctx)
              if nested(fg) or fg == "nvim" then
                passthrough(ctx, ctrl_byte[key])
              else
                rex.client.queue("pane.focus", { direction = dir })
              end
            end,
          })
          rex.bind("ctrl+[Key" .. key:upper() .. "]", "nav_" .. dir)
          rex.bind("prefix/" .. key, "pane.focus." .. dir)
          rex.bind("prefix/shift+" .. key, "pane.resize", { direction = dir, amount = 5 })
        end

        -- Bring the rig web window forward. It's Safari's Add to Dock app,
        -- ~/Applications/rig.app, and it already follows whichever session
        -- is on screen, so showing it is all there is to do. By name rather
        -- than bundle id, because the id is a UUID Safari mints per install.
        rex.action({
          name = "rig_window",
          title = "Show Rig Window",
          category = "Rig",
          keywords = "rig web window pwa recto safari web app show",
          run = function()
            local r, err = rex.exec({ "/usr/bin/open", "-a", "rig" }, { timeout = 10 })
            if r == nil then error("open failed: " .. tostring(err), 0) end
            if not r.ok then error("couldn't open the rig app: " .. r.stderr, 0) end
          end,
        })

        -- Bring the Plannotator Inbox forward, on the thread for the rig on
        -- screen. It's where agents leave questions while we try it out
        -- (modules/plannotator.nix), and like the rig window it's an Add to
        -- Dock app, which opens a link to its own site when handed one.
        --
        -- A rig's session and its Claude session share a name, so that's the
        -- match. A rig with no thread yet gets the main list. /sessions is what
        -- Plannotator's own window reads rather than a published API, so if
        -- the lookup fails the app still comes up, just where it was left.
        local INBOX = "https://foxtrotbase.swallow-galaxy.ts.net:7298/"
        local function inbox_hash(session_id)
          local view = rex.call("session.view", { session_id = session_id })
          local rig = view and view.label and view.label:match("^%s*(.-)%s*$")
          if not rig or rig == "" then return nil end
          local r = rex.exec({ "/usr/bin/curl", "-fsS", "--max-time", "3",
            INBOX .. "api/inbox/sessions" }, { timeout = 5 })
          if r == nil or not r.ok then return nil end
          local ok, list = pcall(rex.json.decode, r.stdout)
          if not ok or type(list) ~= "table" then return nil end
          local thread, newest
          for _, p in ipairs(list.projects or {}) do
            for _, s in ipairs(p.sessions or {}) do
              local t = s.last_thread
              if s.label == rig and type(t) == "table" and t.id
                and (newest == nil or (t.at or "") > newest) then
                thread, newest = t.id, t.at or ""
              end
            end
          end
          return thread and "#thread=" .. thread or ""
        end

        rex.action({
          name = "inbox",
          title = "Show Plannotator Inbox",
          category = "Rig",
          keywords = "plannotator inbox questions asks decisions web app show rig",
          run = function(ctx)
            local cmd = { "/usr/bin/open", "-a", "Plannotator" }
            local hash = inbox_hash(ctx.session_id)
            if hash then cmd[#cmd + 1] = INBOX .. hash end
            local r, err = rex.exec(cmd, { timeout = 10 })
            if r == nil then error("open failed: " .. tostring(err), 0) end
            if not r.ok then error("couldn't open the Plannotator app: " .. r.stderr, 0) end
          end,
        })

        -- The same Inbox in a split beside the pane the key landed in, drawn by
        -- tg. Pressing the key again closes it, wherever it is in the session.
        -- A split belongs to its session, so each rig keeps its own and nothing
        -- has to follow focus.
        --
        -- rex.call goes to the server that owns the session, so tg runs there
        -- and reads the Inbox on that host's localhost. That host has to be
        -- foxtrotbase, the only one with either. --scale because tg's own guess
        -- is wrong in a pane that starts off screen, and --prefer because this
        -- is for reading: by default tg blurs whatever is moving.
        rex.action({
          name = "inbox_pane",
          title = "Toggle Plannotator Inbox Pane",
          category = "Rig",
          keywords = "plannotator inbox questions asks split pane tg show hide rig",
          run = function(ctx)
            local view, verr = rex.call("session.view", { session_id = ctx.session_id })
            if verr ~= nil then error(verr, 0) end
            local open = false
            for _, w in ipairs(view.windows or {}) do
              for _, layer in ipairs(w.layers or {}) do
                for _, b in ipairs(layer.blocks or {}) do
                  if b.label == "inbox" then
                    open = true
                    local _, cerr = rex.call("block.close",
                      { session_id = ctx.session_id, block_id = b.block_id })
                    if cerr ~= nil then error(cerr, 0) end
                  end
                end
              end
            end
            if open then return end

            local url = "http://localhost:7298/" .. (inbox_hash(ctx.session_id) or ""):gsub("[^%w#=_-]", "")
            local _, err = rex.call("session.new_split", {
              session_id = ctx.session_id,
              anchor_id = ctx.block_id,
              direction = "horizontal",
              side = "after",
              focus = true,
              layout = rex.layout.block({
                flavor = "com.superlogical.terminal.shell",
                label = "inbox",
                options = {
                  command = { "/bin/sh", "-lc", "command -v tg >/dev/null || "
                    .. "{ echo 'The Inbox pane needs tg, which only foxtrotbase has.'; sleep 4; exit 1; }; "
                    .. "exec tg web --scale=2 --prefer=sharpness '" .. url .. "'" },
                  exit = { on_completion = true },
                },
              }),
            })
            if err ~= nil then error(err, 0) end
          end,
        })

        -- The radar keys hop now; the radar itself stays in the palette.
        rex.bind("cmd+shift+r", "rig_hop")
        rex.bind("prefix/r", "rig_hop")
        rex.bind("prefix/w", "inbox")
        rex.bind("prefix/shift+w", "inbox_pane")
        rex.bind("prefix/t", "session.switch")
        rex.bind("prefix/s", "pane.split.down")
        rex.bind("prefix/v", "pane.split.right")
        rex.bind("prefix/ctrl+s", "pane.split.down")
        rex.bind("prefix/ctrl+v", "pane.split.right")
        rex.bind("prefix/z", "pane.zoom")
        -- tmux's copy-mode key. Rex's copy mode (preview.32) already moves
        -- and yanks with vi keys, so only the way in needs binding.
        rex.bind("prefix/[", "pane.copy_mode.enter")
        rex.bind("prefix/x", "pane.close")
        rex.bind("prefix/shift+b", "pane.move_to_new_tab")
        rex.bind("prefix/c", "client.tab.new")
        rex.bind("prefix/n", "client.tab.next")
        rex.bind("prefix/p", "client.tab.previous")
        rex.bind("prefix/,", "client.tab.rename")
        rex.bind("prefix/shift+4", "session.rename")
        rex.bind("prefix/shift+r", "client.config.reload")
        rex.bind("prefix/a", "pane.send_key", { key = "ctrl+a" })
        rex.bind("prefix/ctrl+a", "pane.send_key", { key = "ctrl+a" })
        for i = 1, 9 do
          rex.bind("prefix/" .. i, "client.tab.goto", { index = i })
        end
        rex.bind("prefix/escape", "client.mode.exit")

        -- Open a web link from the pane in the Mac's default browser, where
        -- the sign-ins live: the only one straight away, a pick from several,
        -- or the newest without asking. Build 1925 gave shift+cmd+click to Quick
        -- Look, whose web view has no cookies, so most links land on a login
        -- page there, and clicks can't be rebound (rex.bind takes keys only).
        -- cmd+click still opens the browser; this is the no-mouse path, for
        -- the link an agent just printed.
        --
        -- Like the radar, this runs in the Mac's server whatever host the
        -- pane is on: rex.call reads the pane from the server that owns it,
        -- and rex.exec runs `open` here on the Mac. Only the text is read,
        -- so a link an app wrapped onto two lines itself (Claude Code does)
        -- comes out cut short, the same as Quick Look's.
        local URL_TAIL = 262144
        local function pane_tail(ctx)
          local function call(method, args)
            local r, err = rex.call("com.superlogical.terminal." .. method,
              { session_id = ctx.session_id, block_id = ctx.block_id, args = args })
            if err ~= nil then error(err, 0) end
            return r
          end
          local r = call("format", { format = "text", unwrap = true, trim = true, max_bytes = URL_TAIL })
          if r.id == nil or (r.total or 0) <= URL_TAIL then return r.content end
          -- A long scrollback: the newest link is at the end, so read that.
          return call("blob_read", { id = r.id, offset = r.total - URL_TAIL, max_bytes = URL_TAIL }).data
        end

        -- Sentence punctuation, and a ) the link didn't open, aren't part of it.
        --
        -- Don't reassign two variables in one statement in a function here:
        -- Rex's Lua (preview.19) gets `a, b = b, a` wrong and crashes on
        -- `url, n = url:sub(1, -2), n - 1`. A local declaration is fine.
        local function trim_url(url)
          url = url:gsub("[%.,;:!%?'\"]+$", "")
          local _, opens = url:gsub("%(", "")
          local _, closes = url:gsub("%)", "")
          while closes > opens and url:sub(-1) == ")" do
            url = url:sub(1, -2)
            closes = closes - 1
          end
          return url
        end

        -- Every web link in the text, newest first, each once. One that ends
        -- in an ellipsis is a program's truncation (Claude Code shortens long
        -- commands that way), not a link, so it's left out.
        local function pane_urls(ctx)
          if not ctx.block_id then error("no pane to read a link from", 0) end
          local text, found = pane_tail(ctx), {}
          for url, after in text:gmatch("(https?://[%w%-%._~:/%?#%[%]@!%$&'%*%+,;=%%()]+)()") do
            if text:sub(after, after + 2) ~= "…" then
              found[#found + 1] = trim_url(url)
            end
          end
          local urls, seen = {}, {}
          for i = #found, 1, -1 do
            if not seen[found[i]] then
              seen[found[i]] = true
              urls[#urls + 1] = found[i]
            end
          end
          return urls
        end

        -- No link on screen isn't a failure, so it gets the Mac's alert sound
        -- (what a key with nothing to act on does anywhere in macOS) instead of
        -- an error, which Rex can only show as "Action failed". Lua has no
        -- gentler notice to reach for. The sound is best effort.
        local function nothing_to_open()
          rex.exec({ "/usr/bin/osascript", "-e", "beep" }, { timeout = 5 })
          return { url = nil }
        end

        local function open_url(url)
          local r, err = rex.exec({ "/usr/bin/open", url }, { timeout = 10 })
          if r == nil then error("open failed: " .. tostring(err), 0) end
          if not r.ok then error("open failed: " .. r.stderr, 0) end
          return { url = url }
        end

        -- When there are several links, rex.ui.pick (Mac preview.32) asks in
        -- the command palette. Because the action runs in this Mac's server,
        -- the answer returns here and opens directly via open_url even for
        -- foxtrotbase panes (unlike a floating shell picker, which runs on the
        -- pane's host and needs xdg-open to reach the Mac).
        rex.action({
          name = "open_url",
          title = "Open Link in Browser…",
          category = "Links",
          keywords = "open url link browser pick choose hints hyperlink authed",
          run = function(ctx)
            local urls = pane_urls(ctx)
            if #urls == 0 then return nothing_to_open() end
            if #urls == 1 then return open_url(urls[1]) end
            local items = {}
            for i = 1, math.min(#urls, 200) do
              items[i] = { id = urls[i], icon = "link" }
            end
            local url, why = rex.ui.pick({
              title = "Open link",
              placeholder = "Filter links, newest first",
              confirm = "Open in browser",
              items = items,
            })
            if url == nil then
              if why == "cancelled" then return { url = nil } end
              error("link picker: " .. tostring(why), 0)
            end
            return open_url(url)
          end,
        })

        rex.action({
          name = "open_last_url",
          title = "Open Last Link in Browser",
          category = "Links",
          keywords = "open url link browser last recent newest hyperlink authed",
          run = function(ctx)
            local urls = pane_urls(ctx)
            if #urls == 0 then return nothing_to_open() end
            return open_url(urls[1])
          end,
        })
        rex.bind("prefix/o", "open_url")
        rex.bind("prefix/shift+o", "open_last_url")

        -- No cmd+w. It's File > Close, which destroys the whole session without
        -- asking, and it sits one modifier away from ctrl+w (delete word). Two
        -- sessions lost to that slip mid-typing. The menu item stays for when
        -- closing a session is actually the point.
        rex.unbind("cmd+w")

        -- Palette: close the frontmost floating layer in this session. A layer
        -- closes when its process exits, so one whose process won't (a tmux
        -- client that ended up inside the radar popup, say) otherwise has no way
        -- out short of closing the whole session.
        rex.action({
          name = "close_layer",
          title = "Close Floating Layer",
          category = "Layers",
          keywords = "close popup layer float escape stuck radar",
          run = function(ctx)
            local view, err = rex.call("session.view", { session_id = ctx.session_id })
            if err ~= nil then error(err, 0) end
            for _, w in ipairs(view.windows) do
              if w.window_id == view.active_window_id then
                for i = #w.layers, 1, -1 do
                  local layer = w.layers[i]
                  if layer.kind ~= "tiled" then
                    local _, e = rex.call("session.close_layer",
                      { session_id = ctx.session_id, layer_id = layer.layer_id })
                    if e ~= nil then error(e, 0) end
                    return
                  end
                end
              end
            end
          end,
        })
      '';
      # As on foxtrotbase, the server reads init.lua once, so a deploy has to
      # tell it to look again; without this, new bindings sat unloaded after
      # the Mac's install until someone reloaded by hand. The CLI lives in the
      # app bundle (no package here), so a missing or renamed one is skipped
      # rather than failing the activation.
      xdg.configFile."rex/init.lua".onChange = ''
        rex="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
        if [ -x "$rex" ]; then "$rex" config reload --autostart=false || true; fi
      '';
    })

    (lib.mkIf (config.phinze.rex.enable && !isDarwin && osConfig.networking.hostName == "foxtrotbase") {
      xdg.configFile."rex/init.lua".text = ''
        -- rig radar for the phone, whose only server is this one. The Mac
        -- shows its own radar from its own init.lua, so this one is the
        -- iPhone's (probed on Rex for iOS 1542). It's a tab rather than the
        -- Mac's floating layer because iOS doesn't draw layers, and the
        -- action moves the phone to the tab itself because a new window
        -- doesn't take focus on a client. ctx.client_id is the phone as this
        -- server knows it, which rig needs to switch it on enter while the
        -- Mac is also connected.
        rex.action({
          name = "rig_radar",
          title = "Rig Radar",
          category = "Rig",
          keywords = "rig radar switch session hop",
          run = function(ctx)
            -- One radar tab per session, as on the Mac: a new one replaces any
            -- already open, and a failed close still leaves a radar to use.
            local view = rex.call("session.view", { session_id = ctx.session_id })
            for _, w in ipairs(view and view.windows or {}) do
              if w.label == "radar" then
                rex.call("session.close_window",
                  { session_id = ctx.session_id, window_id = w.window_id })
              end
            end

            local win, err = rex.call("session.new_window", {
              session_id = ctx.session_id,
              window_label = "radar",
              focus = true,
              layout = rex.layout.block({
                flavor = "com.superlogical.terminal.shell",
                label = "radar",
                options = {
                  command = { "/bin/sh", "-lc", "RIG_REX_CLIENT='" .. (ctx.client_id or "") .. "' rig radar" },
                  exit = { on_completion = true },
                },
              }),
            })
            if err ~= nil then error(err, 0) end
            rex.client.queue("session.select", { session_id = ctx.session_id, window_id = win.window_id })
          end,
        })

        -- A rig's web window as a block drawn in Lua, no terminal behind it.
        -- An experiment in living in Rex instead (rex-pages.lua).
        rex.plugin({
          name = "rig-pages",
          module = "rex-pages",
          settings = {
            data = "${rexPagesData}/bin/rex-pages-data",
            mermaid = "${rexMermaid}/bin/rex-mermaid",
          },
        })
        rex.action({
          name = "rig_briefing",
          title = "Rig Briefing",
          category = "Rig",
          keywords = "rig briefing pages docs asks recto",
          run = function(ctx)
            local view, verr = rex.call("session.view", { session_id = ctx.session_id })
            if verr ~= nil then error(verr, 0) end
            -- A rig's session is named for its directory (cos's has a leading space).
            local rig = view.label:match("^%s*(.-)%s*$")
            local root = rex.fs.home_dir() .. "/workspaces/" .. rig
            if rig == "" or not rex.fs.exists(root) then error("no rig named " .. rig, 0) end

            local id
            for _, w in ipairs(view.windows or {}) do
              if w.label == "briefing" then id = w.window_id end
            end
            if not id then
              local win, err = rex.call("session.new_window", {
                session_id = ctx.session_id,
                window_label = "briefing",
                layout = rex.layout.block({ flavor = "com.phinze.rig.pages", options = { root = root } }),
              })
              if err ~= nil then error(err, 0) end
              id = win.window_id
            end
            rex.client.queue("session.select", { session_id = ctx.session_id, window_id = id })
          end,
        })
      '';
      xdg.configFile."rex/rex-pages.lua" = {
        source = ./rex-pages.lua;
        onChange = config.xdg.configFile."rex/init.lua".onChange;
      };
      # The server reads init.lua once, so a deploy has to tell it to look
      # again. It may be down mid-switch; it reads the file when it starts.
      xdg.configFile."rex/init.lua".onChange = ''
        ${osConfig.services.rex.package}/bin/rex config reload --autostart=false || true
      '';
    })
  ];
}
