#!/usr/bin/env bash
# Wrapper um db2_upgrade.yml: immer genau ein Host, Bestätigung vor Downtime, Log je Lauf.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STEPS_ALL=(02_prepare 03_upgrade_instance 04_upgrade_databases 05_post)
STEPS_OK=("${STEPS_ALL[@]}" 06_cleanup)   # erlaubt für "steps"; 06 nie in upgrade/resume

usage() {
  cat <<EOF
Aufruf: $(basename "$0") -l HOST [-i INVENTORY] [-y] [-p] <befehl> [-- weitere ansible-playbook-Argumente]

Befehle:
  precheck            00_install + 01_precheck, keine Downtime
  upgrade             kompletter Lauf (02_prepare .. 05_post)
  resume <schritt>    ab diesem Schritt weiter (${STEPS_ALL[*]})
  steps <s1> [s2...]  genau diese Schritte (${STEPS_OK[*]})
  cleanup             nur 06_cleanup (Explain-Tabellen, alte Kopie entfernen) – erst nach Stabilisierung

Optionen:
  -l HOST       Pflicht, genau ein Host (keine Muster/Listen)
  -i INVENTORY  Standard: \$DB2_UPGRADE_INVENTORY, sonst inventory/hosts.local.ini, sonst inventory/hosts.ini
  -y            keine Rückfrage vor Downtime-Schritten
  -p            db2prereqcheck vor db2_install (nur wenn 00_install wirklich installiert)
  -h            diese Hilfe
EOF
}

die() { echo "FEHLER: $1" >&2; exit "${2:-1}"; }

check_step() {  # check_step <schritt> <erlaubte...>
  local step="$1" s; shift
  for s in "$@"; do [[ "$step" == "$s" ]] && return 0; done
  die "Unbekannter Schritt '$step' (erlaubt: $*)" 2
}

default_inventory="$SCRIPT_DIR/inventory/hosts.ini"
# Echte Hosts und Pfade gehören nicht ins öffentliche Repo: *.local.ini steht in .gitignore und hat Vorrang.
[[ -e "$SCRIPT_DIR/inventory/hosts.local.ini" ]] && default_inventory="$SCRIPT_DIR/inventory/hosts.local.ini"
host="" inventory="${DB2_UPGRADE_INVENTORY:-$default_inventory}" yes=0 prereq=0
while getopts ":l:i:yph" opt; do
  case "$opt" in
    l) host="$OPTARG" ;;
    i) inventory="$OPTARG" ;;
    y) yes=1 ;;
    p) prereq=1 ;;
    h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
shift $((OPTIND - 1))

[[ -n "$host" ]] || die "-l HOST fehlt – Lauf gegen alle Hosts wird verweigert." 2
bad_host_re='[,:*!&]'
[[ "$host" =~ $bad_host_re ]] && die "-l muss genau ein Host sein (kein , : * ! &): '$host'" 2
[[ $# -ge 1 ]] || { usage >&2; exit 2; }

cmd="$1"; shift
steps=()
case "$cmd" in
  precheck) ;;
  upgrade) steps=("${STEPS_ALL[@]}") ;;
  resume)
    [[ $# -ge 1 && "$1" != "--" ]] || die "resume braucht einen Schritt" 2
    check_step "$1" "${STEPS_ALL[@]}"
    found=0
    for s in "${STEPS_ALL[@]}"; do
      [[ "$s" == "$1" ]] && found=1
      if (( found )); then steps+=("$s"); fi
    done
    shift ;;
  steps)
    while [[ $# -gt 0 && "$1" != "--" ]]; do check_step "$1" "${STEPS_OK[@]}"; steps+=("$1"); shift; done
    [[ ${#steps[@]} -gt 0 ]] || die "steps braucht mindestens einen Schritt" 2 ;;
  cleanup) steps=(06_cleanup) ;;
  *) die "Unbekannter Befehl '$cmd'" 2 ;;
esac
[[ $# -gt 0 && "$1" == "--" ]] && shift   # Rest geht unverändert an ansible-playbook

playbook="${ANSIBLE_PLAYBOOK:-ansible-playbook}"
command -v "$playbook" >/dev/null 2>&1 || die "ansible-playbook nicht gefunden ($playbook)"
[[ -e "$inventory" ]] || die "Inventory '$inventory' nicht gefunden"

# Elternverzeichnis der Rolle, damit role_db2_upgrade ohne Installation gefunden wird.
export ANSIBLE_ROLES_PATH="$(dirname "$SCRIPT_DIR")${ANSIBLE_ROLES_PATH:+:$ANSIBLE_ROLES_PATH}"

# Auch ein Gruppenname (z. B. db2_servers) oder "all" passt auf -l – Ansible selbst auflösen lassen.
matched="$("$playbook" -i "$inventory" "$SCRIPT_DIR/db2_upgrade.yml" -l "$host" "$@" --list-hosts)" ||
  die "Host '$host' konnte im Inventory '$inventory' nicht aufgelöst werden"
matched="$(sed '1,/hosts (/d' <<<"$matched" | xargs)"
[[ "$matched" == "$host" ]] || die "-l muss genau ein Host der Gruppe db2_servers sein; '$host' ergibt: ${matched:-keinen Host}" 2

# JSON-Liste der Schritte, z. B. ["04_upgrade_databases","05_post"]
json=""
for s in "${steps[@]+"${steps[@]}"}"; do json+="${json:+,}\"$s\""; done
extra_vars="{\"db2_upgrade_steps\": [$json]"
if (( prereq )); then extra_vars+=', "db2_prereqcheck": true'; fi
extra_vars+="}"

if [[ ${#steps[@]} -gt 0 && $yes -eq 0 ]]; then
  echo "ACHTUNG: Schritte ${steps[*]} auf $host bedeuten Downtime bzw. Änderungen am System."
  read -r -p "Zur Bestätigung den Hostnamen eingeben: " answer || answer=""
  [[ "$answer" == "$host" ]] || die "Abgebrochen (Eingabe '$answer' ≠ '$host')."
fi

log_dir="${DB2_UPGRADE_LOG_DIR:-$SCRIPT_DIR/logs}"
mkdir -p "$log_dir"
export ANSIBLE_LOG_PATH="$log_dir/db2_upgrade_${host}_${cmd}_$(date +%Y%m%d_%H%M%S).log"

echo "Log: $ANSIBLE_LOG_PATH"
rc=0
"$playbook" -i "$inventory" "$SCRIPT_DIR/db2_upgrade.yml" -l "$host" -e "$extra_vars" "$@" || rc=$?

echo "Log: $ANSIBLE_LOG_PATH"
if [[ $rc -eq 0 ]]; then
  echo "OK: $cmd auf $host erfolgreich."
else
  echo "FEHLGESCHLAGEN: $cmd auf $host (rc=$rc). Ursache im Log prüfen. Erneut starten mit: resume <schritt>"
fi
exit "$rc"
