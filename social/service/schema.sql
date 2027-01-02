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
-- One running total of large transferable documents. Triggers keep it in the same transaction,
-- so the capacity guard reads one row. Keep each trigger on one line for the local test loader.
CREATE TABLE IF NOT EXISTS social_usage (id INTEGER PRIMARY KEY, bytes INTEGER NOT NULL);
CREATE TRIGGER IF NOT EXISTS usage_insert AFTER INSERT ON social_docs WHEN substr(NEW.id,1,instr(NEW.id,':')) IN ('media:','evidence:','list:','part:') BEGIN UPDATE social_usage SET bytes=bytes+octet_length(NEW.data) WHERE id=1; END;
CREATE TRIGGER IF NOT EXISTS usage_delete AFTER DELETE ON social_docs WHEN substr(OLD.id,1,instr(OLD.id,':')) IN ('media:','evidence:','list:','part:') BEGIN UPDATE social_usage SET bytes=bytes-octet_length(OLD.data) WHERE id=1; END;
CREATE TRIGGER IF NOT EXISTS usage_update AFTER UPDATE OF data ON social_docs WHEN substr(NEW.id,1,instr(NEW.id,':')) IN ('media:','evidence:','list:','part:') AND octet_length(NEW.data)<>octet_length(OLD.data) BEGIN UPDATE social_usage SET bytes=bytes+octet_length(NEW.data)-octet_length(OLD.data) WHERE id=1; END;
INSERT OR IGNORE INTO social_usage(id,bytes) SELECT 1,COALESCE(SUM(octet_length(data)),0) FROM social_docs WHERE substr(id,1,instr(id,':')) IN ('media:','evidence:','list:','part:');
CREATE TABLE IF NOT EXISTS social_capacity (ok INTEGER PRIMARY KEY CONSTRAINT social_space CHECK (ok = 2));
-- A stale read fails this check and rolls back the entire batch, including revocations.
CREATE TABLE IF NOT EXISTS social_guard (ok INTEGER PRIMARY KEY CONSTRAINT social_fresh CHECK (ok = 1));
CREATE TABLE IF NOT EXISTS social_limits (
  id TEXT PRIMARY KEY,
  value INTEGER NOT NULL,
  expires INTEGER NOT NULL
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS limit_expiry ON social_limits(expires);
