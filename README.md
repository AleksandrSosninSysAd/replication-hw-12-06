# Домашнее задание «Репликация и масштабирование. Часть 1»
Автор: Соснин Александр
Среда: Ubuntu 24.04 (VirtualBox), Docker 29.1.3, MySQL 8.0 в контейнерах mysql_master / mysql_slave.
Конфиги в корне: master.cnf, slave.cnf, master.sql, slave.sql, Dockerfile_master, Dockerfile_slave.
Доказательства: реальный транскрипт команд и выводов (transcript.txt, встроен ниже).

## Задание 1. Различия master-slave и master-master
Master-slave: один ведущий (master) принимает все записи (INSERT/UPDATE/DELETE) и пишет их в binary log; ведомые (slave) копируют binlog в relay log и применяют к своим данным, обслуживая чтение (SELECT). Поток односторонний master->slave. Масштабирует чтение, не запись; отказ master останавливает запись до failover. Эффективна при преобладании чтения.
Master-master: каждый узел одновременно master и slave для другого; запись принимается на любом узле, изменения расходятся в обе стороны. Выше отказоустойчивость (запись продолжается при отказе одного узла), но выше сложность и риск конфликтов при одновременной записи одной строки; обычно разводят диапазоны ID через auto_increment_increment/auto_increment_offset.
Ключевые различия: направление (одно- vs двустороннее), число точек записи (одна vs любой узел), сложность и риск конфликтов (выше у master-master).
Синхронная vs асинхронная: синхронная - запись завершается после подтверждения всех реплик (согласованность ценой задержки); асинхронная - master подтверждает сразу, реплики догоняют фоном (быстро, возможна временная рассинхронизация). Здесь репликация асинхронная.
Важно: репликация не является резервным копированием - случайный DELETE на master уедет на все реплики.

## Задание 2. Конфигурация master-slave (MySQL, Docker)
Схема: два контейнера в docker-сети replication. Мастер: server-id=1, log-bin=mysql-bin, binlog_format=ROW; пользователь repl с GRANT REPLICATION SLAVE. Слейв: server-id=2, read-only=1; CHANGE REPLICATION SOURCE TO SOURCE_HOST=mysql_master, SOURCE_USER=repl, SOURCE_SSL=1; START REPLICA.
Порты: мастер 3308->3306 (нативный MySQL на ВМ занимает 3306), слейв 3307->3306; внутри сети узлы общаются по 3306.
Команды: docker build -t mysql_master -f Dockerfile_master . ; docker build -t mysql_slave -f Dockerfile_slave . ; docker network create replication ; docker run --name mysql_master --net replication -p 3308:3306 -d mysql_master ; docker run --name mysql_slave --net replication -p 3307:3306 -d mysql_slave ; docker update --restart unless-stopped mysql_master mysql_slave.
Нюансы: (1) SOURCE_SSL=1 обязателен, иначе caching_sha2_password отклоняет незашифрованное подключение; образ mysql:8.0 сам генерирует сертификаты. (2) read_only=ON не останавливает SUPER/CONNECTION_ADMIN (root мог писать); super_read_only=ON останавливает всех кроме потока репликации (ERROR 1290). (3) без --restart контейнеры не поднимаются после перезагрузки ВМ; исправлено docker update --restart unless-stopped.

### Доказательства работы (транскрипт)
```
===== 1. docker ps =====
NAMES           STATUS                    PORTS
mysql_slave     Up About a minute         33060/tcp, 0.0.0.0:3307->3306/tcp, [::]:3307->3306/tcp
mysql_master    Up About a minute         33060/tcp, 0.0.0.0:3308->3306/tcp, [::]:3308->3306/tcp
gitlab-runner   Up 11 minutes             
gitlab          Up 11 minutes (healthy)   0.0.0.0:2222->22/tcp, [::]:2222->22/tcp, 0.0.0.0:8989->80/tcp, [::]:8989->80/tcp, 0.0.0.0:9443->443/tcp, [::]:9443->443/tcp

===== 2. configs =====
--- master.cnf ---
[mysqld]
server-id=1
log-bin=mysql-bin
binlog_format=ROW

--- slave.cnf ---
[mysqld]
server-id=2
read-only=1


--- master.sql ---
CREATE USER 'repl'@'%' IDENTIFIED BY 'slavepass';
GRANT REPLICATION SLAVE ON *.* TO 'repl'@'%';
FLUSH PRIVILEGES;


--- slave.sql ---
CHANGE REPLICATION SOURCE TO
  SOURCE_HOST='mysql_master',
  SOURCE_USER='repl',
  SOURCE_PASSWORD='slavepass',
  SOURCE_SSL=1;
START REPLICA;

--- Dockerfile_master ---
FROM mysql:8.0
COPY ./master.cnf /etc/mysql/conf.d/my.cnf
COPY ./master.sql /docker-entrypoint-initdb.d/start.sql
ENV MYSQL_ROOT_PASSWORD=rootpassword
CMD ["mysqld"]


--- Dockerfile_slave ---
FROM mysql:8.0
COPY ./slave.cnf /etc/mysql/conf.d/my.cnf
COPY ./slave.sql /docker-entrypoint-initdb.d/start.sql
ENV MYSQL_ROOT_PASSWORD=rootpassword
CMD ["mysqld"]

===== 3. replica status =====
                  Source_Host: mysql_master
           Replica_IO_Running: Yes
          Replica_SQL_Running: Yes
                Last_IO_Error: 
    Replica_SQL_Running_State: Replica has read all relay log; waiting for more updates
      Last_IO_Error_Timestamp: 

===== 4. master status & modes =====
*************************** 1. row ***************************
             File: mysql-bin.000004
         Position: 157
     Binlog_Do_DB: 
 Binlog_Ignore_DB: 
Executed_Gtid_Set: 
Variable_name	Value
binlog_format	ROW
log_bin	ON
server_id	1

===== 5. slave modes =====
Variable_name	Value
read_only	ON
server_id	2
super_read_only	ON

===== 6. write on master =====
id	name
1	Master Record
4	Transcript Write

===== 7. read on slave =====
Database
information_schema
mysql
performance_schema
sys
test_db
Tables_in_test_db
test_table
id	name
1	Master Record
4	Transcript Write

===== 8. read-only proof (expect ERROR 1290) =====
ERROR 1290 (HY000) at line 1: The MySQL server is running with the --super-read-only option so it cannot execute this statement
```

## Выводы
Master-slave настроена и проверена: Replica_IO_Running=Yes, Replica_SQL_Running=Yes, ошибок нет. Мастер: server_id=1, log_bin=ON, binlog_format=ROW, binlog mysql-bin.000004. Слейв: server_id=2, read_only=ON, super_read_only=ON; записи с мастера (строки 1, 4) появляются на слейве автоматически; прямая запись на слейв отклоняется ERROR 1290. Репликация асинхронная, построчная (ROW).

## Задание 3* (дополнительное)
Master-master в этой сдаче не выполняется (optional, на зачёт не влияет).


## Скриншоты (дополнение к транскрипту)
![docker ps](img/1-docker-ps.png)
![replica status](img/2-replica-status.png)
![master status](img/3-master-status.png)
![read-only proof](img/4-read-only.png)
