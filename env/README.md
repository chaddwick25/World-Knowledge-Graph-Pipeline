# Env planes

One file per plane. The tracked `.example` is the schema; the real file is
gitignored and should be mode 600.

| File | Plane | Read by |
|---|---|---|
| `env/dev.env` | Local development | `compose.dev.yml` |
| `env/prod.env` | Production app plane | `compose.prod.yml` |
| `env/k80.env` | K80 GPU worker | `compose.k80.yml` on the k80 |
| `env/db.env` | Postgres and Redis | `compose.db.yml` on the k80 |
| `env/init.env` | `init_planet` and backfills | one-off init runs |
| `env/agent.env` | Deploy agent | the pull agent |

Copy and fill:

```bash
cp env/dev.env.example env/dev.env
cp env/prod.env.example env/prod.env
cp env/k80.env.example env/k80.env
cp env/db.env.example env/db.env
cp env/init.env.example env/init.env
cp env/agent.env.example env/agent.env
chmod 600 env/*.env
```

Validate:

```bash
docker compose --env-file env/dev.env -f compose.dev.yml config
docker compose --env-file env/prod.env -f compose.prod.yml config
```

Rules:

- No real values in the examples.
- The real files are gitignored and mode 600.
- No shared root `.env` after the cutover.
- The k80 env stays on the k80; the agent passes only the tag.
