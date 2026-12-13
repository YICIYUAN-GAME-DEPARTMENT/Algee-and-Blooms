-- Cloudflare D1 Schema v3 游玩与评分事件表
CREATE TABLE IF NOT EXISTS telemetry_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  event_id TEXT NOT NULL UNIQUE,
  schema_version INTEGER NOT NULL DEFAULT 3,
  event_name TEXT NOT NULL,
  ts TEXT NOT NULL,
  session_id TEXT NOT NULL,
  install_id TEXT NOT NULL,
  attempt_id TEXT NOT NULL DEFAULT '',
  generator_version INTEGER NOT NULL DEFAULT 0,
  mode TEXT NOT NULL DEFAULT '',
  seed INTEGER NOT NULL DEFAULT 0,
  tier TEXT NOT NULL DEFAULT '',
  algorithm_score INTEGER,
  player_score INTEGER,
  steps INTEGER,
  result TEXT NOT NULL DEFAULT '',
  payload_json TEXT NOT NULL,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

CREATE INDEX IF NOT EXISTS idx_telemetry_event_ts ON telemetry_events(event_name, ts);
CREATE INDEX IF NOT EXISTS idx_telemetry_attempt ON telemetry_events(attempt_id);
CREATE INDEX IF NOT EXISTS idx_telemetry_seed_tier ON telemetry_events(generator_version, tier, seed);

-- 按 seed + tier 汇总玩家主观评分与通关表现
CREATE VIEW IF NOT EXISTS v_ratings_summary AS
SELECT
  s.generator_version,
  s.tier,
  s.seed,
  s.algorithm_score,
  COUNT(DISTINCT s.attempt_id) AS attempts,
  SUM(CASE WHEN e.result = 'win' THEN 1 ELSE 0 END) AS wins,
  ROUND(AVG(CASE WHEN e.result = 'win' THEN e.steps END), 2) AS avg_win_steps,
  ROUND(AVG(CASE WHEN r.player_score >= 0 THEN r.player_score END), 2) AS avg_player_score,
  COUNT(CASE WHEN r.player_score >= 0 THEN 1 END) AS rating_count
FROM telemetry_events s
LEFT JOIN telemetry_events e
  ON e.attempt_id = s.attempt_id AND e.event_name = 'level_end'
LEFT JOIN telemetry_events r
  ON r.attempt_id = s.attempt_id AND r.event_name = 'rating_submitted'
WHERE s.event_name = 'level_start' AND s.mode = 'generated'
GROUP BY s.generator_version, s.tier, s.seed, s.algorithm_score;
