# db2-upgrade-ansible

Ansible-Rolle für das In-Place-Upgrade von IBM Db2 11.5 auf 12.1 auf einem IBM Content Manager Host
(Single-Partition, ohne HADR) – inklusive Installation der 12.1-Binaries aus einem `.tar.gz` auf einem
bereits gemounteten Dateisystem und einem Bash-Wrapper (`db2_upgrade.sh`).

Details, Ablauf, Variablen und Rollback: [role_db2_upgrade/README.md](role_db2_upgrade/README.md)

> Vor dem Produktiveinsatz auf einem Testsystem prüfen. Keine Gewähr – siehe [LICENSE](LICENSE) (MIT).
