#!/usr/bin/env bash
# Test für db2_upgrade.sh mit einem Stub statt ansible-playbook.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WRAPPER="$HERE/../db2_upgrade.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/stub" <<'EOF'
#!/usr/bin/env bash
if [[ " $* " == *" --list-hosts "* ]]; then
  while [[ $1 != -l ]]; do shift; done
  printf '\nplaybook: x\n\n  play #1 (db2_servers): x\tTAGS: []\n    hosts (n):\n'
  if [[ $2 == db2_servers ]]; then printf '      h1\n      h2\n'; else printf '      %s\n' "$2"; fi
  exit 0
fi
{ printf '%s\n' "$@"; echo "LOG=$ANSIBLE_LOG_PATH"; echo "ROLES=$ANSIBLE_ROLES_PATH"; } > "$STUB_OUT"
exit "${STUB_RC:-0}"
EOF
chmod +x "$TMP/stub"
touch "$TMP/inventory"

export ANSIBLE_PLAYBOOK="$TMP/stub" STUB_OUT="$TMP/out" DB2_UPGRADE_LOG_DIR="$TMP/logs"
fails=0

# run <stdin> <args...>: setzt $rc, leert vorher die Stub-Ausgabe
run() {
  local input="$1"; shift
  rm -f "$STUB_OUT"
  printf '%s\n' "$input" | bash "$WRAPPER" -i "$TMP/inventory" "$@" >"$TMP/stdout" 2>&1
  rc=$?
}

check() {  # check <name> <bedingung...>
  local name="$1"; shift
  if "$@"; then echo "PASS: $name"; else echo "FAIL: $name (rc=$rc)"; cat "$TMP/stdout"; fails=$((fails + 1)); fi
}
called() { [[ -f "$STUB_OUT" ]]; }
has() { grep -qxF -- "$1" "$STUB_OUT"; }

run "" precheck
check "ohne -l -> Fehler, Stub nicht gerufen" eval '[[ $rc -ne 0 ]] && ! called'

run "" -l "h1,h2" precheck
check "Host mit Komma -> Fehler" eval '[[ $rc -ne 0 ]] && ! called'

run "" -l db2_servers -y upgrade
check "Gruppenname als -l -> rc 2" eval '[[ $rc -eq 2 ]] && ! called'

run "" -l db2prod01 -y steps 02_prepare 99_foo
check "unbekannter Schritt -> rc 2" eval '[[ $rc -eq 2 ]] && ! called'

run "" -l db2prod01 precheck
check "precheck -> leere Schrittliste und -l" eval '[[ $rc -eq 0 ]] && has "{\"db2_upgrade_steps\": []}" && has db2prod01 && has -l'
check "Log- und Roles-Pfad gesetzt" eval 'grep -q "^LOG=$TMP/logs/db2_upgrade_db2prod01_precheck_" "$STUB_OUT" && grep -qxF "ROLES=$(cd "$HERE/../.." && pwd)" "$STUB_OUT"'

run "wrong" -l db2prod01 upgrade
check "upgrade mit falscher Bestätigung -> Abbruch" eval '[[ $rc -ne 0 ]] && ! called'

run "db2prod01" -l db2prod01 upgrade
check "upgrade mit richtiger Bestätigung" eval '[[ $rc -eq 0 ]] && called'

run "" -l db2prod01 -y upgrade
check "upgrade -y -> alle vier Schritte" eval 'has "{\"db2_upgrade_steps\": [\"02_prepare\",\"03_upgrade_instance\",\"04_upgrade_databases\",\"05_post\"]}"'

run "" -l db2prod01 -y resume 04_upgrade_databases
check "resume 04 -> 04 und 05" eval 'has "{\"db2_upgrade_steps\": [\"04_upgrade_databases\",\"05_post\"]}"'

run "" -l db2prod01 -y steps 03_upgrade_instance -- --check -vv
check "Argumente nach -- durchgereicht" eval 'has "{\"db2_upgrade_steps\": [\"03_upgrade_instance\"]}" && has --check && has -vv'

run "" -l db2prod01 -p precheck
check "-p precheck -> db2_prereqcheck true" eval 'has "{\"db2_upgrade_steps\": [], \"db2_prereqcheck\": true}"'

run "" -l db2prod01 -y cleanup
check "cleanup -y -> nur 06_cleanup" eval 'has "{\"db2_upgrade_steps\": [\"06_cleanup\"]}"'

run "" -l db2prod01 -y resume 06_cleanup
check "resume 06_cleanup -> rc 2" eval '[[ $rc -eq 2 ]] && ! called'

STUB_RC=3 run "" -l db2prod01 precheck
check "Stub rc 3 -> Wrapper rc 3" eval '[[ $rc -eq 3 ]] && grep -q FEHLGESCHLAGEN "$TMP/stdout"'

mkdir -p "$TMP/r/inventory"; cp "$WRAPPER" "$TMP/r/"; touch "$TMP/r/inventory/hosts.ini"
default() { rm -f "$STUB_OUT"; (unset DB2_UPGRADE_INVENTORY; bash "$TMP/r/db2_upgrade.sh" -l db2prod01 precheck >"$TMP/stdout" 2>&1); rc=$?; }
default
check "ohne -i -> inventory/hosts.ini" eval '[[ $rc -eq 0 ]] && has "$TMP/r/inventory/hosts.ini"'
touch "$TMP/r/inventory/hosts.local.ini"; default
check "ohne -i -> hosts.local.ini hat Vorrang" eval '[[ $rc -eq 0 ]] && has "$TMP/r/inventory/hosts.local.ini"'

echo "Fehlgeschlagen: $fails"
[[ $fails -eq 0 ]]
