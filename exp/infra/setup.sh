#!/usr/bin/env bash
# setup.sh: idempotent installer for an OpenClaw agent whose tools run in an NVIDIA OpenShell sandbox.
# Target: a fresh Ubuntu 22.04/24.04 x86_64 VM (or a GitHub Actions ubuntu-latest runner) with sudo.
# OpenShell 0.1.x needs Landlock ABI >= 3 (Linux >= 6.2); on older kernels (E2B 6.1) setup picks v0.0.116 + openshell-oc-compat.
#
#   NVIDIA_API_KEY=nvapi-... bash setup.sh                      # NVIDIA hosted model (default)
#   MODEL_BACKEND=relay RELAY_API_KEY=... bash setup.sh          # OpenAI-compatible relay instead
#
# Re-running is safe: every step checks its own state first.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OPENCLAW_VERSION=${OPENCLAW_VERSION:-2026.12.16}
OPENSHELL_PLUGIN=${OPENSHELL_PLUGIN:-@openclaw/openshell-sandbox@2026.12.16}
NODE_MAJOR=${NODE_MAJOR:-24}
SBX_IMAGE=${SBX_IMAGE:-oc-sbx:1}
MODEL_BACKEND=${MODEL_BACKEND:-auto}                     # auto | nvidia | relay
NVIDIA_MODEL=${NVIDIA_MODEL:-nvidia/nvidia/nemotron-3.5-super-vl-120b-a12b}
RELAY_BASE_URL=${RELAY_BASE_URL:-}   # any OpenAI-compatible endpoint, only for MODEL_BACKEND=relay
RELAY_MODEL_ID=${RELAY_MODEL_ID:-gpt-6-luna}
POLICY_DIR=${POLICY_DIR:-$HOME/.config/oc-demo}        # operator-owned, outside agent workspaces
L=${LOGDIR:-$HERE/logs/setup}; mkdir -p "$L"
t0=${T0:-$(date +%s)}; ts(){ echo "[$(( $(date +%s) - t0 ))s] $*" | tee -a "$L/timeline.txt"; }
need_sudo(){ if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }

landlock_abi(){ python3 - <<'EOF' 2>/dev/null || echo "?"
import ctypes; libc = ctypes.CDLL(None, use_errno=True)
print(libc.syscall(444, None, 0, 1))  # landlock_create_ruleset(NULL, 0, LANDLOCK_CREATE_RULESET_VERSION)
EOF
}
ABI=$(landlock_abi)
ts "setup start: kernel $(uname -r), lsm $(cat /sys/kernel/security/lsm 2>/dev/null), landlock ABI $ABI"
# OpenShell 0.1.x needs Landlock ABI >= 3 (Linux 6.2+). Older kernels (E2B: 6.1, ABI 2) get v0.0.116, the last release
# that accepts them, driven through openshell-oc-compat (0.0.116 lacks "sandbox create --annotation").
if [ "${OPENSHELL_VERSION:-auto}" = auto ]; then
  if [ "$ABI" != "?" ] && [ "$ABI" -ge 3 ] 2>/dev/null; then OPENSHELL_VERSION=v0.1.12; else OPENSHELL_VERSION=v0.0.116; fi
fi
OS_V=${OPENSHELL_VERSION#v}            # v0.1.12 = newest with a .deb (v0.1.13 ships none; install.sh exits 1)
case "$OS_V" in 0.0.*) LEGACY=1;; *) LEGACY=0;; esac
echo "$OPENSHELL_VERSION" > "$L/openshell-version.txt"

# ---- 0. OS packages + Docker -------------------------------------------------------------------
if ! command -v curl >/dev/null || ! command -v ssh >/dev/null || ! command -v jq >/dev/null || ! command -v python3 >/dev/null; then
  need_sudo apt-get update -qq && need_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl ca-certificates openssh-client jq python3 >"$L/apt.txt" 2>&1
fi
if ! command -v docker >/dev/null; then
  ts "install: docker (get.docker.com)"; curl -fsSL https://get.docker.com | need_sudo sh >"$L/install-docker.txt" 2>&1
fi
if ! docker info >/dev/null 2>&1; then           # user not in the docker group yet (fresh VM)
  need_sudo usermod -aG docker "$USER" 2>/dev/null; need_sudo chmod 666 /var/run/docker.sock
fi
ts "docker $(docker version --format '{{.Server.Version}}' 2>&1)"

# ---- 1. Node + OpenClaw ------------------------------------------------------------------------
if ! node -v 2>/dev/null | grep -q "^v$NODE_MAJOR\."; then
  ts "install: node $NODE_MAJOR"
  command -v npx >/dev/null || { need_sudo apt-get install -y -qq nodejs npm >"$L/apt-node.txt" 2>&1; }
  need_sudo npx -y n "$NODE_MAJOR" >"$L/install-node.txt" 2>&1; hash -r
fi
if ! openclaw --version 2>/dev/null | grep -q "$OPENCLAW_VERSION"; then
  ts "install: openclaw@$OPENCLAW_VERSION (node $(node -v))"
  need_sudo npm i -g "openclaw@$OPENCLAW_VERSION" >"$L/install-openclaw.txt" 2>&1
fi
ts "openclaw: $(openclaw --version 2>&1 | tail -1)"

# ---- 2. OpenShell CLI + local gateway (Docker compute driver) ----------------------------------
if ! openshell --version 2>/dev/null | grep -q "$OS_V"; then
  ts "install: openshell $OPENSHELL_VERSION"
  curl -LsSf "https://raw.githubusercontent.com/ai-openshell/openshell/main/install.sh" -o /tmp/os-install.sh
  OPENSHELL_VERSION=$OPENSHELL_VERSION OPENSHELL_ACK_BREAKING_UPGRADE=1 sh /tmp/os-install.sh >"$L/install-openshell.txt" 2>&1
  if ! openshell --version 2>/dev/null | grep -q "$OS_V"; then   # direct .deb fallback
    curl -LsSf -o /tmp/openshell.deb "https://github.com/ai-openshell/openshell/releases/download/$OPENSHELL_VERSION/openshell_$OS_V-1_amd64.deb" \
      && need_sudo apt-get install -y -qq /tmp/openshell.deb >>"$L/install-openshell.txt" 2>&1
  fi
fi
ts "openshell: $(openshell --version 2>&1)"
OS_CMD=openshell
if [ "$LEGACY" = 1 ]; then
  mkdir -p ~/.local/bin; install -m 755 "$HERE/openshell-oc-compat" ~/.local/bin/openshell-oc-compat
  OS_CMD=$HOME/.local/bin/openshell-oc-compat; ts "legacy OpenShell: plugin command -> $OS_CMD"
fi

gw_up(){ openshell status 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | grep -qE 'Status:[[:space:]]+Connected'; }
start_gateway_systemd(){      # the packaged way: a systemd *user* unit (needs a user manager -> linger)
  need_sudo loginctl enable-linger "$USER" >/dev/null 2>&1 || return 1
  export XDG_RUNTIME_DIR=/run/user/$(id -u) DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u)/bus
  for i in $(seq 1 10); do [ -S "$XDG_RUNTIME_DIR/bus" ] && break; sleep 1; done
  systemctl --user daemon-reload >/dev/null 2>&1 || return 1
  systemctl --user enable openshell-gateway >/dev/null 2>&1
  systemctl --user restart openshell-gateway >"$L/openshell-gateway-systemd.txt" 2>&1 || return 1
}
start_gateway_manual(){       # no user manager (containers, E2B): run exactly what the unit runs
  local unit=/usr/lib/systemd/user/openshell-gateway.service line v c
  export STATE_DIRECTORY=$HOME/.local/state/openshell/gateway; mkdir -p "$STATE_DIRECTORY" ~/.config/openshell; chmod 700 "$STATE_DIRECTORY"
  while IFS= read -r line; do v=${line#Environment=}; v=${v//%h/$HOME}; export "$v"; done < <(grep '^Environment=' "$unit")
  set -a; [ -f ~/.config/openshell/gateway.env ] && . ~/.config/openshell/gateway.env; set +a
  ( umask 077; cd "$STATE_DIRECTORY"
    grep '^ExecStartPre=' "$unit" | sed 's/^ExecStartPre=-\{0,1\}//' | while IFS= read -r c; do c=${c//%h/$HOME}; echo "+ $c"; eval "$c"; done >"$L/openshell-gateway-pre.txt" 2>&1
    c=$(grep '^ExecStart=' "$unit" | head -1 | sed 's/^ExecStart=//'); c=${c//%h/$HOME}
    eval "setsid nohup $c" >"$L/openshell-gateway.log" 2>&1 < /dev/null & echo $! > ~/.local/state/openshell/gateway.pid )
}
if ! gw_up; then
  ts "openshell gateway: starting"
  if start_gateway_systemd; then ts "gateway via systemd --user"; else ts "no systemd user manager; starting the unit's commands directly"; start_gateway_manual; fi
  for i in $(seq 1 60); do (exec 3<>/dev/tcp/127.0.0.1/17670) 2>/dev/null && break; sleep 1; done
  openshell gateway list 2>/dev/null | grep -q 127.0.0.1:17670 || openshell gateway add https://127.0.0.1:17670 --local --name openshell >"$L/openshell-gateway-add.txt" 2>&1
  openshell gateway select openshell >/dev/null 2>&1
  for i in $(seq 1 30); do gw_up && break; sleep 1; done
fi
for i in $(seq 1 90); do gw_up && break; sleep 1; done
{ openshell --version; openshell status; openshell gateway list; } >"$L/openshell-status.txt" 2>&1
if ! gw_up; then
  ts "ERROR: OpenShell gateway not reachable"
  tail -40 "$L"/openshell-gateway*.log "$L"/openshell-gateway*.txt 2>/dev/null
  journalctl --user -u openshell-gateway -n 60 --no-pager > "$L/openshell-gateway-journal.txt" 2>&1; tail -40 "$L/openshell-gateway-journal.txt"
  exit 3
fi
ts "openshell gateway connected"

# ---- 3. Sandbox image + policy -----------------------------------------------------------------
if ! docker image inspect "$SBX_IMAGE" >/dev/null 2>&1; then
  ts "docker build $SBX_IMAGE"
  docker build -q -t "$SBX_IMAGE" -f "$HERE/sbx.Dockerfile" "$HERE" >"$L/image-build.txt" 2>&1 || { ts "ERROR: image build"; cat "$L/image-build.txt"; exit 4; }
fi
mkdir -p "$POLICY_DIR" && chmod 700 "$POLICY_DIR"
install -m 600 "$HERE/policy.yaml" "$POLICY_DIR/policy.yaml"; install -m 600 "$HERE/policy-v2.yaml" "$POLICY_DIR/policy-v2.yaml"
openshell policy lint "$POLICY_DIR/policy.yaml" >"$L/policy-lint.txt" 2>&1; ts "policy lint exit $? (v1)"
openshell policy lint "$POLICY_DIR/policy-v2.yaml" >>"$L/policy-lint.txt" 2>&1; ts "policy lint exit $? (v2)"

# ---- 4. Model backend --------------------------------------------------------------------------
nvidia_ok(){ [ -n "${NVIDIA_API_KEY:-}" ] || return 1
  local code m=${NVIDIA_MODEL#nvidia/}
  code=$(curl -s -m 30 -o "$L/nvidia-probe.json" -w '%{http_code}' https://integrate.api.nvidia.com/v1/chat/completions \
    -H "Authorization: Bearer $NVIDIA_API_KEY" -H 'Content-Type: application/json' \
    -d '{"model":"'"$m"'","messages":[{"role":"user","content":"say ok"}],"max_tokens":5}')
  echo "$code" > "$L/nvidia-probe.code"; [ "$code" = 200 ]; }
if [ "$MODEL_BACKEND" = auto ]; then if nvidia_ok; then MODEL_BACKEND=nvidia; else MODEL_BACKEND=relay; fi; fi
ts "model backend: $MODEL_BACKEND (nvidia probe http $(cat "$L/nvidia-probe.code" 2>/dev/null || echo -))"
echo "$MODEL_BACKEND" > "$L/model-backend.txt"

# ---- 5. OpenClaw onboarding + OpenShell plugin + config ----------------------------------------
if [ ! -f ~/.openclaw/openclaw.json ]; then
  ts "openclaw onboard"
  if [ -n "${NVIDIA_API_KEY:-}" ]; then AUTH="nvidia-api-key"; else AUTH="skip"; fi
  openclaw onboard --non-interactive --accept-risk --skip-health --skip-channels --skip-search --skip-skills --skip-ui --skip-hooks \
    --no-install-daemon --auth-choice "$AUTH" --secret-input-mode ref >"$L/onboard.txt" 2>&1; ts "onboard exit $?"
fi
if ! openclaw plugins list 2>/dev/null | grep -q openshell; then
  ts "openclaw plugins install $OPENSHELL_PLUGIN"
  openclaw plugins install "$OPENSHELL_PLUGIN" --accept-capabilities >"$L/plugin-install.txt" 2>&1 \
    || openclaw plugins install "$OPENSHELL_PLUGIN" >>"$L/plugin-install.txt" 2>&1; ts "plugin install exit $?"
fi
cfg(){ echo "+ config set $1 $2" >>"$L/config-set.txt"
  openclaw config set "$1" "$2" --strict-json >>"$L/config-set.txt" 2>&1 \
  || openclaw config set "$1" "$2" --strict-json --replace >>"$L/config-set.txt" 2>&1 \
  || echo "FAILED $1" | tee -a "$L/config-set.txt"; }
if [ "$MODEL_BACKEND" = relay ]; then
  cfg models.providers.relay '{"baseUrl":"'"$RELAY_BASE_URL"'","api":"openai-completions","apiKey":{"source":"env","provider":"default","id":"RELAY_API_KEY"},"models":[{"id":"'"$RELAY_MODEL_ID"'","name":"'"$RELAY_MODEL_ID"'","reasoning":false,"input":["text"],"contextWindow":200000,"maxTokens":8192}]}'
  MODEL=relay/$RELAY_MODEL_ID
else MODEL=$NVIDIA_MODEL; fi
cfg agents.defaults.model '{"primary":"'"$MODEL"'"}'
cfg agents.defaults.sandbox '{"mode":"all","backend":"openshell","scope":"session","workspaceAccess":"rw"}'
# from: explicit local image ref (OpenShell 0.1.x no longer expands the plugin default "openclaw")
cfg plugins.entries.openshell '{"enabled":true,"config":{"from":"'"$SBX_IMAGE"'","mode":"remote","policy":"'"$POLICY_DIR"'/policy.yaml","autoProviders":false,"remoteWorkspaceDir":"/sandbox/workspace","remoteAgentWorkspaceDir":"/sandbox/agent","timeoutSeconds":300,"command":"'"$OS_CMD"'"}}'
cfg tools.deny '["web_fetch","web_search","browser","github_search"]'      # host-side network tools would bypass the sandbox (github_search added 22.12 after three games used it; not re-run since)
cfg tools.elevated '{"enabled":false}'
openclaw config validate >"$L/config-validate.txt" 2>&1; ts "config validate exit $?"
echo "$MODEL" > "$L/model.txt"

# ---- 6. OpenClaw Gateway -----------------------------------------------------------------------
if ! openclaw gateway health >/dev/null 2>&1; then
  ts "openclaw gateway run"
  mkdir -p ~/.local/state/oc-demo
  setsid nohup openclaw gateway run --verbose >"$L/openclaw-gateway.log" 2>&1 < /dev/null & echo $! > ~/.local/state/oc-demo/openclaw-gateway.pid
  for i in $(seq 1 90); do openclaw gateway health >/dev/null 2>&1 && break; sleep 2; done
fi
ts "openclaw gateway: $(openclaw gateway health 2>&1 | head -1)"
openclaw plugins inspect openshell --runtime --json >"$L/plugin-inspect.json" 2>&1
openclaw sandbox explain >"$L/sandbox-explain.txt" 2>&1
cp ~/.openclaw/openclaw.json "$L/openclaw.json" 2>/dev/null
ts "setup done (model $MODEL)"
