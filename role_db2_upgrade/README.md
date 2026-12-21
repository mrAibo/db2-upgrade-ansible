# role_db2_upgrade

In-Place-Upgrade einer Db2-Instanz von 11.5 auf 12.1 (Single-Partition, ohne HADR).

## Ablauf

| Datei | Was passiert | Downtime |
|---|---|---|
| `01_precheck` (immer) | Variablen, 12.1-Binaries vorhanden, Version via `db2level`, HADR-Rolle = STANDARD, `db2ckupgrade` je DB | nein |
| `02_prepare` | `db2look`/cfg/`db2set` sichern, Apps stoppen, `db2stop force; db2start`, Offline-Backup je DB | **ja, ab hier** |
| `03_upgrade_instance` | `db2stop force`, Snapshot-Hook, `db2iupgrade -u <fenced> <inst>` | ja |
| `04_upgrade_databases` | `db2start`, `UPGRADE DATABASE … REBINDALL` nur für DBs mit SQL5035N | ja |
| `05_post` | `db2licm -a`, Version + Connect prüfen, optional `reorgchk`, Apps starten | endet |

Idempotent: Ist die Instanz schon auf 12.1, werden 02/03 übersprungen; 04 upgradet nur DBs, die noch SQL5035N liefern.
Bricht der Lauf nach `db2iupgrade` ab, einfach erneut starten.

## Voraussetzungen

- Db2 12.1 ist unter `db2_new_path` installiert (z. B. über role_ibmcm_install / db2setup).
- Genug Platz in `db2_work_dir` für die Offline-Backups (wird **nicht** geprüft).
- Freigabe von IBM, dass Content Manager 8.7 Db2 12.1 unterstützt.

## Aufruf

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
db2_license_file: /software/DB2/12.1/db2std_vpc.lic
db2_app_stop_cmds:
  - systemctl stop icmrm
  - su - wasadmin -c '/opt/IBM/WebSphere/AppServer/profiles/AppSrv01/bin/stopServer.sh server1'
db2_app_start_cmds:
  - su - wasadmin -c '/opt/IBM/WebSphere/AppServer/profiles/AppSrv01/bin/startServer.sh server1'
  - systemctl start icmrm
db2_snapshot_cmd: "ssh admin@netapp01 volume snapshot create -vserver svm_db2 -volume db2data -snapshot pre_db2_121"
```

## Rollback (manuell, bewusst nicht automatisiert)

Ein Downgrade von 12.1 auf 11.5 gibt es nicht.

1. **Snapshot** (schnell): Instanz stoppen, NetApp-Snapshot von Daten- und Log-Volumes zurückspielen,
   Instanz mit den 11.5-Binaries neu anlegen bzw. `sqllib` aus dem Snapshot nutzen.
2. **Backup**: 11.5-Instanz neu anlegen (`db2icrt` aus 11.5), `db2 restore db <DB> from <db2_work_dir> taken at <Timestamp>`.
   Die Timestamps gibt `02_prepare` aus.

## Nicht abgedeckt

HADR, pureScale, DPF/mehrere Partitionen, Installation der 12.1-Binaries, Platzprüfung, Db2 Text Search (ggf. `db2_iupgrade_extra_args: '-j "TEXT_SEARCH"'`).
