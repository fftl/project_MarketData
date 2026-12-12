# 1단계 · DB 구축 기록

## 1. 서버 자원 확인 (2026-12-13, fftl-arm)

PostgreSQL 설정을 정하기 전에, 같은 서버에서 돌고 있는 다른 파이프라인이 쓰는 자원을 먼저 확인했다.

| 항목 | 값 | 확인 명령 |
|---|---|---|
| CPU | 4코어 (ARM64, OCI A1.Flex) | `nproc` |
| 메모리 | 전체 23Gi, 사용 6.1Gi, 가용 17Gi | `free -h` |
| 디스크 | 145G 중 25G 사용, 여유 120G | `df -h /` |
| 기존 컨테이너 메모리 | Kafka 1.45GiB(상한 2GiB), Airflow 3종 약 1.9GiB, Airflow 메타DB(postgres:16) 52MiB | `docker stats --no-stream` |
| 포트 5432·5433·3000·9090 | 호스트에서 사용 중인 프로세스 없음 | `ss -tlnp` |

→ 다른 파이프라인에 영향을 주지 않도록 컨테이너 메모리 상한을 **4GB**로 두고, 그 안에서 설정값을 정했다.

## 2. 구성

| 항목 | 값 | 이유 |
|---|---|---|
| 이미지 | `postgres:18` | 커뮤니티 지원 기간이 2030-11까지로 현재 지원 버전 중 가장 길다 |
| 데이터 볼륨 | `pgdata:/var/lib/postgresql` | 18 이미지부터 데이터 경로가 `/var/lib/postgresql/18/docker`로 바뀌어 상위 경로를 마운트한다 |
| 포트 | `127.0.0.1:5433` | 외부에 DB 포트를 열지 않는다. 노트북에서는 SSH 터널로 접속한다. 같은 서버의 다른 PostgreSQL(Airflow 메타DB)과 혼동하지 않도록 5433을 쓴다 |
| 초기화 옵션 | UTF8, `C.UTF-8`, `--data-checksums` | 한글 데이터 저장. 체크섬은 디스크 손상을 감지한다 (5단계 복구 실습에서 의미가 있다) |
| 재시작 정책 | `unless-stopped` | 서버 재부팅 후 자동으로 다시 뜬다 |

## 3. 주요 설정값과 근거

| 설정 | 값 | 기본값 | 근거 |
|---|---|---|---|
| `shared_buffers` | 1GB | 128MB | 컨테이너 메모리(4GB)의 약 25%. 일반적인 시작값으로 많이 쓰이는 비율 |
| `effective_cache_size` | 3GB | 4GB | 플래너에게 "OS 캐시까지 포함해 이 정도 메모리를 쓸 수 있다"고 알려 주는 추정값. 메모리를 실제로 잡지는 않는다. 컨테이너 상한에 맞춰 낮췄다 |
| `work_mem` | 16MB | 4MB | 정렬·해시 작업 하나가 쓰는 메모리. 집계 쿼리 실험을 고려해 올리되, 연결 수 × 작업 수만큼 곱해질 수 있어 크게 잡지 않았다 |
| `maintenance_work_mem` | 256MB | 64MB | 인덱스 생성·VACUUM 속도. 4단계에서 인덱스를 여러 번 만들고 지운다 |
| `max_connections` | 50 | 100 | 개인 프로젝트라 동시 접속이 적다. 연결마다 메모리를 쓰므로 줄였다 |
| `shared_preload_libraries` | `pg_stat_statements` | 없음 | 쿼리별 실행 횟수·시간 수집. 4단계(튜닝)와 6단계(슬로우 쿼리 모니터링)의 근거 데이터 |
| `track_io_timing` | on | off | `EXPLAIN (ANALYZE, BUFFERS)`에서 디스크 읽기 시간을 보기 위해 |
| `log_min_duration_statement` | 1000ms | 끔 | 1초 이상 걸린 쿼리를 로그에 남긴다 |
| `shm_size`(Docker) | 256MB | 64MB | 병렬 쿼리가 공유 메모리를 쓰는데 Docker 기본값이 작아 오류가 날 수 있다 |

설정값은 출발점이다. 4단계에서 실제 쿼리로 측정한 뒤 바꾸면 이 표에 변경 이력을 추가한다.

## 4. 역할·권한 설계

### 구조

권한을 계정에 직접 주지 않고 **그룹 역할**(`role_read`, `role_write`)에 준 뒤, 로그인 계정을 그룹에 넣는다. 계정이 늘어나도 그룹에 넣기만 하면 같은 권한을 받는다.

```
role_read  (NOLOGIN) ── core SELECT
role_write (NOLOGIN) ── staging·core SELECT/INSERT/UPDATE/DELETE/TRUNCATE

md_owner  (LOGIN)  : DB·스키마·테이블 소유자. DDL 담당
md_loader (LOGIN)  : role_write + role_read 소속. 적재 스크립트·Airflow가 사용
md_reader (LOGIN)  : role_read 소속. 조회·리포트·Grafana가 사용
postgres  (슈퍼유저): 초기화와 비상용. 평소에는 쓰지 않는다
```

### 권한 표

| 작업 | md_owner | md_loader | md_reader |
|---|---|---|---|
| 테이블 생성·변경(DDL) | ✅ | ❌ | ❌ |
| `core` 조회 | ✅ | ✅ | ✅ |
| `core` 쓰기 | ✅ | ✅ | ❌ |
| `staging` 조회·쓰기·TRUNCATE | ✅ | ✅ | ❌ |
| `public` 스키마에 객체 생성 | ❌ | ❌ | ❌ |
| 쿼리 실행시간 제한 | 없음 | 없음 | 30초 (`statement_timeout`) |
| `pg_stat_statements` 전체 조회 | ✅ (`pg_read_all_stats`) | ❌ | ❌ |

### 설계 포인트

- **스키마 분리**: `staging`은 원본을 그대로 넣는 곳, `core`는 정제된 운영 테이블. 조회 계정은 `core`만 본다.
- **기본 권한(`ALTER DEFAULT PRIVILEGES`)**: md_owner가 나중에 만드는 테이블에도 위 권한이 자동으로 붙는다. 테이블을 만들 때마다 GRANT를 잊는 실수를 막는다.
- **PUBLIC 권한 회수**: 새로 만든 역할이 기본으로 DB에 접속하거나 `public` 스키마에 객체를 만들 수 없게 했다.
- **조회 계정 타임아웃**: 무거운 쿼리가 DB를 오래 붙잡지 못하게 30초로 제한했다.

## 5. 검증 결과

점검 스크립트 `ops/verify-roles.sh`로 확인한다. 각 계정으로 **비밀번호 인증(TCP) 접속**을 해서 허용·거부를 판정하고, 점검용 테이블은 끝나면 지운다.

```bash
bash ops/verify-roles.sh   # 레포 루트에서 실행. 마지막 줄에 PASS/FAIL 개수
```

### 로컬 테스트 환경 (2026-12-13, PostgreSQL 18.7, x86_64) — PASS 10 / FAIL 0

| 확인 항목 | 기대 | 결과 |
|---|---|---|
| md_owner가 `core`·`staging`에 테이블 생성 | 성공 | 성공 |
| md_loader가 `core`에 INSERT, `staging` TRUNCATE | 성공 | 성공 |
| md_loader가 CREATE TABLE | 거부 | `permission denied for schema core` |
| md_reader가 `core` 조회 | 성공 | 성공 (owner가 만든 테이블에 기본 권한 자동 적용 확인) |
| md_reader가 `staging` 조회 | 거부 | `permission denied for table` |
| md_reader가 INSERT | 거부 | `permission denied for table` |
| md_reader가 `public`에 CREATE | 거부 | `permission denied for schema public` |
| md_reader가 31초 쿼리 | 취소 | `canceling statement due to statement timeout` |
| 권한 없는 새 역할로 접속 | 거부 | `User does not have CONNECT privilege` |
| 컨테이너 재생성 후 데이터 유지 | 유지 | 유지 |

### 서버 fftl-arm (ARM64)

서버에서 스크립트를 실행한 뒤 결과를 기록한다.

## 6. 접속 방법

서버 안에서:

```bash
docker exec -it marketdata-pg psql -U md_owner -d marketdata
```

노트북에서 (SSH 터널, DB 도구로 접속할 때):

```bash
ssh -L 5433:127.0.0.1:5433 ubuntu@<서버>
# 이후 노트북의 localhost:5433 으로 접속
```

## 7. 초기화 스크립트 주의점

- `db/init/` 스크립트는 **데이터 볼륨이 비어 있을 때 한 번만** 실행된다.
- 컨테이너 안에서 소켓으로 접속(`docker exec ... psql -U md_reader`)하면 비밀번호 없이 들어가진다. 공식 이미지가 로컬 소켓 접속을 `trust`로 허용하기 때문이다. 권한 점검은 반드시 `-h 127.0.0.1`(비밀번호 인증)로 한다. `pg_hba.conf` 강화는 5단계에서 다룬다.
- 역할·권한을 바꾸려면 스크립트를 고치는 것만으로는 반영되지 않는다. 운영 중에는 SQL로 직접 변경하고, 같은 내용을 스크립트에도 반영해 새로 만들 때 재현되게 한다.
