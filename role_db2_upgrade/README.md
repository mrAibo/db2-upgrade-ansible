# role_db2_upgrade

In-Place-Upgrade einer Db2-Instanz von 11.5 auf 12.1 (Single-Partition, ohne HADR).

## Ablauf

| Datei | Was passiert | Downtime |
|---|---|---|
| `00_install` (immer) | Nur wenn `db2_new_path/instance/db2iupgrade` fehlt: Mount + Archiv prüfen, Platz prüfen, entpacken, optional `db2prereqcheck -i` (`db2_prereqcheck: true` bzw. Wrapper `-p`), `db2_install`, optional `installFixPack` (`db2_fixpack_archive`), aufräumen | nein |
| `01_precheck` (immer) | 12.1-Binaries vorhanden, Version via `db2level`, lokale DBs ermitteln (bzw. `db2_databases` auf Vollständigkeit prüfen); solange die Instanz noch auf 11.5 ist: Lizenz in die neue Kopie einspielen und prüfen (bricht ab bei nur Trial/Community/Developer), Instanz starten falls gestoppt, HADR-Rolle = STANDARD, Text Search erkennen, keine Pending-Zustände (reorg/load/set integrity, Tablespaces, Indoubt-Transaktionen), Platz für Backups (wenn `02_prepare` läuft), `db2ckupgrade -instOnly` und je DB | nein |
| `02_prepare` | `db2look`/cfg/`db2set`/`db2licm -l`/Node- und DCS-Directory/Crontab sichern, Apps stoppen, noch verbundene Applikationen anzeigen (`applications_before_stop.txt`), DBs deaktivieren, `db2stop force` (SQL1032N toleriert), `db2start admin mode restricted access` (keine App-Reconnects), Offline-Backup je DB | **ja, ab hier** |
| `03_upgrade_instance` | Backup je DB oder Snapshot-Hook vorhanden, `db2stop force`, Snapshot-Hook, `db2iupgrade -u <fenced> <inst>` (Ausgabe in `db2_work_dir/db2iupgrade.out`) | ja |
| `04_upgrade_databases` | `db2start`, `UPGRADE DATABASE … REBINDALL` nur für DBs mit SQL5035N | ja |
| `05_post` | Version + Connect prüfen, optional `reorgchk`, Apps starten | endet |
| `06_cleanup` (optional) | Nur explizit, nach Stabilisierung: Explain-Tabellen migrieren (`db2exmig`), abbrechen, wenn WebSphere-Konfiguration oder systemd-Units noch auf `db2_old_path` verweisen (`db2_old_path_check`), alte Kopie entfernen (`db2_deinstall -a`), wenn `db2ilist` dort keine Instanz mehr zeigt | nein |

`db2prereqcheck` läuft nur, wenn 00 wirklich installiert (nur dann wird das Image entpackt).

Idempotent: Sind die 12.1-Binaries schon installiert, macht 00 nichts. Ist die Instanz schon auf 12.1, werden 02/03 übersprungen;
04 upgradet nur DBs, die noch SQL5035N liefern.
Bricht der Lauf ab: Ursache beheben und `upgrade` erneut starten (01 startet eine gestoppte Instanz selbst).

Schlägt `db2iupgrade` erst nach seinem internen `db2ckupgrade` fehl, können DBs im Zustand *upgrade pending* sein und
keine Verbindungen annehmen. Dann als Instanz-Owner `<db2_new_path>/bin/db2ckupgrade` mit `-resetUpgradePending` ausführen.

## Voraussetzungen

- Das Update-Dateisystem ist unter `db2_media_mount` bereits gemountet (fstab/autofs/manuell – die Rolle mountet nichts).
- `db2_media_archive` (`.tar.gz`, Server-Image oder Universal Fix Pack bzw. Special Build) ist für root lesbar – Achtung bei NFS mit `root_squash`.
- Zwei Archive (GA-Basis-Image + Universal Fix Pack): Basis in `db2_media_archive`, Fix Pack in `db2_fixpack_archive`;
  der Platzbedarf zum Entpacken verdoppelt sich. Danach prüft `db2ls`, dass die Kopie nicht mehr auf GA steht.
  Entfällt, wenn Db2 12.1 schon unter `db2_new_path` installiert ist.
- Genug Platz in `db2_work_dir` für Entpacken und Offline-Backups sowie für `db2_new_path` (wird in 00/01 geprüft).
- SSH-User ohne root: Paket `acl` auf dem Host (Ansible wechselt per `become` zum Instanz-Owner).
- Lange Läufe (Backup, `UPGRADE DATABASE`) auf dem Control Node in `tmux`/`screen` starten.
- Freigabe von IBM, dass Content Manager 8.7 Db2 12.1 unterstützt.

## Aufruf

Trockenlauf = `00_install` + `01_precheck`. `00_install` installiert dabei die 12.1-Binaries (keine Downtime);
das ist nötig, weil `db2ckupgrade` aus 12.1 kommt.

```bash
# 1. Trockenlauf: nur Precheck, keine Downtime
# aus role_db2_upgrade/: ansible.cfg setzt inventory/hosts.ini als Standard-Inventory
ansible-playbook db2_upgrade.yml -l cmtest01 -e '{"db2_upgrade_steps": []}'

# 2. Upgrade
ansible-playbook db2_upgrade.yml -l cmtest01
```

## Vor der Migration konfigurieren

Fertige Vorlagen mit allen Stellen, die angepasst werden müssen (markiert mit `# ANPASSEN`):

- [`inventory/hosts.ini`](inventory/hosts.ini) – das Standard-Inventory der Rolle (Wrapper und `ansible.cfg` nutzen es ohne `-i`):
  gemeinsame Werte (Update-Dateisystem, Archiv, Lizenz, Arbeitsverzeichnis, Instanz) in `[db2_servers:vars]`,
  hostspezifische Werte (Stop/Start der Applikationen, optional DBs) in der Host-Zeile (Test `cmtest01`, Produktion `cmprod01`).
  Listen müssen in der Host-Zeile stehen: in `[…:vars]` liest INI jeden Wert als String.

### Platzhalter, die gesetzt werden müssen

| Variable | Platzhalter in `defaults/main.yml` | Was eintragen |
|---|---|---|
| `db2_media_mount` | `/mnt/db2media` | Mountpoint des Dateisystems mit dem Update |
| `db2_media_archive` | `<mount>/v12.1_linuxx64_server_dec.tar.gz` | **Exakter** Pfad und Dateiname des 12.1-Archivs (Patch) |
| `db2_fixpack_archive` | `""` | Optional: Universal Fix Pack, wenn `db2_media_archive` das Basis-Image ist |
| `db2_databases` | `[]` | Optional: leer = alle lokalen DBs der Instanz werden automatisch ermittelt |
| `db2_work_dir` | `/db2backup/upgrade_12_1` | Lokales FS mit Platz für alle Offline-Backups + ca. 6 GB zum Entpacken |
| `db2_license_file` | `""` | **Pflicht**: Pfad zur 12.1-Lizenzdatei – ohne sie läuft 12.1 als Community Edition (4 Kerne) bzw. Trial |
| `db2_app_stop_cmds` / `db2_app_start_cmds` | `[]` | Stop/Start von CM Library Server, Resource Manager, WebSphere |
| `db2_systemd_service` | `""` | systemd-Unit, die die Instanz startet; die Rolle stoppt Db2 darüber und startet es am Ende wieder so. Pflicht, wenn es eine solche Unit gibt |
| `db2_instance` / `db2_fenced_user` | `db2inst1` / `db2fenc1` | Nur ändern, wenn abweichend |
| `db2_iupgrade_extra_args` | `""` | `-j "TEXT_SEARCH"`, falls Db2 Text Search genutzt wird (01 meldet es) |
| `db2_snapshot_cmd` | `""` | Optional: Storage-Snapshot als Rollback-Punkt |
| `db2_old_path` | `/opt/ibm/db2/V11.5` | Optional: alte Kopie, die `06_cleanup` entfernt |

### Checkliste

1. Update-Dateisystem auf dem Host mounten: `mountpoint <db2_media_mount>` muss „is a mountpoint“ melden.
2. Archiv als root lesbar: `sudo test -r <db2_media_archive> && echo ok` (bei NFS `root_squash` beachten).
3. IBM-Freigabe: Content Manager 8.7 (euer Fix Pack) mit Db2 12.1.
4. `inventory/hosts.ini` nach `inventory/hosts.local.ini` kopieren (nicht im Git, vom Wrapper bevorzugt) und alle `ANPASSEN`-Zeilen prüfen.
5. Lizenzdatei für 12.1 bereitlegen und `db2_license_file` setzen.
6. Trockenlauf: `./db2_upgrade.sh -l <host> precheck` – installiert die Binaries, spielt die Lizenz in die neue Kopie ein, prüft Platz, HADR, Text Search, `db2ckupgrade`.
7. Wartungsfenster abstimmen, Applikationsbetreuer informieren, dann `./db2_upgrade.sh -l <host> upgrade`.

## Wrapper

`db2_upgrade.sh` (neben `db2_upgrade.yml`) ruft das Playbook immer für genau einen Host auf und schreibt ein Log je Lauf.

```bash
./db2_upgrade.sh -l HOST [-i INVENTORY] [-y] [-p] <befehl> [-- weitere ansible-playbook-Argumente]

./db2_upgrade.sh -l db2prod01 precheck                      # 00 + 01, keine Downtime
./db2_upgrade.sh -l db2prod01 -p precheck                   # dito, mit db2prereqcheck vor db2_install
./db2_upgrade.sh -l db2prod01 upgrade                       # 02..05, fragt nach dem Hostnamen
./db2_upgrade.sh -l db2prod01 resume 04_upgrade_databases   # ab Schritt 04 weiter
./db2_upgrade.sh -l db2prod01 -y steps 05_post -- -vv       # genau diese Schritte, ohne Rückfrage
./db2_upgrade.sh -l db2prod01 cleanup                       # 06_cleanup, erst nach Stabilisierung
```

- `-l` ist Pflicht und muss genau ein Host sein; Muster, Gruppennamen und `all` werden abgelehnt (per `--list-hosts` geprüft).
- `-i`: Standard `$DB2_UPGRADE_INVENTORY`, sonst `inventory/hosts.local.ini`, sonst `inventory/hosts.ini` neben dem Skript.
- `-p` setzt `db2_prereqcheck: true`; `cleanup` ist nur über `cleanup` oder `steps 06_cleanup` erreichbar, nie über `upgrade`/`resume`.
- Vor `upgrade`/`resume`/`steps`/`cleanup` muss der Hostname eingetippt werden; `-y` überspringt das.
- Logs: `${DB2_UPGRADE_LOG_DIR:-<Skriptverzeichnis>/logs}/db2_upgrade_<host>_<befehl>_<Zeitstempel>.log`.
- Exit-Code = Exit-Code von `ansible-playbook`; ungültige Aufrufe enden mit 2.

## Tests

- `bash role_db2_upgrade/tests/test_db2_upgrade_sh.sh` – Wrapper (Stub statt Ansible).
- `tests/e2e_docker.sh` – ganze Rolle gegen eine Db2-Attrappe, inkl. Fehler und Wiederanlauf. Aus dem Repo-Verzeichnis:
  `docker run --rm --tmpfs /mnt/db2media -v "$PWD":/src:ro python:3.12-slim bash /src/role_db2_upgrade/tests/e2e_docker.sh`
  Prüft den Ablauf, nicht echtes Db2 – ein Lauf auf einem Testsystem bleibt nötig.

## Externe Backup-Software (Log-Archivierung über `VENDOR:`/TSM)

- Backup-Jobs für das Wartungsfenster aussetzen; ein laufender Job kann Offline-Backup und Upgrade blockieren.
- Vorab klären, ob der installierte Agent Db2 12.1 unterstützt. Scheitert die Archivierung, läuft das aktive Log-Verzeichnis voll.
- Nach dem Upgrade: `db2 archive log for db <DB>` testen und ein neues Voll-Backup erstellen.

## Rollback (manuell, bewusst nicht automatisiert)

Ein Downgrade von 12.1 auf 11.5 gibt es nicht.

1. **Snapshot** (schnell): Instanz stoppen, NetApp-Snapshot von Daten- und Log-Volumes zurückspielen,
   Instanz mit den 11.5-Binaries neu anlegen bzw. `sqllib` aus dem Snapshot nutzen.
2. **Backup** ([IBM: Reversing Db2 server upgrade](https://www.ibm.com/docs/en/db2/12.1.x?topic=servers-reversing-db2-server-upgrade)):
   - Backup-Images in `db2_work_dir` prüfen (`db2ckbkp <image>`), **bevor** etwas gelöscht wird.
   - Unter 12.1: `db2 drop database <DB>` je DB, dann als root `<db2_new_path>/instance/db2idrop <inst>`.
   - Instanz mit `db2icrt` aus 11.5 neu anlegen, dbm cfg und `db2set` aus `db2_work_dir/config` wiederherstellen.
   - `db2 restore db <DB> from <db2_work_dir> taken at <Timestamp> without rolling forward`
     (ohne den Zusatz bleibt eine DB mit Log-Archivierung im Zustand *rollforward pending*); die Timestamps gibt `02_prepare` aus.

## Nicht abgedeckt

HADR, pureScale, DPF/mehrere Partitionen, Mounten des Update-Dateisystems.
Db2 Text Search wird erkannt; dann muss `db2_iupgrade_extra_args: '-j "TEXT_SEARCH"'` gesetzt werden (sonst bricht 01 ab).
Globale Registry-Variablen (`db2set -g`) übernimmt `db2iupgrade` nicht; vorherige Werte stehen in `db2_work_dir/config/db2set.txt`.
