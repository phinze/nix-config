{
  config,
  lib,
  pkgs,
  ...
}:
let
  home = config.home.homeDirectory;

  # Secrets live outside the store and outside any repo. The LithosAI and
  # co-op keys are created by hand in their consoles; the OAuth file key is
  # minted on first activation (below) and only ever read by the wrapper.
  lithosTokenFile = "${home}/.config/lithosai/token";
  coopTokenFile = "${home}/.config/inference-coop/token";
  oauthKeyFile = "${home}/.config/pi/mcp-oauth-key";

  # Pi is the agent we run against the co-op and LithosAI, whose APIs are plain
  # OpenAI Chat Completions. Claude Code can only reach those through a LiteLLM
  # translation proxy; Pi speaks the protocol natively, so nothing sits in
  # between. Stable nixpkgs is a dozen releases behind, hence unstable.
  piPackage = pkgs.unstable.pi-coding-agent;

  # Context and output limits are local metadata: LithosAI's /v1/models does
  # not publish them, and Pi falls back to generic defaults that make its
  # context meter and compaction lie. Kimi's figures come from LithosAI's own
  # integration docs; the rest are left to Pi's defaults until we look them up
  # in the console.
  models = {
    providers.lithosai = {
      baseUrl = "https://api.lithosai.cloud/v1";
      api = "openai-completions";
      apiKey = "$LITHOSAI_API_KEY";
      models = [
        {
          id = "moonshotai/Kimi-K3";
          name = "Kimi K3";
          contextWindow = 262144;
          maxTokens = 32768;
        }
        {
          id = "moonshotai/Kimi-K3-fast";
          name = "Kimi K3 fast";
          contextWindow = 262144;
          maxTokens = 32768;
        }
        {
          id = "deepseek-ai/DeepSeek-V4.1-Flash";
          name = "DeepSeek V4.1 Flash";
        }
        {
          id = "deepseek-ai/DeepSeek-V4.1-Flash-fast";
          name = "DeepSeek V4.1 Flash fast";
        }
        {
          id = "zai-org/GLM-5.3";
          name = "GLM 5.3";
        }
      ];
    };

    # Inference Cooperative: $15 of usage a month with the membership, then
    # requests stop rather than bill. Green models run at GreenPT on renewable
    # energy, with privacy by policy; the -tee ones run in Tinfoil's enclaves,
    # energy undisclosed. Limits, prices, and effort levels come from
    # https://docs.inference.coop/guides/models/, except maxTokens, which it
    # doesn't publish. GreenPT bills in euros, so its dollar prices drift.
    #
    # When a DeepSeek route is down the gateway quietly answers with another
    # model: green falls back to the Tinfoil one, and that to gpt-oss-120b
    # (131k context). GLM has no fallback.
    providers.inference-coop = {
      baseUrl = "https://gateway.inference.coop/v1";
      api = "openai-completions";
      apiKey = "$INFERENCE_COOP_API_KEY";
      # Pi assumes an unknown host takes OpenAI's own extras. Send plain
      # system messages instead, which every open-model server accepts.
      compat = {
        supportsDeveloperRole = false;
        supportsStore = false;
      };
      models = [
        {
          id = "deepseek-flash-green";
          name = "DeepSeek V4.1 Flash (co-op, green)";
          input = [
            "text"
            "image"
          ];
          contextWindow = 1000000;
          maxTokens = 32768;
          reasoning = true;
          thinkingLevelMap.off = "none";
          cost = {
            input = 0.395;
            output = 1.59;
            cacheRead = 0.044;
            cacheWrite = 0;
          };
        }
        {
          id = "greenpt/glm-5.3";
          name = "GLM 5.3 (co-op, green)";
          contextWindow = 1000000;
          maxTokens = 32768;
          reasoning = true;
          thinkingLevelMap.off = "none";
          cost = {
            input = 1.21;
            output = 4.83;
            cacheRead = 0.30;
            cacheWrite = 0;
          };
        }
        {
          id = "deepseek-flash-tee";
          name = "DeepSeek V4.1 Flash (co-op, private)";
          input = [
            "text"
            "image"
          ];
          contextWindow = 1000000;
          maxTokens = 32768;
          reasoning = true;
          thinkingLevelMap = {
            off = "none";
            minimal = null;
            medium = null;
            xhigh = "xhigh";
            max = "max";
          };
          cost = {
            input = 0.60;
            output = 1.45;
            cacheRead = 0.01;
            cacheWrite = 0;
          };
        }
        {
          id = "glm-tee";
          name = "GLM 5.3 (co-op, private)";
          contextWindow = 1000000;
          maxTokens = 32768;
          reasoning = true;
          thinkingLevelMap = {
            off = null;
            minimal = null;
            medium = null;
            max = "max";
          };
          cost = {
            input = 1.80;
            output = 5.75;
            cacheRead = 0.45;
            cacheWrite = 0;
          };
        }
      ];
    };
  };

  # The keys nix owns in ~/.pi/agent/settings.json. Pi writes to the same file
  # (theme, changelog version, a Ctrl+S model save), so this is merged in on
  # activation rather than symlinked; see piMutableConfig below.
  settings = {
    defaultProvider = "inference-coop";
    defaultModel = "deepseek-flash-green";

    # Thinking starts collapsed; Ctrl+T expands it for the session. Since nix
    # wins on merge, every switch resets this default.
    hideThinkingBlock = true;

    # Loaded from the store instead of `pi install`, which would need npm on
    # PATH and update itself behind our back.
    packages = [ "${pkgs.pi-mcp-adapter}/lib/node_modules/pi-mcp-adapter" ];

    # rig-peer is the pi half of `rig send`'s pi transport: presence file +
    # socket, so peer rigs can deliver messages at the turn boundary. It
    # ships inside the rig package so both sides version together; the
    # extension and its wire format are one change in one repo. A session
    # loads it at startup, so a bumped rig input means a restart to pick it
    # up — until then the rig simply has no presence and sends fail loudly.
    extensions = [ "${pkgs.rig}/share/rig/rig-peer.ts" ];

    # Every skill Claude Code has, read in place. interface-design keeps its
    # SKILL.md under a hidden .claude/ directory, which discovery skips, so it
    # is named explicitly.
    skills = [
      "~/.claude/skills"
      "~/.claude/skills/interface-design/.claude/skills"
    ];

    # grep, find, and ls ship with Pi but start disabled. Without them the
    # model reaches for bash to do the same job less safely.
    defaultTools = [
      "read"
      "bash"
      "edit"
      "write"
      "grep"
      "find"
      "ls"
    ];

    enableInstallTelemetry = false;
  };

  # pi-mcp-adapter config. Linear is the same remote endpoint Claude Code
  # uses, authorized once with `/mcp-auth linear` inside Pi. The adapter
  # refuses to store OAuth tokens in plaintext and wants a Secret Service
  # keyring by default, which a headless VM doesn't run, so tokens go to its
  # AES-GCM file store under ~/.pi/agent/mcp-oauth-encrypted/ instead, keyed
  # by oauthKeyFile.
  mcpAdapter = {
    settings.oauthCredentialStore = "encrypted-file";
    mcpServers.linear = {
      url = "https://mcp.linear.app/mcp";
      auth = "oauth";
    };
  };

  json = pkgs.formats.json { };
  settingsFile = json.generate "pi-settings.json" settings;
  mcpAdapterFile = json.generate "pi-mcp-adapter.json" mcpAdapter;

  # Global instructions: the agent-neutral adaptation of claude-global.md,
  # with an opening paragraph about Pi's own layout.
  piGlobal = ./pi-global.md;

  # `pi` on PATH is this wrapper. It reads its secrets from files at launch,
  # so nothing sensitive is baked into the store or left in a shell profile.
  # A missing token is not fatal: Pi still starts, and says that provider's
  # models are unavailable.
  piWrapper = pkgs.writeShellApplication {
    name = "pi";
    text = ''
      if [[ -z "''${LITHOSAI_API_KEY:-}" && -r ${lithosTokenFile} ]]; then
        LITHOSAI_API_KEY=$(<${lithosTokenFile})
        export LITHOSAI_API_KEY
      fi
      if [[ -z "''${INFERENCE_COOP_API_KEY:-}" && -r ${coopTokenFile} ]]; then
        INFERENCE_COOP_API_KEY=$(<${coopTokenFile})
        export INFERENCE_COOP_API_KEY
      fi
      if [[ -z "''${PI_MCP_ADAPTER_OAUTH_FILE_KEY:-}" && -r ${oauthKeyFile} ]]; then
        PI_MCP_ADAPTER_OAUTH_FILE_KEY=$(<${oauthKeyFile})
        export PI_MCP_ADAPTER_OAUTH_FILE_KEY
      fi
      exec ${lib.getExe piPackage} "$@"
    '';
  };
in
{
  home.packages = [ piWrapper ];

  home.file = {
    ".pi/agent/AGENTS.md".source = piGlobal;
    # Read-only input; Pi keeps its own writable model state in
    # models-store.json alongside.
    ".pi/agent/models.json".source = json.generate "pi-models.json" models;
  };

  # settings.json and mcp-adapter.json both have a second writer (Pi itself,
  # and the adapter's /mcp-adapter panel), so each is deep-merged: nix wins on
  # every key it declares, anything else already in the file survives. Arrays
  # are replaced whole, which is what we want for packages and skills.
  home.activation.piMutableConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    merge_json() {
      local generated=$1 deployed=$2
      $DRY_RUN_CMD mkdir -p "$(dirname "$deployed")"
      if [[ -f "$deployed" && ! -L "$deployed" ]]; then
        local merged
        merged=$(${lib.getExe pkgs.jq} -s '.[0] * .[1]' "$deployed" "$generated")
        [[ -n "''${DRY_RUN:-}" ]] || printf '%s\n' "$merged" > "$deployed"
      else
        $DRY_RUN_CMD rm -f "$deployed"
        $DRY_RUN_CMD install -m 600 "$generated" "$deployed"
      fi
    }
    merge_json ${settingsFile} ${home}/.pi/agent/settings.json
    merge_json ${mcpAdapterFile} ${home}/.pi/agent/mcp-adapter.json

    # Mint the OAuth file key once. Losing it only costs a re-run of
    # /mcp-auth, but rotating it on every switch would cost that every time.
    if [[ ! -s ${oauthKeyFile} ]]; then
      $DRY_RUN_CMD mkdir -p -m 700 "$(dirname ${oauthKeyFile})"
      [[ -n "''${DRY_RUN:-}" ]] || (umask 077; ${lib.getExe pkgs.openssl} rand -base64 32 > ${oauthKeyFile})
    fi
  '';
}
