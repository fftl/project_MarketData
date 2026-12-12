# MarketData 2.0 — 서울 상가 데이터 DB 운영 프로젝트

> **상태: 진행 중 (1단계)** · 이 문서는 단계가 끝날 때마다 갱신합니다.
> 이전 버전(웹 서비스: Vue + FastAPI + MySQL)은 [`v1-web`](https://github.com/fftl/project_MarketData/tree/v1-web) 태그에 보존되어 있습니다.

## 한 줄 소개

분기마다 갱신되는 **서울 상가(상권) 공공데이터**를 직접 설계한 **PostgreSQL**에 적재하고 변경 이력을 관리하며,
그 DB를 **운영(튜닝·백업·복구·모니터링)한 기록**을 남기는 프로젝트입니다.

## 왜 다시 만드는가

v1은 "인덱스 유무에 따른 실행계획·실행시간 비교" 웹 서비스였습니다. 다시 살펴보니 다음 한계가 있었습니다.

| v1의 한계 | 2.0에서의 방향 |
|---|---|
| pandas `to_sql`이 자료형을 자동 결정, PK 없음 | 프로파일링 후 타입·PK·FK를 직접 설계 |
| 적재 시 매번 무작위 절반 샘플링 → 측정 재현 불가 | 전체 적재, 같은 조건에서 반복 측정 |
| CSV를 한 번 넣으면 끝 | 분기 갱신 파이프라인과 변경 이력(개업·폐업·업종 변경) |
| 백업·복구·모니터링·권한 설계 없음 | 운영 절차와 리허설 기록을 산출물로 남김 |
| 웹 기능 중심 | 데이터 엔지니어링 + DB 운영 역량 중심 |

## 목표 구성

```
[공공데이터포털 분기 CSV]
        │  Airflow (분기 갱신 DAG)
        ▼
[원본 보관] Parquet, 분기별 (변경 없이 보관)
        ▼
[스테이징] 원본 그대로 적재 + 품질 점검(건수·누락·코드값)
        ▼
[운영 스키마: PostgreSQL] 상가 · 업종코드 · 행정구역 (타입·PK·FK)
        │        └─ 상가 이력 (SCD Type 2)
        ▼
[소비] 튜닝 리포트(docs/) · Grafana(DB 모니터링)

[백업] pg_dump / pg_basebackup + WAL → 원격 보관 · 복구 리허설
```

## 진행 단계

| 단계 | 내용 | 상태 |
|---|---|---|
| 0. 정리 | v1 웹 코드 태그 보존 후 제거, 새 폴더 구조, README 초안 | ✅ 완료 |
| 1. DB 구축 | PostgreSQL 18 기동, 역할 3종(관리자·적재·읽기 전용) 권한 설계, 주요 설정값 기록 → [`docs/db-setup.md`](docs/db-setup.md) | 🔧 진행 중 |
| 2. 프로파일링·모델링 | 누락·중복·코드값 점검, ERD, DDL | ⏳ 예정 |
| 3. 적재 | Parquet 보관 → 스테이징 → 운영 스키마, INSERT vs COPY 속도 비교 | ⏳ 예정 |
| 4. 인덱스·튜닝 실험 | 쿼리 시나리오별 인덱스 비교, `EXPLAIN (ANALYZE, BUFFERS)` | ⏳ 예정 |
| 5. 백업·복구 | 논리·물리 백업, PITR 리허설과 복구 시간 측정 | ⏳ 예정 |
| 6. 모니터링 | Prometheus + postgres_exporter + Grafana, 슬로우 쿼리 수집, 알림 | ⏳ 예정 |
| 7. 분기 갱신·이력 | 새 분기 감지 → 적재 → 개업·폐업·업종 변경 기록 | ⏳ 예정 |
| 8. 선택 과제 | 복제, 쿠버네티스 위 PostgreSQL, 전국 확장, 파티셔닝 | ⏳ 선택 |

## 데이터

- 출처: [소상공인시장진흥공단_상가(상권)정보](https://www.data.go.kr/data/15083033/fileData.do) (공공데이터포털, 분기 갱신, CSV)
- 범위: 서울
- 원본 파일은 용량과 재배포 관리를 위해 레포에 포함하지 않습니다 (`data/`는 `.gitignore` 대상).

## 레포 구조

```
├── docker-compose.yml # PostgreSQL 18 (6단계에서 모니터링 추가)
├── .env.example       # 비밀번호 등 설정 예시 (.env는 커밋하지 않음)
├── db/
│   ├── init/          # 역할·스키마·권한 생성 (1단계)
│   └── ddl/           # 테이블·인덱스 DDL (2단계)
├── pipelines/         # 적재·갱신 스크립트, Airflow DAG (3·7단계)
├── ops/
│   ├── verify-roles.sh # 역할·권한 점검 스크립트 (1단계)
│   ├── backup/        # 백업·복구 스크립트 (5단계)
│   └── monitoring/    # exporter·대시보드 설정 (6단계)
├── experiments/       # 튜닝 실험 SQL과 측정 스크립트 (4단계)
└── docs/
    ├── decisions.md   # 주요 결정과 이유
    └── db-setup.md    # DB 구축: 자원 확인, 설정값 근거, 권한 설계와 검증 (1단계)
```

## 실행 방법

```bash
cp .env.example .env   # 비밀번호 채우기 (openssl rand -hex 16)
docker compose up -d
docker compose ps      # marketdata-pg 가 (healthy) 인지 확인
bash ops/verify-roles.sh   # 권한 점검: PASS 10 / FAIL 0 이면 정상
```

## 원칙

- 문서와 README의 수치는 **실제로 측정한 값만** 기록하고, 측정 조건(데이터 건수, 반복 횟수, 캐시 상태)을 함께 적습니다.
- 비밀값은 `.env`로만 관리하며 레포에는 포함하지 않습니다.

## 기간

- v1(웹 서비스): 2025-12
- 2.0: 2026-12 ~ 진행 중
