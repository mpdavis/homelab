#!/usr/bin/env bash
# Offline checks for the compose side of the repo — what doco-cd would
# otherwise only discover on the host after merge:
#   - every compose file under the stack trees and docker/doco-cd/ renders
#   - every external_secrets entry is shaped like a Bitwarden UUID
#   - every stack tree has a doco-cd deploy config that discovers it
#   - every Caddyfile parses with the Caddy build the host will run
#   - no hostname is served by more than one Caddyfile on a host, since a
#     public/tailnet duplicate would silently expose a tailnet site
#   - every host runs the same monitoring agent config
set -euo pipefail

# One tree per host: docker/apps/ is the compose host's, the others are named for theirs.
trees=(docker/apps docker/infra docker/trading)
doco="docker/doco-cd"
# Hosts' deploy configs: together in docker/doco-cd/, or in the host's own tree.
configs=("$doco"/.doco-cd.yaml "$doco"/.doco-cd.*.yaml)
for tree in "${trees[@]}"; do
  f="$tree/.doco-cd.${tree##*/}.yaml"
  [ -f "$f" ] && configs+=("$f")
done
status=0
# The Cloudflare module rejects anything not shaped like a real token (40
# chars of [A-Za-z0-9_-]) at provision time, so "placeholder" fails validate.
fake_cf_token=$(printf 'x%.0s' {1..40})

fail() {
  printf '::error::%s\n' "$*"
  status=1
}

# Variables doco-cd supplies at deploy time (external_secrets and
# environment keys) as NAME=placeholder, so `compose config` can interpolate
# `${VAR:?}` references. doco-cd configs are flat enough that indented
# upper-case keys are exactly those.
placeholders() {
  cat "$@" 2>/dev/null | sed -n 's/^ \{2,\}\([A-Z][A-Z0-9_]*\):.*/\1=placeholder/p' | sort -u
}

check_secret_ids() {
  local file=$1 name id
  awk '/^external_secrets:/ {in_s=1; next} /^[^ #]/ {in_s=0} in_s && /^  [A-Z]/' "$file" |
    while read -r name id; do
      [[ "$id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
        echo "$file: ${name%:} is not a Bitwarden secret UUID: $id"
    done
}

render() {
  local compose=$1
  shift
  local env_args
  mapfile -t env_args < <(placeholders "$@")
  if env "${env_args[@]}" \
    docker compose --project-directory "$(dirname "$compose")" --file "$compose" config --quiet; then
    echo "ok   $compose"
  else
    fail "$compose does not render"
  fi
}

while read -r problem; do
  fail "$problem"
done < <(for f in "${configs[@]}"; do
  if [ -f "$f" ]; then check_secret_ids "$f"; fi
done
for tree in "${trees[@]}"; do
  for f in "$tree"/*/.doco-cd.yml; do
    if [ -f "$f" ]; then check_secret_ids "$f"; fi
  done
done)

for compose in "$doco"/compose*.yaml; do
  render "$compose" "${configs[@]}"
done

for tree in "${trees[@]}"; do
  # docker/apps/ is the default deploy config; every other tree needs a target.
  cfg="$doco/.doco-cd.yaml"
  [ "$tree" = docker/apps ] || cfg="$doco/.doco-cd.${tree##*/}.yaml"
  own="$tree/.doco-cd.${tree##*/}.yaml"
  if [ -f "$own" ]; then
    cfg=$own
    # Without these doco-cd's next self-update would look for its config elsewhere.
    grep -q "^  DOCO_CONFIG_DIR: $tree\$" "$cfg" ||
      fail "$cfg does not set DOCO_CONFIG_DIR to $tree"
    grep -q "^  DOCO_TARGET: ${tree##*/}\$" "$cfg" ||
      fail "$cfg does not set DOCO_TARGET to ${tree##*/}"
  fi
  grep -q "^working_dir: $tree\$" "$cfg" 2>/dev/null ||
    fail "$cfg does not discover $tree/, so nothing would deploy it"
done

for tree in "${trees[@]}"; do
  for compose in "$tree"/*/compose.yaml; do
    [ -f "$compose" ] || continue
    render "$compose" "$(dirname "$compose")/.doco-cd.yml"
  done
done

for tree in "${trees[@]}"; do
  proxy="$tree/proxy"
  [ -d "$proxy" ] || continue
  # Validate against the image the stack actually pins, not a stock Caddy:
  # the Caddyfiles use the Cloudflare DNS module, which only that build has.
  image=$(sed -n 's/^ *image: *\(ghcr.io\/mpdavis\/caddy-cloudflare[^ ]*\)/\1/p' "$proxy/compose.yaml" | head -1)
  if [ -z "$image" ]; then
    fail "$proxy/compose.yaml pins no caddy image"
    continue
  fi

  # The whole directory, so files the Caddyfiles import resolve at the same
  # /etc/caddy paths the stack mounts them at.
  for caddyfile in "$proxy"/Caddyfile.*; do
    if out=$(docker run --rm -e CLOUDFLARE_API_TOKEN="$fake_cf_token" -e CROWDSEC_BOUNCER_KEY=placeholder \
      -v "$PWD/$proxy:/etc/caddy:ro" "$image" \
      caddy validate --adapter caddyfile --config "/etc/caddy/${caddyfile##*/}" 2>&1); then
      echo "ok   $caddyfile"
    else
      printf '%s\n' "$out"
      fail "$caddyfile does not validate"
    fi
  done

  dupes=$(grep -hoE '^[a-z0-9*][a-z0-9.*-]*\.[a-z]+' "$proxy"/Caddyfile.* | sort | uniq -d)
  [ -z "$dupes" ] || fail "$proxy serves these hostnames from more than one Caddyfile: $dupes"
done

# A hostname may only be served by one host, whichever Caddyfile it is in.
caddyfiles=()
for tree in "${trees[@]}"; do
  for f in "$tree"/proxy/Caddyfile.*; do
    [ -f "$f" ] && caddyfiles+=("$f")
  done
done
across=$(grep -hoE '^[a-z0-9*][a-z0-9.*-]*\.[a-z]+' "${caddyfiles[@]}" | sort | uniq -d)
[ -z "$across" ] || fail "these hostnames are served by more than one host: $across"

# The agent config is copied per tree because a stack can only mount files
# from its own directory; the copies must not drift.
agents=()
for tree in "${trees[@]}"; do
  f="$tree/monitoring/alloy/config.alloy"
  [ -f "$f" ] && agents+=("$f")
done
for f in "${agents[@]:1}"; do
  cmp -s "${agents[0]}" "$f" || fail "$f differs from ${agents[0]}; the agent config must be identical on every host"
done

exit "$status"
