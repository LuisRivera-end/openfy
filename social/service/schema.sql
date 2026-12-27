-- Independent database. Never point this migration at the player's library.
CREATE TABLE IF NOT EXISTS social_docs (
  id TEXT PRIMARY KEY,
  rev INTEGER NOT NULL CHECK(rev > 0),
  data TEXT NOT NULL,
  expires INTEGER NOT NULL DEFAULT 0,
  owner TEXT,
  search TEXT
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS social_owner ON social_docs(owner, id) WHERE owner IS NOT NULL;
CREATE INDEX IF NOT EXISTS social_expiry ON social_docs(expires) WHERE expires > 0;
CREATE INDEX IF NOT EXISTS social_search ON social_docs(search) WHERE search IS NOT NULL;
-- A stale read fails this check and rolls back the entire batch, including revocations.
CREATE TABLE IF NOT EXISTS social_guard (ok INTEGER PRIMARY KEY CONSTRAINT social_fresh CHECK (ok = 1));
CREATE TABLE IF NOT EXISTS social_limits (
  id TEXT PRIMARY KEY,
  value INTEGER NOT NULL,
  expires INTEGER NOT NULL
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS limit_expiry ON social_limits(expires);
