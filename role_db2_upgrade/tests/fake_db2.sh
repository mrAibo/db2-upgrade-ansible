#!/usr/bin/env bash
# Db2-Attrappe für tests/e2e_docker.sh: ein Skript, Verhalten je nach Aufrufname. Zustand in /fake.
# Prüft nur den Ablauf der Rolle, nicht echtes Db2-Verhalten.
S=/fake
ver() { cat $S/inst_ver; }
up() { [[ -e $S/running ]]; }
need_up() { up || { echo "SQL1032N  No start database manager command was issued."; exit 4; }; }
echo "$(basename "$0") $*" >> $S/calls
case "$(basename "$0")" in
  db2level) echo "Informational tokens are \"DB2 v$(ver).0.0\", \"s1\"" ;;
  db2start) up && { echo "SQL1026N  The database manager is already active."; exit 1; }
            touch $S/running; echo "SQL1063N  DB2START processing was successful." ;;
  db2stop)  need_up; rm $S/running; echo "SQL1064N  DB2STOP processing was successful." ;;
  db2set|db2look|db2exmig) ;;
  db2licm)
    case "$1" in
      -a) [[ -f $2 ]] || exit 1; cp "$2" $S/license ;;
      -l) echo 'License type:                     "Community"'
          grep -qs good $S/license && echo 'License type:                     "Virtual Processor Core"'; true ;;
    esac ;;
  db2ckupgrade) need_up; [[ "$*" == *-instOnly* && -e $S/fail_instcheck ]] && { echo "DBT5529N"; exit 1; }; true ;;
  db2iupgrade)
    up && { echo "DBI1205E instance active"; exit 1; }
    [[ -e $S/fail_iupgrade ]] && { rm $S/fail_iupgrade; echo "DBI1205E"; exit 1; }
    echo 12.1 > $S/inst_ver ;;
  db2ilist) [[ $(ver) == 11.5 ]] && echo db2inst1; true ;;
  db2_deinstall) rm -rf /opt/ibm/db2/V11.5 ;;
  db2)
    [[ $1 == -x ]] && shift
    case "$*" in
      "list db directory")
        for d in $(cat $S/dbs); do
          printf ' Database alias   = %s\n Database name    = %s\n Directory entry type  = Indirect\n' "$d" "$d"; done
        printf ' Database alias   = REMDB\n Database name    = REMDB\n Directory entry type  = Remote\n' ;;
      "get db cfg"*) # deutsche Meldungen, wenn die Rolle LC_ALL=C nicht setzt
        if [[ "$LC_ALL" == C ]]; then echo ' HADR database role                                      = STANDARD'
        else echo ' HADR-Datenbankrolle                                     = STANDARD'; fi ;;
      "connect to"*) need_up; echo "$3" > $S/conn
        [[ $(ver) == 12.1 && ! -e $S/upgraded_$3 ]] && { echo "SQL5035N  The database must be upgraded"; exit 4; }; true ;;
      *sysibmts*) echo "SQL0204N  \"SYSIBMTS.TSINDEXES\" is an undefined name."; exit 4 ;;
      *admintabinfo*) echo "          0           0           0           0" ;;
      *tbsp_used_pages*) echo "                 100" ;;
      *EXPLAIN_INSTANCE*) [[ $(cat $S/conn) == RMDB ]] && { echo "SQL0100W  No row was found"; exit 1; }; echo SYSTOOLS ;;
      "list applications") echo "SQL1611W  No data was returned"; exit 2 ;;
      deactivate*) need_up; echo SQL1496W; exit 2 ;;
      "backup db"*) need_up; f="$5/$3.0.db2inst1.DBPART000.20261222120000.001"; echo x > "$f"
        echo "Backup erfolgreich. Zeitmarke für dieses Backup-Image : 20261222120000" ;;
      "upgrade database"*) need_up; touch "$S/upgraded_$3" ;;
    esac ;;
esac
