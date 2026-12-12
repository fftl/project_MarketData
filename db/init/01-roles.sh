#!/bin/bash
# 최초 기동(빈 볼륨) 때 한 번만 실행된다.
# 역할·스키마·권한을 만든다. 설계 근거는 docs/db-setup.md 참고.
set -euo pipefail

psql -v ON_ERROR_STOP=1 \
     -v owner_pw="$MD_OWNER_PASSWORD" \
     -v loader_pw="$MD_LOADER_PASSWORD" \
     -v reader_pw="$MD_READER_PASSWORD" \
     --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'EOSQL'

-- 1) 권한 묶음(그룹 역할): 로그인 불가, 권한만 가진다
CREATE ROLE role_read  NOLOGIN;
CREATE ROLE role_write NOLOGIN;

-- 2) 로그인 계정 3종
CREATE ROLE md_owner  LOGIN PASSWORD :'owner_pw';                 -- 관리자: 스키마·테이블 소유, DDL
CREATE ROLE md_loader LOGIN PASSWORD :'loader_pw' IN ROLE role_write, role_read;  -- 적재: 데이터 쓰기
CREATE ROLE md_reader LOGIN PASSWORD :'reader_pw' IN ROLE role_read;              -- 조회 전용

-- 조회 계정은 긴 쿼리로 DB를 붙잡지 못하게 제한
ALTER ROLE md_reader SET statement_timeout = '30s';

-- 3) DB 소유권과 접속 권한
ALTER DATABASE marketdata OWNER TO md_owner;
REVOKE ALL ON DATABASE marketdata FROM PUBLIC;
GRANT CONNECT ON DATABASE marketdata TO role_read, role_write;

-- 4) 스키마: staging(원본 그대로) / core(운영 테이블)
REVOKE ALL ON SCHEMA public FROM PUBLIC;
CREATE SCHEMA staging AUTHORIZATION md_owner;
CREATE SCHEMA core    AUTHORIZATION md_owner;

GRANT USAGE ON SCHEMA staging, core TO role_read, role_write;

-- 5) 앞으로 md_owner가 만드는 테이블·시퀀스에 자동으로 붙을 권한
ALTER DEFAULT PRIVILEGES FOR ROLE md_owner IN SCHEMA core
  GRANT SELECT ON TABLES TO role_read;
ALTER DEFAULT PRIVILEGES FOR ROLE md_owner IN SCHEMA staging, core
  GRANT SELECT, INSERT, UPDATE, DELETE, TRUNCATE ON TABLES TO role_write;
ALTER DEFAULT PRIVILEGES FOR ROLE md_owner IN SCHEMA staging, core
  GRANT USAGE, SELECT ON SEQUENCES TO role_write;

-- 6) 쿼리 통계 수집 (4·6단계 튜닝·모니터링에서 사용)
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
GRANT pg_read_all_stats TO md_owner;
EOSQL
