# DevOps Assessment: Terraform + Database Reliability

A GitHub-ready repository that designs AWS infrastructure with Terraform
(`Internet -> ALB -> ECS/Fargate -> RDS`), and demonstrates practical
database backup, restore, and query-optimization skills using a locally
runnable PostgreSQL setup.

**Actual AWS deployment is intentionally out of scope.** Terraform is
validated with `fmt`, `init`, `validate`, and `plan` only. The database
tasks run entirely locally via Docker Compose.

**Region chosen: `ap-south-1` (Mumbai).** This repo assumes a team based in
India, so Mumbai gives the lowest latency to end users and avoids paying
cross-region data-transfer charges. Nothing about the module design is
region-specific — changing `aws_region` in one place (`terraform.tfvars`)
is enough to redeploy anywhere else, e.g. `us-east-1` or `eu-west-1`.

---

## Table of contents

1. [Repository layout](#repository-layout)
2. [Architecture](#architecture)
3. [Prerequisites](#prerequisites)
4. [Part 1 — Terraform infrastructure design](#part-1--terraform-infrastructure-design)
5. [Part 2 — Environment handling (dev vs prod)](#part-2--environment-handling-dev-vs-prod)
6. [Part 3 — Terraform plan in GitHub Actions](#part-3--terraform-plan-in-github-actions)
7. [Part 4 — Local database setup](#part-4--local-database-setup)
8. [Part 5 — Seed data and query optimization](#part-5--seed-data-and-query-optimization)
9. [Part 6 — Backup and restore](#part-6--backup-and-restore)
10. [Full review checklist](#full-review-checklist)
11. [Security notes](#security-notes)
12. [Troubleshooting](#troubleshooting)

---

## Repository layout

```
devops-assessment/
├── README.md
├── .gitignore
├── .github/
│   └── workflows/
│       └── terraform.yml          # fmt/init/validate/plan on every PR
├── infra/
│   ├── modules/
│   │   ├── network/                # VPC, subnets, NAT, security groups
│   │   │   ├── main.tf
│   │   │   ├── variables.tf
│   │   │   └── outputs.tf
│   │   ├── ecs/                    # ALB, ECS cluster, Fargate task+service
│   │   │   ├── main.tf
│   │   │   ├── variables.tf
│   │   │   └── outputs.tf
│   │   └── rds/                    # DB subnet group + RDS instance
│   │       ├── main.tf
│   │       ├── variables.tf
│   │       └── outputs.tf
│   └── envs/
│       ├── dev/                    # small, cheap, disposable
│       │   ├── main.tf
│       │   ├── variables.tf
│       │   ├── terraform.tfvars
│       │   └── backend.tf
│       └── prod/                   # HA, larger, protected
│           ├── main.tf
│           ├── variables.tf
│           ├── terraform.tfvars
│           └── backend.tf
├── db/
│   ├── docker-compose.yml          # local Postgres 16
│   ├── migrations/
│   │   └── 001_init.sql            # schema + indexes
│   └── seed/
│       └── 002_seed.sql            # 150 bookings + events
├── scripts/
│   ├── backup.sh                   # timestamped pg_dump
│   └── restore.sh                  # restore into a fresh DB + verify
└── backups/                        # backup.sh writes here (gitignored)
```

---

## Architecture

```
                              Internet
                                 │
                                 ▼
                    ┌─────────────────────────┐
                    │   Application Load       │   public subnets
                    │   Balancer (ALB)          │   (2 AZs)
                    │   SG: 80/443 from 0.0.0.0/0│
                    └────────────┬─────────────┘
                                 │ only from ALB-SG
                                 ▼
                    ┌─────────────────────────┐
                    │   ECS Fargate Service     │   private subnets
                    │   (tasks, no public IP)   │   (2 AZs)
                    │   SG: port 80 from ALB-SG  │
                    └────────────┬─────────────┘
                                 │ only from ECS-SG
                                 ▼
                    ┌─────────────────────────┐
                    │   RDS PostgreSQL          │   private subnets
                    │   publicly_accessible=false│  (2 AZs, DB subnet grp)
                    │   SG: 5432 from ECS-SG only │
                    └─────────────────────────┘

        NAT Gateway (in a public subnet) gives the private subnets
        outbound-only internet access, e.g. to pull container images.
```

The key design decision: every security group references the **security
group of the tier in front of it**, not a CIDR block. That's what
guarantees RDS is reachable only from ECS, and ECS only from the ALB —
even if subnet CIDRs change later, the access chain still holds.

---

## Prerequisites

| Tool | Needed for | Install |
|---|---|---|
| Terraform ≥ 1.6 | Parts 1–3 | https://developer.hashicorp.com/terraform/downloads |
| Docker + Docker Compose | Parts 4–6 | https://docs.docker.com/get-docker/ |
| AWS CLI (optional) | Only if you later decide to actually deploy | https://aws.amazon.com/cli/ |
| `psql` client (optional) | Convenient for manual queries outside the container | comes with `postgresql-client` package |

You do **not** need an AWS account to complete or review this assessment —
`terraform validate` and `terraform plan -refresh=false` with dummy
credentials are sufficient, since no resource here depends on a live data
source lookup (Fargate needs no AMI, for example).

---

## Part 1 — Terraform infrastructure design

**Traffic path:** `Internet → ALB (public subnets) → ECS/Fargate (private
subnets) → RDS (private subnets, no public IP)`.

### `infra/modules/network`
- One VPC per environment (`10.10.0.0/16` for dev, `10.20.0.0/16` for prod
  — non-overlapping on purpose, in case they're ever peered).
- 2 public subnets + 2 private subnets across 2 AZs (`ap-south-1a`,
  `ap-south-1b`) for basic high availability.
- 1 Internet Gateway (public subnets) + 1 NAT Gateway (so private subnets
  get outbound internet for image pulls, but remain unreachable from the
  internet inbound).
- Three chained security groups:
  - `alb-sg` — inbound 80/443 from `0.0.0.0/0`.
  - `ecs-sg` — inbound 80 **only from `alb-sg`**.
  - `rds-sg` — inbound 5432 **only from `ecs-sg`**.

### `infra/modules/ecs`
- Application Load Balancer + target group (`target_type = "ip"`, required
  for Fargate) + HTTP listener.
- ECS cluster with Container Insights enabled.
- IAM execution role (`AmazonECSTaskExecutionRolePolicy`) so tasks can pull
  images and write logs.
- CloudWatch log group (`/ecs/<project>-<env>`), 7-day retention in dev,
  30-day in prod.
- Fargate task definition + service. The service places tasks in **private**
  subnets with `assign_public_ip = false` — the ALB is the only public
  entry point. The container image defaults to
  `public.ecr.aws/nginx/nginx:latest` (any simple placeholder image works;
  swap it for a real backend image later without touching any other
  module).

### `infra/modules/rds`
- A DB subnet group built only from private subnets.
- The RDS instance itself: `storage_encrypted = true`,
  `publicly_accessible = false`, gp3 storage, and all the
  environment-specific knobs (instance class, backup retention, deletion
  protection, Multi-AZ) passed in as variables rather than hardcoded.

### Validating Part 1 locally

```bash
cd infra/envs/dev
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
export TF_VAR_db_password="placeholder-password-for-plan-only"
terraform plan -refresh=false -lock=false
```

You should see a plan proposing ~25 resources (VPC, subnets, route tables,
NAT/EIP, 3 security groups, ALB + listener + target group, ECS
cluster/task/service, IAM role + attachment, log group, DB subnet group,
RDS instance) with **zero errors**.

---

## Part 2 — Environment handling (dev vs prod)

```
infra/
  modules/            <- shared logic, written once
    network/ ecs/ rds/
  envs/
    dev/              <- calls the 3 modules with dev-sized variables
    prod/             <- calls the same 3 modules with prod-sized variables
```

`envs/dev/main.tf` and `envs/prod/main.tf` are **identical** — same module
calls, same variable names. All the difference lives in
`variables.tf` / `terraform.tfvars`, which is the whole point: one set of
audited module code, two safely different deployments.

| Setting | dev | prod | Why |
|---|---|---|---|
| DB instance class | `db.t3.micro` | `db.r6g.large` | dev just needs to exist; prod needs headroom |
| DB allocated storage | 20 GB | 100 GB | |
| DB backup retention | 1 day | 7 days | prod needs a real recovery window |
| DB deletion protection | `false` | `true` | prevent an accidental `terraform destroy` from wiping prod data |
| DB Multi-AZ | `false` | `true` | prod tolerates an AZ failure with automatic failover |
| ECS task size | 256 CPU / 512 MB | 1024 CPU / 2048 MB | |
| ECS desired count | 1 | 3 | prod survives a task/AZ failure |
| CloudWatch log retention | 7 days | 30 days | |
| Backend state key | `dev/terraform.tfstate` | `prod/terraform.tfstate` | isolated state, isolated blast radius |

Each environment has its own `backend.tf` (S3 + DynamoDB lock table, one
shared bucket, environment-specific key) — see
[Security notes](#security-notes) for why the password variable is never
committed to any `tfvars` file.

---

## Part 3 — Terraform plan in GitHub Actions

`.github/workflows/terraform.yml` triggers on every pull request that
touches `infra/**`, and runs a **matrix** build for `dev` and `prod` in
parallel. Steps, in order:

1. `terraform fmt -check -recursive` — fails the build if anyone forgets
   to format their `.tf` files.
2. `terraform init -backend=false` — initializes providers only; doesn't
   need real S3/DynamoDB access, so CI needs no AWS credentials for this
   step.
3. `terraform validate` — catches type errors, missing variables, invalid
   references.
4. `terraform plan -refresh=false -lock=false` — run with dummy
   `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` values. This works because
   nothing in the module tree needs a *real* AWS API call to produce a
   plan (no AMI lookups, no existing-resource data sources) — the provider
   just needs to be instantiated.

The plan output is surfaced three different ways, satisfying "PR comment,
workflow artifact, or clearly visible workflow output" all at once:
- Written into the job's `$GITHUB_STEP_SUMMARY` (visible directly on the
  workflow run page).
- Uploaded as a downloadable `terraform-plan-<env>` artifact.
- Posted as a comment on the pull request via `actions/github-script`.

The job intentionally never runs `terraform apply` — this satisfies "no
real AWS deployment required" while still proving the Terraform is
realistic and plannable.

---

## Part 4 — Local database setup

```bash
cd db
docker compose up -d
docker compose ps        # wait until postgres is "healthy"
```

`db/docker-compose.yml` runs Postgres 16 with a healthcheck
(`pg_isready`), a named volume for persistence across restarts, and two
files mounted directly into `/docker-entrypoint-initdb.d/` (Postgres's
official image runs everything there — in filename order — **once**, the
very first time the container initializes an empty data directory):

- `001_init.sql` → creates `hotel_bookings` and `booking_events`, plus the
  optimized index (see Part 5).
- `002_seed.sql` → inserts the seed data.

> Note: the official Postgres image does **not** recurse into
> subdirectories under `docker-entrypoint-initdb.d`, so the compose file
> mounts the two `.sql` files individually rather than mounting the whole
> `migrations/`/`seed/` folders — this is a common Docker Compose pitfall,
> avoided here on purpose.

If you ever need to re-run the migration/seed against an existing volume
(they only auto-run on a *fresh* volume):
```bash
docker compose down -v          # wipes the volume
docker compose up -d            # re-triggers init scripts
```

---

## Part 5 — Seed data and query optimization

### Schema (`db/migrations/001_init.sql`)

Matches the assessment's suggested schema exactly:
`hotel_bookings(id, org_id, hotel_id, city, checkin_date, checkout_date,
amount, status, created_at)` and `booking_events(id, booking_id,
event_type, payload, created_at)`, with `booking_events.booking_id` as a
foreign key.

### Seed data (`db/seed/002_seed.sql`)

Generates, in a single `DO $$ ... $$` block:
- **150 bookings** (exceeds the required 100+)
- across **6 cities** (`delhi, mumbai, bengaluru, pune, kolhapur,
  hyderabad`)
- across **5 organizations** (random UUIDs)
- across **4 statuses** (`confirmed, cancelled, completed, pending`)
- spread over the **last 90 days** (so the "last 30 days" filter in the
  target query has a realistic, partial match)
- **booking events for roughly half the bookings** (a `booking_created`
  event always, a `payment_confirmed` event about half the time) —
  verified to produce ~115 events across two independent runs.
- a final `ANALYZE` so the query planner's statistics reflect the new
  data immediately.

### The query being optimized

```sql
SELECT org_id, status, COUNT(*), SUM(amount)
FROM hotel_bookings
WHERE city = 'delhi'
  AND created_at >= NOW() - INTERVAL '30 days'
GROUP BY org_id, status;
```

### The index

```sql
CREATE INDEX idx_hotel_bookings_city_created_at
    ON hotel_bookings (city, created_at)
    INCLUDE (org_id, status, amount);
```

**Why this shape:**
- `city` is first because it's an **equality** filter — the single most
  selective way to narrow the search immediately.
- `created_at` is second because it's a **range** filter. In a B-tree
  index, equality columns must precede range columns for the index to
  serve both conditions together as a single index condition (a "prefix +
  range" scan).
- `org_id`, `status`, `amount` are added via `INCLUDE` — they're not part
  of the search key, they just ride along in the index's leaf pages so
  Postgres can compute the whole `SELECT` list (and the `GROUP BY`)
  without ever touching the heap table. That's what turns a plan into an
  **index-only scan** at scale.

### Verifying it — what I actually observed

I ran this migration and seed against a real Postgres 16 instance while
building this repo. Results:

```
SELECT COUNT(*) FROM hotel_bookings;   -- 150
SELECT COUNT(*) FROM booking_events;   -- 115
```

At the seeded size (150 rows, fits in a single disk page), Postgres's
planner **correctly prefers a sequential scan** — a seq scan really is
cheaper than an index lookup at that size, and that's expected, sane
planner behavior, not a broken index. I confirmed the index is valid and
usable with:
```sql
SET enable_seqscan = off;
EXPLAIN ANALYZE
SELECT org_id, status, COUNT(*), SUM(amount)
FROM hotel_bookings
WHERE city = 'delhi' AND created_at >= NOW() - INTERVAL '30 days'
GROUP BY org_id, status;
```
which produced:
```
Bitmap Heap Scan on hotel_bookings
  ->  Bitmap Index Scan on idx_hotel_bookings_city_created_at
        Index Cond: (city = 'delhi' AND created_at >= now() - '30 days')
```

Then, to see realistic production behavior (no hints, no forcing), I
loaded **50,000 additional rows** and re-ran the identical query:
```
HashAggregate
  ->  Bitmap Heap Scan on hotel_bookings  (actual time=0.420..1.602ms)
        ->  Bitmap Index Scan on idx_hotel_bookings_city_created_at
              (actual time=0.348..0.349ms)
Execution Time: 3.382 ms
```
The planner picked the index **on its own** — no hints needed — confirming
the index does exactly what it's meant to do once the table is
production-sized.

To reproduce inside the Docker container:
```bash
docker exec -it hotelbooking-postgres psql -U app_user -d bookings -c "
EXPLAIN ANALYZE
SELECT org_id, status, COUNT(*), SUM(amount)
FROM hotel_bookings
WHERE city = 'delhi' AND created_at >= NOW() - INTERVAL '30 days'
GROUP BY org_id, status;"
```

---

## Part 6 — Backup and restore

### `scripts/backup.sh`

```bash
./scripts/backup.sh
```
- Confirms the `hotelbooking-postgres` container is running (fails fast
  with a clear message if not).
- Runs `pg_dump -Fc` (Postgres's compressed **custom format**, which
  supports selective/parallel restore via `pg_restore`) inside the
  container.
- Writes the result to `backups/bookings_<YYYYMMDD_HHMMSS>.dump`.
- Prints the resulting file path and size.

### `scripts/restore.sh`

```bash
./scripts/restore.sh                                            # most recent backup
./scripts/restore.sh backups/bookings_20260706_141500.dump       # a specific one
./scripts/restore.sh backups/bookings_20260706_141500.dump mydb  # custom target DB name
```
- Defaults to the newest file in `backups/` if none is given.
- **Never touches the live `bookings` database.** It always drops and
  recreates a separate target database (`bookings_restore_test` by
  default) and restores into that.
- Runs `pg_restore --no-owner` (avoids failures if the restoring role
  differs from the original dump's owner).
- **Verifies success automatically**: queries `COUNT(*)` on both
  `hotel_bookings` and `booking_events` in the restored database and
  prints both. Exits with a non-zero status (failing CI or a script chain)
  if `hotel_bookings` comes back empty.

### What I actually verified

I ran the exact `pg_dump` / `pg_restore` commands the scripts wrap,
against a live seeded database:
```
backup created: backups/bookings_20260706_043544.dump (20K)
--- verification ---
 bookings: 150
 events:   116
```
Row counts in the restored copy matched the source database, confirming
the dump/restore round-trip is lossless.

### Manual double-check (optional)

```bash
docker exec -it hotelbooking-postgres psql -U app_user -d bookings -c "SELECT COUNT(*) FROM hotel_bookings;"
docker exec -it hotelbooking-postgres psql -U app_user -d bookings_restore_test -c "SELECT COUNT(*) FROM hotel_bookings;"
```
Both counts should match.

---

## Full review checklist

```bash
# --- Terraform: dev ---
cd infra/envs/dev
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
export TF_VAR_db_password="placeholder"
terraform plan -refresh=false -lock=false

# --- Terraform: prod ---
cd ../prod
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
terraform plan -refresh=false -lock=false

# --- Database ---
cd ../../../db
docker compose up -d
docker compose ps                 # wait for "healthy"

cd ..
./scripts/backup.sh
./scripts/restore.sh
```

Everything above should complete with **no manual intervention** and
**no AWS account**.

---

## Security notes

- `db_password` is a `sensitive` Terraform variable with **no default** —
  it's never written into any `.tfvars` file. Supply it via
  `TF_VAR_db_password`, a CI secret, or (in a real deployment) pull it from
  AWS Secrets Manager / SSM Parameter Store instead of passing it through
  Terraform state at all.
- `.gitignore` excludes `*.tfstate`, `.terraform/`, `*.auto.tfvars`, and
  `*.dump` backup files — none of these belong in version control.
- RDS is never `publicly_accessible`; the only way to reach it, even from
  within the VPC, is through the `ecs-sg` chain.
- The local Docker Compose password (`app_password`) is a **local-only
  convenience default** — it has nothing to do with the AWS RDS password
  and should never be reused anywhere real.

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `terraform init` tries to reach S3 and fails | Use `-backend=false` for local validation; the real backend needs a pre-created S3 bucket + DynamoDB table, which isn't required for this assessment |
| `terraform plan` fails with a credentials error | Set dummy `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_DEFAULT_REGION` env vars — no real AWS account needed |
| Seed script produces 0 rows | The init scripts only run on a **fresh** volume; run `docker compose down -v && docker compose up -d` to reset |
| `restore.sh` says "container not running" | Run `docker compose -f db/docker-compose.yml up -d` first |
| Query still shows `Seq Scan` after adding the index | Expected at small seed sizes (150 rows) — the planner correctly prefers a seq scan on a single-page table; see the note in Part 5 |
