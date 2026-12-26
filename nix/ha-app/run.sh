# shellcheck shell=bash
# Entry point of the Home Assistant app image. nix/ha-app.nix wraps it
# and supplies tinc, tincd, jq and busybox.
#
# The Supervisor mounts the private data of the app at /data and writes
# the options of the user to /data/options.json before each start.

options=/data/options.json
confbase=/data/tinc

invite_url=$(jq -r '.invite_url // ""' "$options")
log_level=$(jq -r '.log_level // "info"' "$options")
mapfile -t addresses < <(jq -r '.addresses // [] | .[]' "$options")

if [[ ! -e $confbase/tinc.conf ]]; then
  if [[ -z $invite_url ]]; then
    echo "This node is not in a network. Set the option 'Invitation URL', then start the app again." >&2
    exit 1
  fi
  # An interrupted join keeps its key. The next start continues with it.
  tinc -c "$confbase" join "$invite_url"

  # Without a Subnet, the other nodes do not route traffic to this node.
  name=$(tinc -c "$confbase" get Name)
  if ! grep -qi '^[[:space:]]*Subnet' "$confbase/hosts/$name"; then
    for address in "${addresses[@]}"; do
      tinc -c "$confbase" add Subnet "${address%/*}"
    done
  fi
fi

# `tinc join` does not apply the addresses of an invitation. Write tinc-up
# on each start, so that a change of the option has an effect. tincd sets
# INTERFACE when it runs the script.
{
  echo "#!/bin/sh"
  echo "ip link set dev \"\$INTERFACE\" up"
  for address in "${addresses[@]}"; do
    printf "ip addr add %q dev \"\$INTERFACE\"\n" "$address"
  done
} >"$confbase/tinc-up"

case $log_level in
  debug) debug=1 ;;
  trace) debug=3 ;;
  *) debug=0 ;;
esac

# ScriptsInterpreter: /data can be a noexec mount.
exec tincd -c "$confbase" -D --debug="$debug" -o ScriptsInterpreter=sh
