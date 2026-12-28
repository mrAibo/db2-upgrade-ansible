# Changelog

## 2026-12-28

### Neu
- `db2_fixpack_archive`: Basis-Image installieren und danach das Universal Fix Pack per `installFixPack` einspielen.
- `00_install` bricht ab, wenn trotz gesetztem Fix Pack die Kopie noch auf GA steht.

## 2026-12-23

### Neu
- Neben `server_dec`-Images funktionieren auch Universal Fix Packs und Special Builds.
- `06_cleanup` bricht ab, solange WebSphere oder systemd auf die alte Kopie verweisen (`db2_old_path_check`).
- `db2_systemd_service`: Db2 wird über seine systemd-Unit gestoppt und am Ende wieder darüber gestartet.

### Behoben
- README: Rollback einer DB mit Log-Archivierung braucht `without rolling forward`.
- Precheck auf deutschsprachigen Instanzen: Db2 antwortet auch mit `LC_ALL=C` deutsch. HADR-Rolle kommt jetzt per SQL, das DB-Verzeichnis wird sprachunabhängig gelesen.

### Geändert
- `db2_databases` ist optional; leer = alle lokalen DBs der Instanz.
- Wrapper bevorzugt `inventory/hosts.local.ini` (in `.gitignore`).
- Beispiel-Inventory stoppt Applikationen über `systemctl`.

## 2026-12-22

### Behoben
- Precheck führt jetzt auch die Instanz-Checks von 12.1 aus (`db2ckupgrade -instOnly`); bisher wären sie erst in der Downtime aufgefallen.
- Wiederanlauf nach fehlgeschlagenem `db2iupgrade`: der Precheck scheiterte an der gestoppten Instanz (SQL1032N).
- Wrapper: `-l db2_servers` oder `-l all` lief gegen alle Hosts.
- `ansible-playbook` ohne Wrapper fand die Rolle nicht (`roles_path` fehlte).
- Abgebrochene Db2-Installation galt beim nächsten Lauf als installiert.
- Auswertung von Db2-Meldungen hing von der Sprache der Instanz ab.
- Fehler bei der Text-Search-Erkennung galten als "nicht gefunden".
- `06_cleanup`: Meldung SQL0100W konnte als Explain-Schema gelesen werden.
- README: Rollback über Backup beschrieb `db2 drop database` und `db2idrop` nicht.
- Beispiel-Inventory: WebSphere wieder über `su - wasadmin` (Login-Umgebung).

### Geändert
- Lizenz wird im Precheck eingespielt und geprüft, nicht mehr nach dem Upgrade.
- Precheck bricht ab, wenn eine lokale DB in `db2_databases` fehlt.
- Offline-Backup läuft im Admin-Modus der Instanz.
- `03_upgrade_instance` verlangt ein Backup je DB oder `db2_snapshot_cmd`.
- SSH-Keepalive im Inventory.

### Neu
- `tests/e2e_docker.sh`: ganze Rolle gegen eine Db2-Attrappe.
