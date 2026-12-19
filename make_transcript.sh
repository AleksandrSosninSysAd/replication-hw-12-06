#!/bin/bash
M="docker exec mysql_master mysql -uroot -prootpassword"
S="docker exec mysql_slave mysql -uroot -prootpassword"
{
echo "===== 1. docker ps ====="
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
echo; echo "===== 2. configs ====="
cd ~/replication-hw/mysql-master-slave
for f in master.cnf slave.cnf master.sql slave.sql Dockerfile_master Dockerfile_slave; do echo "--- $f ---"; cat "$f"; echo; done
echo "===== 3. replica status ====="
$S -e "SHOW REPLICA STATUS\G" 2>/dev/null | grep -E "Source_Host|Replica_IO_Running|Replica_SQL_Running|Last_IO_Error|Replica_SQL_Running_State"
echo; echo "===== 4. master status & modes ====="
$M -e "SHOW MASTER STATUS\G" 2>/dev/null
$M -e "SHOW VARIABLES WHERE Variable_name IN ('server_id','log_bin','binlog_format');" 2>/dev/null
echo; echo "===== 5. slave modes ====="
$S -e "SHOW VARIABLES WHERE Variable_name IN ('server_id','read_only','super_read_only');" 2>/dev/null
echo; echo "===== 6. write on master ====="
$M -e "USE test_db; INSERT INTO test_table VALUES (4,'Transcript Write'); SELECT * FROM test_table;" 2>/dev/null
echo; echo "===== 7. read on slave ====="
$S -e "SHOW DATABASES; USE test_db; SHOW TABLES; SELECT * FROM test_table;" 2>/dev/null
echo; echo "===== 8. read-only proof (expect ERROR 1290) ====="
$S -e "USE test_db; INSERT INTO test_table VALUES (99,'Should Fail');" 2>&1 | grep -v "Warning"
} > ~/replication-hw-12-06/transcript.txt
echo saved; wc -l ~/replication-hw-12-06/transcript.txt
