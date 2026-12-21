# role_db2_upgrade

In-Place-Upgrade einer Db2-Instanz von 11.5 auf 12.1 (Single-Partition, ohne HADR).

## Ablauf

| Datei | Was passiert | Downtime |
|---|---|---|
| `00_install` (immer) | Nur wenn `db2_new_path/instance/db2iupgrade` fehlt: Mount + Archiv prüfen, Platz prüfen, entpacken, `db2_install`, aufräumen | nein |
| `01_precheck` (immer) | Variablen, Lizenzdatei, 12.1-Binaries vorhanden, Version via `db2level`, HADR-Rolle = STANDARD, Text Search erkennen, Platz für Backups (wenn `02_prepare` läuft), `db2ckupgrade` je DB | nein |
| `02_prepare` | `db2look`/cfg/`db2set` sichern, Apps stoppen, `db2stop force` (SQL1032N toleriert), `db2start`, Offline-Backup je DB | **ja, ab hier** |
| `03_upgrade_instance` | `db2stop force`, Snapshot-Hook, `db2iupgrade -u <fenced> <inst>` (Ausgabe in `db2_work_dir/db2iupgrade.out`) | ja |
| `04_upgrade_databases` | `db2start`, `UPGRADE DATABASE … REBINDALL` nur für DBs mit SQL5035N | ja |
| `05_post` | `db2licm -a`, Version + Connect prüfen, optional `reorgchk`, Apps starten | endet |

Idempotent: Sind die 12.1-Binaries schon installiert, macht 00 nichts. Ist die Instanz schon auf 12.1, werden 02/03 übersprungen;
04 upgradet nur DBs, die noch SQL5035N liefern.
Bricht der Lauf nach `db2iupgrade` ab, einfach erneut starten.

## Voraussetzungen

- Das Update-Dateisystem ist unter `db2_media_mount` bereits gemountet (fstab/autofs/manuell – die Rolle mountet nichts).
- `db2_media_archive` (`.tar.gz`, entpackt nach `server_dec/`) ist für root lesbar – Achtung bei NFS mit `root_squash`.
  Entfällt, wenn Db2 12.1 schon unter `db2_new_path` installiert ist.
- Genug Platz in `db2_work_dir` für Entpacken und Offline-Backups sowie für `db2_new_path` (wird in 00/01 geprüft).
- Freigabe von IBM, dass Content Manager 8.7 Db2 12.1 unterstützt.

## Aufruf

Trockenlauf = `00_install` + `01_precheck`. `00_install` installiert dabei die 12.1-Binaries (keine Downtime);
das ist nötig, weil `db2ckupgrade` aus 12.1 kommt.

```bash
# 1. Trockenlauf: nur Precheck, keine Downtime
ansible-playbook -i inventory db2_upgrade.yml -l db2prod01 -e '{"db2_upgrade_steps": []}'

# 2. Upgrade
ansible-playbook -i inventory db2_upgrade.yml -l db2prod01
```

## host_vars-Beispiel

```yaml
db2_instance: db2inst1
db2_fenced_user: db2fenc1
db2_databases: [ICMNLSDB, RMDB]
db2_work_dir: /db2backup/upgrade_12_1
db2_media_mount: /mnt/db2media
db2_media_archive: /mnt/db2media/v12.1.x_linuxx64_server_dec.tar.gz
db2_license_file: /software/DB2/12.1/db2std_vpc.lic
db2_app_stop_cmds:
  - systemctl stop icmrm
  - su - wasadmin -c '/opt/IBM/WebSphere/AppServer/profiles/AppSrv01/bin/stopServer.sh server1'
db2_app_start_cmds:
  - su - wasadmin -c '/opt/IBM/WebSphere/AppServer/profiles/AppSrv01/bin/startServer.sh server1'
  - systemctl start icmrm
db2_snapshot_cmd: "ssh admin@netapp01 volume snapshot create -vserver svm_db2 -volume db2data -snapshot pre_db2_121"
```

## Wrapper

`db2_upgrade.sh` (neben `db2_upgrade.yml`) ruft das Playbook immer für genau einen Host auf und schreibt ein Log je Lauf.

```bash
./db2_upgrade.sh -l HOST [-i INVENTORY] [-y] <befehl> [-- weitere ansible-playbook-Argumente]

./db2_upgrade.sh -l db2prod01 precheck                      # 00 + 01, keine Downtime
./db2_upgrade.sh -l db2prod01 upgrade                       # 02..05, fragt nach dem Hostnamen
./db2_upgrade.sh -l db2prod01 resume 04_upgrade_databases   # ab Schritt 04 weiter
./db2_upgrade.sh -l db2prod01 -y steps 05_post -- -vv       # genau diese Schritte, ohne Rückfrage
```

- `-l` ist Pflicht und muss ein einzelner Host sein (kein `,` `:` `*` `!` `&`).
- `-i`: Standard `$DB2_UPGRADE_INVENTORY`, sonst `inventory`.
- Vor `upgrade`/`resume`/`steps` muss der Hostname eingetippt werden; `-y` überspringt das.
- Logs: `${DB2_UPGRADE_LOG_DIR:-<Skriptverzeichnis>/logs}/db2_upgrade_<host>_<befehl>_<Zeitstempel>.log`.
- Exit-Code = Exit-Code von `ansible-playbook`; ungültige Aufrufe enden mit 2.
- Test: `bash role_db2_upgrade/tests/test_db2_upgrade_sh.sh` (Stub statt Ansible).

## Rollback (manuell, bewusst nicht automatisiert)

Ein Downgrade von 12.1 auf 11.5 gibt es nicht.

1. **Snapshot** (schnell): Instanz stoppen, NetApp-Snapshot von Daten- und Log-Volumes zurückspielen,
   Instanz mit den 11.5-Binaries neu anlegen bzw. `sqllib` aus dem Snapshot nutzen.
2. **Backup**: 11.5-Instanz neu anlegen (`db2icrt` aus 11.5), `db2 restore db <DB> from <db2_work_dir> taken at <Timestamp>`.
   Die Timestamps gibt `02_prepare` aus.

## Nicht abgedeckt

HADR, pureScale, DPF/mehrere Partitionen, Mounten des Update-Dateisystems.
Db2 Text Search wird erkannt; dann muss `db2_iupgrade_extra_args: '-j "TEXT_SEARCH"'` gesetzt werden (sonst bricht 01 ab).
