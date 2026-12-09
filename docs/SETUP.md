# Setup

Environment setup for the WorldKG Pipeline. Covers Docker Compose,
database extensions, migrations, planet initialization, name romanization,
worker configuration, and fresh-database resets.

For architecture and operational details, see:
- `README.md`; overview and index of the app-organized folders
- `platform/docker_entrypoint_init.md`; `init_planet` architecture
- `../AGENTS.md` (repo root); development rules, conventions, gotchas

---

## Prerequisites

- Docker and Docker Compose
- NVIDIA GPU + NVIDIA Container Toolkit (for GV-NLE, IGEA, USLP; CPU fallback exists for some steps)
- ~70 GB free disk for the planet PBF and per-country extracts

---

## Docker Compose (recommended)

The project uses Docker Compose to orchestrate all services. This is the
recommended development and deployment method.

```bash
# Build and start all services (the dev plane: base + dev, env/dev.env)
docker compose -f compose.dev.yml --env-file env/dev.env up -d

# View logs
docker compose logs -f backend worker

# Stop services
docker compose down
```

The dev plane is `compose.dev.yml` (which includes `compose.base.yml`):
build from source, bind-mounted code, local Postgres x2 and Redis. A
gitignored `compose.override.yml` still merges on top for one-off local
changes. The legacy `docker-compose.yml` and the retired override remain
on disk as the rollback path until the v4 cutover verifies.

### Planes

Every plane is `compose.base.yml` plus one plane file and one env file;
the env file selects the databases, so planes differ only by project name
and env:

| Plane | Compose | Env file | Project | Runs |
|---|---|---|---|---|
| dev | `compose.dev.yml` | `env/dev.env` | `world-knowledge-graph-pipeline` | backend, worker, edge, mcp, ollama x2, local DBs |
| init/pipeline | `compose.init.yml` | `env/init.env` | `worldkg-init` | backend, worker (v4 tree mounts) |
| prod app | `compose.prod.yml` | `env/prod.env` | `worldkg-prod` | backend + edge, registry images, no worker |
| k80 GPU worker | `compose.k80.yml` | k80 `.env` | `worldkg-worker` | k80-worker only (USLP, spectral) |
| data tier | `compose.db.yml` | `env/db.env` | `worldkg-db` | postgres x2 + redis (k80 host) |

Dev-only base services (worker, nginx, mcp, ollama x2, goose) are
profile-gated: a plane's env file activates them via `COMPOSE_PROFILES`
(`dev` or `init`); a plane whose env activates no profile gets only its
own services. The init plane pins its own project name and joins the dev
network externally, so planes never recreate each other's containers.

One worker rule: the dev worker and the init worker both consume the
`celery` queue with different database targets. Run only one at a time;
start the dev worker only for dev-plane pipeline work with no init-plane
runs in flight.

The frontend dev server can run locally and proxy `/api` to the Docker
backend at `http://localhost:8000`:

```bash
cd frontend-v3
npm install
npm run dev        # Dev server on http://localhost:5173
npm run build      # Production build
```

---

## Database extensions

Extensions are created automatically on every boot by `db_preflight`, which the
container entrypoint runs after the database wait:

```bash
docker compose exec backend python manage.py db_preflight
# db_preflight: default (django_db)   extension ok: postgis, vector
# db_preflight: vectors (vector_db)   extension ok: vector
```

It also sweeps orphaned `pg_type` entries left by crashed migrations (a
composite type in `pg_type` without a matching `pg_class` row causes a
`UniqueViolation` when Django retries `CREATE TABLE`).

The manual equivalent, if you ever need it outside the container flow (local
compose stack only - for a remote data tier, run `db_preflight` from a backend
container pointed at that host, or `psql` against it directly):

```bash
docker compose exec postgres-default bash -c '
  psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -h localhost -p 5432 \
       -c "CREATE EXTENSION IF NOT EXISTS postgis;";
  psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -h localhost -p 5432 \
       -c "CREATE EXTENSION IF NOT EXISTS vector;"
'

docker compose exec postgres-vectors bash -c 'psql -U "$PGVECTOR_USER" -d "$PGVECTOR_DB" -c "CREATE EXTENSION IF NOT EXISTS vector;"'
```

`pg_trgm` and `fuzzystrmatch` are not created here - they arrive with
migrations 0019/0020.

---

## Migrations

```bash
docker compose exec backend python manage.py migrate
docker compose exec backend python manage.py migrate --database=vectors
```

The backend container runs migrations automatically on startup when
`RUN_MIGRATIONS=true` (default). The worker container polls
`django_migrations` and waits for `core.0001_initial` to appear before
starting.

---

## Planet initialization (one-time, idempotent)

A single `init_planet` management command runs once as a Docker entrypoint
step after migrations. It is idempotent (gated by a `PlanetSnapshot` soft
lock) and initializes: planet/continent PBFs, OSM-Wikidata hierarchy,
country paths, subgraph profiles, Wikidata IDs, embedding scans, WorldKG
ontology, and OSM boundaries.
```bash
# Run all 16 steps (idempotent; short-circuits if a COMPLETED row exists for today)
docker compose exec backend python manage.py init_planet

# Run a single step
docker compose exec backend python manage.py init_planet --step <name>

# Force re-run (bypass the soft lock)
docker compose exec backend python manage.py init_planet --no-lock
```

The backend container runs `init_planet` automatically on startup when
`RUN_INIT_PLANET=true` (default). There is no bash pre-check any more -
`init_planet` owns both the lock and the run's state:

- **Lock**: it short-circuits when a `PlanetSnapshot` for today is
  `COMPLETED`. Pass `--no-lock` to force a re-run.
- **Failure is recorded, not hidden.** If any step fails, `finalize` marks the
  snapshot `FAILED` with the step names instead of `COMPLETED`. Because the
  lock only short-circuits on `COMPLETED`, the next boot re-runs.
- **Resume is per step.** `PlanetSnapshot.step_states` records each step's
  outcome, so a re-run prints `[ok*]` for steps already done and retries the
  rest instead of paying for the whole chain again.
- **`--step` bypasses the ledger.** A single-step run sets the internal run
  reference to `None`, so no `PlanetSnapshot` is created and `step_states` is
  never written. A chain assembled entirely from `--step` invocations therefore
  ends `COMPLETED` with an empty `step_states`, and `--step finalize` simply
  attaches to whatever row exists. The outcome is correct but **undocumented**:
  nothing records which steps ran, and a later `--no-lock` re-run starts from
  zero. Prefer the full `init_planet` when you want a real ledger.
- **The worker fails fast** if the schema never appears: it waits
  `MIGRATION_WAIT_SECONDS` (default 300) and then exits 1, rather than
  proceeding into a schema-less database.

Init runs **once** per database generation: `true` is for the one-time
fresh-DB pass only. After `init_planet` completes, set
`RUN_INIT_PLANET=false` (and `RUN_MIGRATIONS=false`) in the plane's env
file: while they are true, every container boot and every
`docker compose run --rm backend ...` invocation re-runs the whole chain,
and a failed re-run re-points the profile rows at its own new snapshot
row.

**Step order matters, and the precondition is the poly files.** On a fresh
tree, copy the polygons in *before* running init:

```bash
cp -a <live>/osm_polygon_files/. <TREE>/OSM-PBF-FILES/osm_polygon_files/
```

Then the canonical order works. The chain is **16** steps; five of them are the
embedding copy/split/merge group and are dropped together by
`--skip-embeddings`:

```
register_planet → extract_continents → sync_hierarchy → prebuild_country_paths
→ prebuild_subgraphs → prebuild_wikidata_ids
→ copy_gb_to_uk → scan_embeddings → split_embeddings → merge_us_embeddings
→ rescan_embeddings
→ enrich_worldkg_classes → generate_osm_boundaries → train_mapqa_parser
→ compute_amenity_embeddings → finalize
```

Steps 7-11 (`copy_gb_to_uk` through `rescan_embeddings`) only matter when
GeoVectors TSVs need splitting or merging (GB, MY/SG/BN, US shards). They are
the ones `--skip-embeddings` removes, and they are the five most often omitted
from written-out step lists - if a list shows 11 steps, it is describing the
`--skip-embeddings` subset.

**FastText model dependency.** `compute_amenity_embeddings` and the USLP step
both need `BASE_DATA_DIR/OSM-PBF-FILES/models/fasttext/cc.en.300.bin` (~7 GB).
When it is absent the command logs `Creating mock for development` and writes
**placeholder vectors**, and `verify_planet_init` still passes because it only
counts rows. Read the log line, not the row count.

`extract_continents` self-heals when the hierarchy is empty (it calls
`sync_poly_regions`), but only if the poly directory has files.

`continent_profiles` should be 9 after `sync_hierarchy`. It used to be 0 in
every database ever built, and the cause was a bug rather than the order:
`prebuild_worldkg_structure` globbed the continent directory for `*.osm.pbf`
while the files are `{continent}.pbf` (or `.osh.pbf`), so it matched nothing.
Fixed 2026-11-06. A 0 now means the scan genuinely found no continent files.

Continent extracts are written as `{continent}.osh.pbf` so the file header
reports `with_history=true`. Trees built before that change hold `.pbf` and are
still accepted (their content is a full history extract; only the header flag
differs).

For the 16-step list and architecture, see
`platform/docker_entrypoint_init.md`.

## Path verification (boot-time)

`verify_paths` validates the configured path table, DB connectivity, and
(since 2026-09-11) every file referenced by `overrides.json`; the override
file itself, each `embedding_splits` poly (resolved against
`POLYGON_FILES_DIR/overrides/` then root), and split output parent dirs.
Use `--strict` to exit 1 on missing required paths or polys:

```bash
docker compose exec backend python manage.py verify_paths [--strict]
```

Deployments without an `overrides.json` skip the overrides section cleanly
(a single optional warning at most).

---

## Overrides (cold-storage configuration)

`overrides.json` carries country slug mappings, embedding split/merge
targets, shared-embedding edge cases, and optional continent overrides. It
lives in cold storage and is located via the `OVERRIDES_JSON_PATH` env var
(default `COLD_STORAGE_BASE_DIR/overrides.json`, see
`backend/backend/settings.py:155`). Deployments without one skip cleanly.

A schema-complete, commented example ships at `overrides.example.json` in
the repo root. Each of the four sections (`country_iso_overrides`,
`embedding_edge_cases`, `embedding_splits`, `continents`) carries a `_docs`
key explaining its fields and the loader entry point; the rest of each
section shows one realistic worked example. JSON has no comments, so all
explanation lives in those `_docs` keys.

To bootstrap a deployment:

```bash
# 1. Copy the example to your cold-storage path and edit values
cp overrides.example.json /media/.../OSM/overrides.json
# then edit: country slugs, split polys (point at real .poly files in
# POLYGON_FILES_DIR), merge shards, edge cases.

# 2. Point the env var at it (if not using the default location)
export OVERRIDES_JSON_PATH=/media/.../OSM/overrides.json

# 3. Validate at boot
docker compose exec backend python manage.py verify_paths --strict
```

`verify_paths` resolves every `embedding_splits.splits[].targets[].poly`
against `POLYGON_FILES_DIR/overrides/` then root (the same order as
`EmbeddingSpatialSplitService.resolve_poly_path`), so a broken overrides
config is caught at boot, not mid-pipeline. Polys live in cold storage, not
the repo, so a bare checkout will report them as missing until you
provision the real `.poly` files; that is correct behavior.

Canonical field reference:
`research_to_runtime/NON_SOVEREIGN_TERRITORIES_AND_OVERRIDES.md`
sections 2.1-2.3. Loader:
`backend/core/services/snapshot/country_override_service.py:load_overrides()`
(also accepts a flat legacy mapping like `{"IE": "ireland"}` at the top
level, but the structured schema in the example is preferred).

---

## Romanize entity names (one-time per country)

The `romanizing_names` service converts non-Latin and diacritic-bearing OSM
names to a Latin phonetic fingerprint for PostgreSQL trigram similarity
search. It runs as a standalone management command, decoupled from country
ingestion; idempotent and resumable.

```bash
# Romanize all pending entities (processes where name_romanized IS NULL)
docker compose exec backend python manage.py romanize_names

# Romanize a specific country
docker compose exec backend python manage.py romanize_names --country-code KR

# Dry run (no DB writes)
docker compose exec backend python manage.py romanize_names --country-code KR --dry-run
```

See `semantic_search/deterministic_cross_script_romanization.md`
for the full architecture.

---

## Worker configuration

- `--pool=prefork --concurrency=4`; 4 CPU workers for parallel upserts/IGEA/USLP
- GPU tasks use per-GPU slot locks; all subgraphs go to `cuda:0` with
  concurrency=1 by default. Configure via `GV_NLE_GPU_DEVICES` and
  `GV_NLE_GPU_CONCURRENCY` env vars.
- `RUN_MIGRATIONS` env var: backend runs migrations, worker waits for them
- `RUN_INIT_PLANET` env var: backend runs `init_planet` after migrations,
  worker skips it

---

## Fresh database reset

After dropping and recreating both databases:

```bash
# 1. Migrate both databases
docker compose -f compose.dev.yml --env-file env/dev.env exec backend python manage.py migrate
docker compose -f compose.dev.yml --env-file env/dev.env exec backend python manage.py migrate --database=vectors

# 2. Initialize planet data (hierarchy, profiles, paths, embeddings, ontology, boundaries)
docker compose -f compose.dev.yml --env-file env/dev.env exec backend python manage.py init_planet

# 3. Romanize entity names (cross-script name matching)
docker compose -f compose.dev.yml --env-file env/dev.env exec backend python manage.py romanize_names

# 4. Amenity → WorldKG class mappings (rule 6.2 lookup table)
docker compose -f compose.dev.yml --env-file env/dev.env exec backend python manage.py compute_amenity_class_mappings
```

The backend container's entrypoint runs `init_planet` automatically on
startup (`RUN_INIT_PLANET=true`), so simply restarting the backend after a
DB reset will trigger it. The worker has `RUN_INIT_PLANET=false`.
`init_planet` also rebuilds the WorldKG ontology cache, the parser model,
and the amenity embeddings; the two commands above are the manual
rebuilds (both deliberately decoupled from `init_planet`).

The romanizer's jamo mappings live in source code
(`semantic_search/services/romanizing_names/hangul_romanizer.py`,
git-tracked), not in any database. A reset wipes the `name_romanized`
column but never the mapping; step 3 rebuilds it deterministically.

On a fresh vectors DB, `semantic_search_osmentity` starts as a monolith
table. The first country pipeline run's Step 1 detects the empty monolith,
converts it to a partitioned table (`PARTITION BY LIST (snapshot_id)` →
`LIST (country_code)`), and creates the per-country leaf partition
automatically; no manual cutover needed.

---

## Release and deploy (prod)

The release pipeline is tag-driven. Pushing a `v*` tag runs
`build-backend`, `build-edge`, `build-k80-worker`, then `manifest`
(writes `scripts/deploy/release.json`, retained as a 1-year artifact),
then `release` (release-cli creates the Release object with the manifest
attached as an asset link). `deploy:prod` and `rollback:prod` are manual
jobs in the same pipeline.

### CI/CD variables the manifest job reads

Set per release in Settings > CI/CD > Variables: `SNAPSHOT_ID`,
`PLANET_OSM_FILE_PATH`, `PLANET_MD5`, `MIGRATION_DEFAULT`,
`MIGRATION_VECTORS`, `COUNTRIES`, and `PUBLIC_INGRESS_HOSTNAME` (mask it;
leave it unprotected unless `v*` tags are protected refs).

The manifest job fails closed on any missing or `<...>` placeholder
value with `manifest has empty or placeholder values`. Fill the variable
and retry the job; `ALLOW_PLACEHOLDERS=1` writes a manifest the deploy
would reject anyway.

### Deploying

The `deploy:prod` CI job expects a runner whose checkout carries the
gitignored files `compose.prod.yml` needs (`env/prod.env`, the edge
config template). The path that works from any checkout is a local apply
from the operator repo:

```bash
# dry run first: prints every command without running it
K80_HOST=<ssh target for the data-tier host> \
  ./scripts/deploy/apply_release.sh --dry-run scripts/deploy/release.json

# real apply: prod app plane + k80 worker over ssh
K80_HOST=<ssh target> ./scripts/deploy/apply_release.sh scripts/deploy/release.json

# app plane only
./scripts/deploy/apply_release.sh --skip-k80 scripts/deploy/release.json
```

`K80_COMPOSE` defaults to `/opt/worldkg-deploy/compose.worker.yml` on the
data-tier host. The prod compose file interpolates its secrets from
`env/prod.env`, so any manual `docker compose -f compose.prod.yml ...`
command needs `--env-file env/prod.env` (the script passes it for you);
without it compose fails on `required variable ... must be set in
env/prod.env`.

Verify with the status endpoint on the public ingress:
`/api/system/status/` reports `"environment": "prod"`, the deployed
`version`, and the snapshot. Rollback is `rollback:prod` with
`PREVIOUS_TAG` set (it re-applies that tag's manifest), or locally by
applying the previous `release.json` again.
