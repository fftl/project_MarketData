#!/bin/bash
# MySQL 컨테이너가 처음(빈 볼륨으로) 시작될 때 한 번만 실행된다.
# 사용자 입력 쿼리를 실행할 읽기 전용 계정을 만들고 SELECT 권한만 준다.
set -e

mysql -uroot -p"${MYSQL_ROOT_PASSWORD}" <<-EOSQL
  CREATE USER IF NOT EXISTS '${MYSQL_READONLY_USER}'@'%' IDENTIFIED BY '${MYSQL_READONLY_PASSWORD}';
  GRANT SELECT ON \`${MYSQL_DATABASE}\`.* TO '${MYSQL_READONLY_USER}'@'%';
  FLUSH PRIVILEGES;
EOSQL
