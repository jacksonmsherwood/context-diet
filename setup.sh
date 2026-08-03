#!/usr/bin/env bash
# Claude Code context diet - portable setup
#
# Generates per-task MCP profiles from your existing config, installs a
# `ccskills` helper for parking unused skills, and adds a `cc` launcher
# function to your shell.
#
# Safe to re-run. Backs up everything it touches. Nothing is deleted.
#
#   ./setup.sh              interactive
#   ./setup.sh --dry-run    show what would happen, change nothing

set -euo pipefail

CLAUDE_JSON="$HOME/.claude.json"
CLAUDE_DIR="$HOME/.claude"
PROFILE_DIR="$CLAUDE_DIR/mcp-profiles"
BIN_DIR="$CLAUDE_DIR/bin"
SKILLS="$CLAUDE_DIR/skills"
SKILLS_OFF="$CLAUDE_DIR/skills-off"
STAMP="$(date +%Y-%m-%d)"
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

say()  { printf "\n\033[1m%s\033[0m\n" "$*"; }
info() { printf "  %s\n" "$*"; }
warn() { printf "  \033[33m! %s\033[0m\n" "$*"; }
run()  { if [ "$DRY" = 1 ]; then info "[dry-run] $*"; else eval "$@"; fi; }

ask() { # ask "question" -> 0 if yes
  [ "$DRY" = 1 ] && { info "[dry-run] would ask: $1"; return 1; }
  printf "  %s [y/N] " "$1"; read -r a </dev/tty; [ "$a" = "y" ] || [ "$a" = "Y" ]
}

command -v jq >/dev/null 2>&1 || { echo "This script needs jq. brew install jq"; exit 1; }
[ -f "$CLAUDE_JSON" ] || { echo "No $CLAUDE_JSON found. Run Claude Code once first."; exit 1; }

# ---------------------------------------------------------------- diagnose
say "1. Current overhead"

skill_bytes=0
if [ -d "$SKILLS" ]; then
  skill_bytes=$(for d in "$SKILLS"/*/; do
    [ -f "$d/SKILL.md" ] || continue
    awk '/^---$/{c++} c==1{print} c==2{exit}' "$d/SKILL.md"
  done 2>/dev/null | wc -c | tr -d ' ')
fi
skill_count=$(find "$SKILLS" -maxdepth 1 -mindepth 1 \( -type d -o -type l \) 2>/dev/null | wc -l | tr -d ' ')
info "skills active:        ${skill_count:-0}  (~$((skill_bytes/4)) tokens of descriptions)"

for f in "$CLAUDE_DIR/CLAUDE.md" "$CLAUDE_DIR"/projects/*/memory/MEMORY.md; do
  [ -f "$f" ] || continue
  b=$(wc -c <"$f" | tr -d ' ')
  info "${f#$CLAUDE_DIR/}:  $b bytes (~$((b/4)) tokens)"
done

# every server across global + all project scopes
ALL_SERVERS=$(jq -r '
  ((.mcpServers // {}) + ([.projects // {} | .[] | .mcpServers // {}] | add // {}))
  | keys[]' "$CLAUDE_JSON" 2>/dev/null | sort -u)
server_count=$(echo "$ALL_SERVERS" | grep -c . || true)
info "local MCP servers:    $server_count"
[ "$server_count" -gt 0 ] && echo "$ALL_SERVERS" | sed 's/^/      - /'
warn "claude.ai connectors are NOT counted here and cannot be scripted."
warn "Check them with /mcp in a session or at claude.ai settings > Connectors."

# ---------------------------------------------------------------- profiles
say "2. MCP profiles"

if [ "$server_count" -eq 0 ]; then
  info "No local MCP servers configured. Skipping profiles."
else
  info "Profiles let you launch with only the servers a task needs."
  info "Credentials are copied verbatim from your existing config."
  echo
  info "Which server(s) should load by DEFAULT? (space separated, or 'none')"
  echo "$ALL_SERVERS" | sed 's/^/      /'
  if [ "$DRY" = 1 ]; then
    BASE="none"; info "[dry-run] would prompt for default servers"
  else
    printf "  default: "; read -r BASE </dev/tty
  fi
  BASE=${BASE:-none}

  run "mkdir -p '$PROFILE_DIR' && chmod 700 '$PROFILE_DIR'"

  gen_profile() { # gen_profile <name> <server>...
    local out="$1"; shift
    local keep; keep=$(printf '%s\n' "$@" | jq -R . | jq -s .)
    if [ "$DRY" = 1 ]; then info "[dry-run] would write $out.json with: $*"; return; fi
    jq --argjson keep "$keep" '
      ((.mcpServers // {}) + ([.projects // {} | .[] | .mcpServers // {}] | add // {}))
      | { mcpServers: with_entries(select(.key as $k | $keep | index($k))) }
    ' "$CLAUDE_JSON" > "$PROFILE_DIR/$out.json"
    chmod 600 "$PROFILE_DIR/$out.json"
    info "wrote $out.json  ->  $(jq -r '.mcpServers|keys|join(", ")' "$PROFILE_DIR/$out.json")"
  }

  if [ "$BASE" = "none" ]; then
    if [ "$DRY" = 1 ]; then info "[dry-run] would write base.json -> (empty)"
    else
      echo '{"mcpServers":{}}' > "$PROFILE_DIR/base.json"; chmod 600 "$PROFILE_DIR/base.json"
      info "wrote base.json  ->  (empty)"
    fi
  else
    gen_profile base $BASE
  fi
  gen_profile all $(echo "$ALL_SERVERS" | tr '\n' ' ')

  info ""
  info "Now add task profiles. Blank name when done."
  while :; do
    if [ "$DRY" = 1 ]; then info "[dry-run] would prompt for task profiles"; break; fi
    printf "  profile name (e.g. build): "; read -r pname </dev/tty
    [ -z "$pname" ] && break
    printf "  servers for '$pname': "; read -r psrv </dev/tty
    [ -z "$psrv" ] && { warn "no servers given, skipped"; continue; }
    [ "$BASE" = "none" ] && gen_profile "$pname" $psrv || gen_profile "$pname" $BASE $psrv
  done
fi

# ---------------------------------------------------------------- ccskills
say "3. ccskills helper"
run "mkdir -p '$BIN_DIR' '$SKILLS_OFF'"

if [ "$DRY" = 0 ]; then
cat > "$BIN_DIR/ccskills" <<'CCSKILLS'
#!/usr/bin/env bash
# Park and restore Claude Code skills. Parked skills stay readable at
# ~/.claude/skills-off/<name>/SKILL.md - Claude can use them without a restart.
set -euo pipefail
S="$HOME/.claude/skills"; OFF="$HOME/.claude/skills-off"
MANIFEST="$HOME/.claude/skills-groups.json"
mkdir -p "$S" "$OFF"
core() { [ -f "$MANIFEST" ] && jq -r '.core[]?' "$MANIFEST" 2>/dev/null || true; }
members() {
  if [ -f "$MANIFEST" ] && jq -e --arg g "$1" 'has($g)' "$MANIFEST" >/dev/null 2>&1
  then jq -r --arg g "$1" '.[$g][]' "$MANIFEST"; else echo "$1"; fi
}
mv_skill() { [ -e "$2/$1" ] || return 0; rm -rf "${3:?}/$1"; mv "$2/$1" "$3/$1"; }
case "${1:-list}" in
  on)  shift; for a in "$@"; do while read -r n; do [ -n "$n" ] || continue
         [ -e "$OFF/$n" ] && { mv_skill "$n" "$OFF" "$S"; echo "  on  $n"; }
       done < <(members "$a"); done ;;
  off) shift; for a in "$@"; do while read -r n; do [ -n "$n" ] || continue
         core | grep -qx "$n" && { echo "  skip $n (core)"; continue; }
         [ -e "$S/$n" ] && { mv_skill "$n" "$S" "$OFF"; echo "  off $n"; }
       done < <(members "$a"); done ;;
  core) for d in "$S"/*/; do [ -e "$d" ] || continue; n=$(basename "$d")
          core | grep -qx "$n" || mv_skill "$n" "$S" "$OFF"; done; echo "reset to core." ;;
  all)  for d in "$OFF"/*/; do [ -e "$d" ] || continue
          mv_skill "$(basename "$d")" "$OFF" "$S"; done; echo "all activated." ;;
  find) shift; grep -ril "${1:?keyword}" "$S"/*/SKILL.md "$OFF"/*/SKILL.md 2>/dev/null \
          | sed -E "s|^$HOME/.claude/skills-off/|[parked] |; s|^$HOME/.claude/skills/|[active] |; s|/SKILL.md$||" ;;
  list|"")
    echo "active: $(find "$S" -maxdepth 1 -mindepth 1 \( -type d -o -type l \) | wc -l | tr -d ' ')   parked: $(find "$OFF" -maxdepth 1 -mindepth 1 \( -type d -o -type l \) | wc -l | tr -d ' ')"
    [ -f "$MANIFEST" ] && for g in $(jq -r 'keys[]' "$MANIFEST"); do
      a=0; p=0; while read -r n; do [ -n "$n" ] || continue
        [ -e "$S/$n" ] && a=$((a+1)); [ -e "$OFF/$n" ] && p=$((p+1))
      done < <(jq -r --arg g "$g" '.[$g][]' "$MANIFEST")
      printf "  %-14s %s active / %s parked\n" "$g" "$a" "$p"; done ;;
  *) echo "usage: ccskills [list|on|off|core|all|find]"; exit 1 ;;
esac
CCSKILLS
chmod +x "$BIN_DIR/ccskills"
fi
info "installed $BIN_DIR/ccskills"

# ---------------------------------------------------------------- park skills
say "4. Park unused skills"
if [ "${skill_count:-0}" -lt 20 ]; then
  info "Only ${skill_count:-0} skills active. Not worth parking. Skipping."
else
  info "$skill_count skills are costing ~$((skill_bytes/4)) tokens every message."
  info "Parked skills remain fully usable - Claude reads them from skills-off/ on demand."
  echo
  info "Which skills should stay ALWAYS resident? (space separated names)"
  info "Pick the handful you invoke constantly. Everything else gets parked."
  if [ "$DRY" = 1 ]; then
    info "[dry-run] would prompt for the resident set, then park the rest"
  else
    printf "  keep: "; read -r KEEP </dev/tty
    if [ -n "$KEEP" ]; then
      if ask "Back up $SKILLS first? (can be large)"; then
        tar czf "$CLAUDE_DIR/skills-backup-$STAMP.tgz" -C "$CLAUDE_DIR" skills
        info "backup: $CLAUDE_DIR/skills-backup-$STAMP.tgz"
      fi
      # group everything else by simple name prefix, else 'other'
      python3 - "$SKILLS" "$SKILLS_OFF" "$CLAUDE_DIR/skills-groups.json" "$KEEP" <<'PY'
import json, os, sys, re
skills, off, manifest, keep = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4].split()
names = sorted(set(os.listdir(skills)) | set(os.listdir(off)))
names = [n for n in names if not n.startswith('.')]
groups = {}
for n in names:
    if n in keep: continue
    m = re.match(r'^([a-z0-9]+)-', n)
    g = m.group(1) if m and sum(1 for x in names if x.startswith(m.group(1)+'-')) >= 3 else 'other'
    groups.setdefault(g, []).append(n)
groups['core'] = keep
json.dump(groups, open(manifest, 'w'), indent=2)
print(f"  manifest: {len(groups)-1} groups + core({len(keep)})")
PY
      "$BIN_DIR/ccskills" core
      "$BIN_DIR/ccskills" list
    else
      warn "no keep list given, skipping"
    fi
  fi
fi

# ---------------------------------------------------------------- shell
say "5. Shell launcher"
RC="$HOME/.zshrc"; [ -n "${BASH_VERSION:-}" ] && RC="$HOME/.bashrc"
[ -f "$HOME/.zshrc" ] && RC="$HOME/.zshrc"

if grep -q "cc: claude code profile launcher" "$RC" 2>/dev/null; then
  info "launcher already present in $RC, leaving it alone"
elif [ "$DRY" = 1 ]; then
  info "[dry-run] would append cc() launcher to $RC"
else
  cp "$RC" "$RC.bak-$STAMP" 2>/dev/null || true
  cat >> "$RC" <<'RCBLOCK'

# --- cc: claude code profile launcher ---
# `cc` launches with the base MCP profile. `cc <name>` picks another.
# `cc none` runs with zero MCP servers. Profiles: ~/.claude/mcp-profiles/
#
# This launcher deliberately adds NO permission flags. Claude Code's normal
# approval prompts stay exactly as they are. If you personally want extra
# flags, set CC_CLAUDE_FLAGS in your shell profile, e.g.
#   export CC_CLAUDE_FLAGS="--model opus"
export PATH="$HOME/.claude/bin:$PATH"
cc() {
  local profile="${1:-base}" dir="$HOME/.claude/mcp-profiles" args
  if [ "$profile" = "none" ]; then
    args="--strict-mcp-config"
  elif [ -f "$dir/$profile.json" ]; then
    args="--strict-mcp-config --mcp-config $dir/$profile.json"
  else
    echo "cc: no profile '$profile'. Available:" >&2
    ls "$dir" 2>/dev/null | sed 's/\.json$//; s/^/  /' >&2; return 1
  fi
  # NOTE: --mcp-config is variadic, so it must stay last on the line.
  claude ${CC_CLAUDE_FLAGS:-} $args
}
# --- end cc launcher ---
RCBLOCK
  info "appended launcher to $RC (backup: $RC.bak-$STAMP)"
fi

# ---------------------------------------------------------------- secrets
say "6. Secret scan"
hits=$( { grep -ohiE "(Bearer [A-Za-z0-9._-]{20,}|access_token=[A-Za-z0-9]{20,}|eyJ[A-Za-z0-9._-]{30,})" \
  "$CLAUDE_DIR"/settings.json "$CLAUDE_DIR"/settings.local.json 2>/dev/null || true; } | wc -l | tr -d ' ')
if [ "${hits:-0}" -gt 0 ]; then
  warn "$hits possible credential(s) found in your settings allowlists."
  warn "Approved commands are stored verbatim. Review and remove:"
  warn "  jq -r '.permissions.allow[]' ~/.claude/settings*.json | grep -iE 'token|bearer|key'"
else
  info "no obvious credentials in settings allowlists"
fi

# ---------------------------------------------------------------- done
say "Done"
cat <<EOF
  Next:
    1. Open a NEW terminal (or: source $RC)
    2. Run: cc
    3. Run /context inside the session and compare to your starting number
    4. Prune connectors by hand - /mcp in session, or claude.ai > Connectors.
       The CLI cannot manage those.

  Reverse anything:
    ccskills all                       restore every skill
    cc all                             load every MCP server
    $RC.bak-$STAMP                     original shell config
EOF
