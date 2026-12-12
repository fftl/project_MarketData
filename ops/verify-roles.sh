#!/bin/bash
# 역할·권한이 설계(docs/db-setup.md 4장)대로 동작하는지 점검한다.
# 사용: 레포 루트에서  bash ops/verify-roles.sh
# 각 계정으로 비밀번호 인증(TCP) 접속해 허용/거부를 확인한다. 점검용 테이블은 끝나면 삭제한다.
set -uo pipefail
cd "$(dirname "$0")/.."
set -a; source .env; set +a
C=marketdata-pg
if ! docker ps --format '{{.Names}}' | grep -qx "$C"; then
  echo "컨테이너 $C 가 실행 중이 아닙니다. docker compose up -d 후 다시 실행하세요."; exit 1
fi
pass=0; fail=0

run() {  # run <user> <password> <sql>
  docker exec -e PGPASSWORD="$2" "$C" psql -h 127.0.0.1 -U "$1" -d marketdata -v ON_ERROR_STOP=1 -tAc "$3" 2>&1
}
check() {  # check <설명> <expect: ok|deny|timeout> <user> <password> <sql>
  out=$(run "$3" "$4" "$5"); rc=$?
  case "$2" in
    ok)      [ $rc -eq 0 ] && r=PASS || r=FAIL ;;
    deny)    echo "$out" | grep -qE "permission denied|CONNECT privilege" && r=PASS || r=FAIL ;;
    timeout) echo "$out" | grep -q "statement timeout" && r=PASS || r=FAIL ;;
  esac
  [ $r = PASS ] && pass=$((pass+1)) || fail=$((fail+1))
  printf '%s | %s\n       └ %s\n' "$r" "$1" "$(echo "$out" | head -1 | cut -c1-80)"
}

O="$MD_OWNER_PASSWORD"; L="$MD_LOADER_PASSWORD"; R="$MD_READER_PASSWORD"
run md_owner "$O" "drop table if exists core.verify_t, staging.verify_s" >/dev/null

check "owner: core·staging 테이블 생성"        ok      md_owner  "$O" "create table core.verify_t(id int primary key); create table staging.verify_s(id int)"
check "loader: core INSERT"                    ok      md_loader "$L" "insert into core.verify_t values (1)"
check "loader: staging TRUNCATE"               ok      md_loader "$L" "truncate staging.verify_s"
check "loader: CREATE TABLE 거부"              deny    md_loader "$L" "create table core.verify_x(id int)"
check "reader: core SELECT (기본 권한 적용)"   ok      md_reader "$R" "select count(*) from core.verify_t"
check "reader: staging SELECT 거부"            deny    md_reader "$R" "select * from staging.verify_s"
check "reader: INSERT 거부"                    deny    md_reader "$R" "insert into core.verify_t values (2)"
check "reader: public 스키마 CREATE 거부"      deny    md_reader "$R" "create table public.verify_x(id int)"
check "reader: 30초 초과 쿼리 취소"            timeout md_reader "$R" "select pg_sleep(31)"
check "owner: pg_stat_statements 조회"         ok      md_owner  "$O" "select count(*) from pg_stat_statements"

run md_owner "$O" "drop table core.verify_t, staging.verify_s" >/dev/null
echo "---"
echo "결과: PASS $pass / FAIL $fail"
docker exec "$C" psql -U postgres -d marketdata -tAc "select version()" | cut -d, -f1
docker exec "$C" psql -U postgres -d marketdata -tAc "select string_agg(name||'='||current_setting(name), ', ') from unnest(array['shared_buffers','work_mem','max_connections','data_checksums']) name"
