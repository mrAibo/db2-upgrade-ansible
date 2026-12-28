#!/usr/bin/env bash
# Ganze Rolle über den Wrapper gegen eine Db2-Attrappe (tests/fake_db2.sh), nur in einem Wegwerf-Container ausführen:
#   docker run --rm --tmpfs /mnt/db2media -v "$PWD":/src:ro python:3.12-slim bash /src/role_db2_upgrade/tests/e2e_docker.sh
# Optional Teil 1, 2 oder 3 als Argument: unabhängig voneinander, parallel in je einem Container startbar.
set -u
part="${1:-all}"
[[ -f /.dockerenv ]] || { echo "Nur im Container ausführen (legt Benutzer und /opt/ibm an)."; exit 2; }
pip -q install ansible-core >/dev/null 2>&1 || { echo "ansible-core nicht installierbar"; exit 2; }
export PYTHONWARNINGS=ignore ANSIBLE_NOCOLOR=1

mkdir /repo && cp -r /src/role_db2_upgrade /repo/ && chmod -R go-w /repo
R=/repo/role_db2_upgrade; F=$R/tests/fake_db2.sh; chmod 755 "$F"
useradd -m db2inst1; useradd -m db2fenc1; chmod 755 ~db2inst1
B=~db2inst1/sqllib/bin; mkdir -p "$B"
for c in db2 db2level db2start db2stop db2set db2look db2licm db2exmig; do cp "$F" "$B/$c"; done
cp "$F" /usr/local/bin/systemctl
echo "export PATH=$B:\$PATH" > ~db2inst1/sqllib/db2profile

# Image-Attrappe: db2_install legt die Binaries unter -b <Pfad> an
mkdir -p /tmp/i/universal && cp "$F" /tmp/i/universal/fake
cat > /tmp/i/universal/db2_install <<'E'
#!/bin/bash
p=$2; mkdir -p $p/{instance,bin,adm}
mkdir -p $p/install; printf '#!/bin/bash\necho "#PATH:VRMF:FIXPACK"\necho "%s:$(cat %s/level):0"\n' $p $p > $p/install/db2ls; echo 12.1.0.0 > $p/level; chmod 755 $p/install/db2ls
for f in instance/db2iupgrade bin/db2ckupgrade adm/db2licm; do cp "$(dirname "$0")/fake" "$p/$f"; done
E
chmod 755 /tmp/i/universal/*
tar -C /tmp/i -czf /mnt/db2media/img.tar.gz universal
mkdir -p /tmp/fp/universal
printf '#!/bin/bash\necho "installFixPack $*" >> /fake/calls; echo 12.1.6.0 > $2/level\n' > /tmp/fp/universal/installFixPack
chmod 755 /tmp/fp/universal/installFixPack; tar -C /tmp/fp -czf /mnt/db2media/fp.tar.gz universal
echo good > /mnt/db2media/ok.lic; echo trial > /mnt/db2media/bad.lic

cat > /tmp/inv.ini <<'E'
[db2_servers]
h1 ansible_connection=local db2_app_stop_cmds='["echo \"app stop\" >> /fake/calls"]' db2_app_start_cmds='["echo \"app start\" >> /fake/calls"]'
h2 ansible_connection=local
[db2_servers:vars]
ansible_python_interpreter=/usr/local/bin/python3
ansible_become_method=su
db2_media_archive=/mnt/db2media/img.tar.gz
db2_license_file=/mnt/db2media/ok.lic
db2_work_dir=/work
db2_systemd_service=cm-db2
db2_min_free_mb_extract=1
db2_min_free_mb_install=1
E

fails=0
reset() {  # Ausgangslage: 11.5, Instanz läuft, 12.1 nicht installiert
  rm -rf /fake /work /opt/ibm; mkdir -p /fake /opt/ibm/db2/V11.5/{instance,install}
  cp "$F" /opt/ibm/db2/V11.5/instance/db2ilist; cp "$F" /opt/ibm/db2/V11.5/install/db2_deinstall
  echo 11.5 > /fake/inst_ver; echo "ICMNLSDB RMDB" > /fake/dbs; touch /fake/running /fake/unit_active /fake/calls; chmod -R 777 /fake
}
run() { : > /fake/calls; bash $R/db2_upgrade.sh -i /tmp/inv.ini "$@" >/tmp/out 2>&1; rc=$?; chmod -R 777 /fake; }
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1 (rc=$rc)"; tail -40 /tmp/out; cat /fake/calls; fails=$((fails+1)); fi; }
called() { grep -q -- "$1" /fake/calls; }
line() { grep -n -m1 -- "$1" /fake/calls | cut -d: -f1; }

if [[ $part == all || $part == 1 ]]; then
reset
run -l db2_servers -y upgrade;  check "Gruppe als -l abgelehnt" '[[ $rc -eq 2 && ! -s /fake/calls ]]'
run -l h1 precheck;             check "precheck ok, ohne Downtime" '[[ $rc -eq 0 ]] && called "ckupgrade -instOnly" && ! called "app stop" && ! called db2stop'
check "alle lokalen DBs automatisch, ohne entfernte" 'called "ckupgrade ICMNLSDB" && called "ckupgrade RMDB" && ! called "ckupgrade REMDB"'
run -l h1 -y resume 03_upgrade_instance; check "03 ohne Backup abgelehnt" '[[ $rc -ne 0 ]] && grep -q "Kein Backup von" /tmp/out && ! called db2iupgrade'
run -l h1 precheck -- -e db2_license_file=/mnt/db2media/bad.lic; check "falsche Lizenz schon im Precheck" '[[ $rc -ne 0 ]] && grep -q "nicht wirksam" /tmp/out'
touch /fake/fail_instcheck; run -l h1 precheck; check "Instanz-Check schlägt im Precheck an" '[[ $rc -ne 0 ]] && called instOnly'; rm /fake/fail_instcheck
echo "ICMNLSDB RMDB VERGESSEN" > /fake/dbs; run -l h1 precheck -- -e '{"db2_databases":["ICMNLSDB","RMDB"]}'; check "vergessene DB gemeldet" '[[ $rc -ne 0 ]] && grep -q "fehlen in db2_databases: VERGESSEN" /tmp/out'
fi

if [[ $part == all || $part == 2 ]]; then
reset; touch /fake/fail_iupgrade; chmod 777 /fake/fail_iupgrade
run -l h1 -y upgrade;           check "db2iupgrade-Fehler bricht ab" '[[ $rc -ne 0 ]] && called db2iupgrade && ! called "upgrade database" && ! called "app start"'
run -l h1 -y upgrade;           check "erneuter Lauf bei gestoppter Instanz" '[[ $rc -eq 0 && $(cat /fake/inst_ver) == 12.1 && -e /fake/upgraded_ICMNLSDB && -e /fake/upgraded_RMDB ]]'
check "Db2 am Ende unter systemd, nie an aktivem Dienst vorbei gestoppt" '[[ -e /fake/unit_active && -e /fake/running ]] && ! called UNIT-RACE && [[ $(line "systemctl start") -lt $(line "app start") ]]'
check "Reihenfolge stop < backup < iupgrade < upgrade db < start" '[[ $(line "app stop") -lt $(line "backup db") && $(line "backup db") -lt $(line db2iupgrade) && $(line db2iupgrade) -lt $(line "upgrade database") && $(line "upgrade database") -lt $(line "app start") ]]'
run -l h1 -y upgrade;           check "Lauf auf fertigem System: kein zweites Upgrade" '[[ $rc -eq 0 ]] && ! called db2iupgrade && ! called "upgrade database" && ! called "backup db"'
mkdir -p /etc/systemd/system; echo "ExecStart=/opt/ibm/db2/V11.5/bin/db2fmcd" > /etc/systemd/system/db2fmcd.service
run -l h1 -y cleanup;           check "cleanup bricht bei Verweisen auf die alte Kopie ab" '[[ $rc -ne 0 && -d /opt/ibm/db2/V11.5 ]] && grep -q "zuerst umstellen: /etc/systemd/system/db2fmcd.service" /tmp/out'
rm /etc/systemd/system/db2fmcd.service
run -l h1 -y cleanup;           check "cleanup: db2exmig nur ICMNLSDB, alte Kopie weg" '[[ $rc -eq 0 && ! -d /opt/ibm/db2/V11.5 && $(grep -c db2exmig /fake/calls) -eq 1 ]] && called "db2exmig -d ICMNLSDB -e SYSTOOLS"'
fi

if [[ $part == all || $part == 3 ]]; then
reset; mkdir -p /opt/ibm/db2/V12.1/instance /work/image; touch /opt/ibm/db2/V12.1/instance/db2iupgrade
run -l h1 precheck;             check "abgebrochene Installation erkannt" '[[ $rc -ne 0 ]] && grep -q "vermutlich abgebrochen" /tmp/out'

reset; run -l h1 precheck -- -e db2_fixpack_archive=/mnt/db2media/fp.tar.gz
check "Basis + Fix Pack installiert" '[[ $rc -eq 0 ]] && called "installFixPack -b /opt/ibm/db2/V12.1" && [[ ! -e /work/image ]]'
echo 12.1.0.0 > /opt/ibm/db2/V12.1/level
run -l h1 precheck -- -e db2_fixpack_archive=/mnt/db2media/fp.tar.gz; check "nur Basis vorhanden: Abbruch" '[[ $rc -ne 0 ]] && grep -q "Fix Pack fehlt" /tmp/out'

cd $R && env -u ANSIBLE_ROLES_PATH ansible-playbook --syntax-check db2_upgrade.yml >/tmp/out 2>&1; rc=$?
check "ansible-playbook ohne Wrapper findet Rolle und Inventory" '[[ $rc -eq 0 ]]'
fi
echo "Fehlgeschlagen: $fails"; [[ $fails -eq 0 ]]
