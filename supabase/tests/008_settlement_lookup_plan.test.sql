-- ─── Issue #445: Settlement lookup query-plan check ──────────────────
--
-- Checks how the `network` filter in `public_dashboard_stats` (migration 009)
-- interacts with the partial index `idx_sessions_status_updated`
-- (`ON sessions (status, updated_at DESC) WHERE status = 'closed'`, migration 008).
--
-- Run against a disposable local PostgreSQL / Supabase database with
-- migrations applied:
--   psql -v ON_ERROR_STOP=1 "$SUPABASE_DB_URL" \
--     -f supabase/tests/008_settlement_lookup_plan.test.sql
--
-- Everything runs inside a single transaction and rolls back cleanly.

\set ON_ERROR_STOP on

BEGIN;

INSERT INTO sessions (
  channel_id,
  payee,
  payer,
  cumulative_amount,
  status,
  channel_contract,
  network,
  updated_at,
  settlement_tx_hash,
  voucher_count
)
SELECT
  '__plan_probe_' || g,
  'G_PAYEE_' || (g % 5),
  'G_PAYER_' || (g % 10),
  (g * 100)::numeric(20, 7),
  CASE
    WHEN g % 10 = 0 THEN 'open'
    WHEN g % 10 = 1 THEN 'closing'
    ELSE 'closed'
  END,
  'C_CONTRACT',
  CASE
    WHEN g % 5 = 0 THEN 'mainnet'
    ELSE 'testnet'
  END,
  NOW() - ((5000 - g) || ' seconds')::interval,
  CASE
    WHEN g % 10 >= 2 AND g % 20 <> 2 THEN 'tx_' || g
    ELSE NULL
  END,
  g % 25
FROM generate_series(1, 5000) AS g;

ANALYZE sessions;

-- 1. Representative EXPLAIN for the latest-settlement lateral lookup:
EXPLAIN (ANALYZE, BUFFERS)
SELECT settlement_tx_hash, updated_at
FROM sessions
WHERE status = 'closed'
  AND settlement_tx_hash IS NOT NULL
  AND network = 'mainnet'
ORDER BY updated_at DESC
LIMIT 1;

-- 2. Representative EXPLAIN for the full per-network dashboard view:
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM public_dashboard_stats;

-- 3. Verify the planner uses idx_sessions_status_updated with a post-index
--    Filter on network (since network is not part of the index key).
DO $$
DECLARE
  v_plan text := '';
  v_line text;
BEGIN
  FOR v_line IN
    EXPLAIN (FORMAT TEXT)
    SELECT settlement_tx_hash, updated_at
    FROM sessions
    WHERE status = 'closed'
      AND settlement_tx_hash IS NOT NULL
      AND network = 'mainnet'
    ORDER BY updated_at DESC
    LIMIT 1
  LOOP
    v_plan := v_plan || v_line || E'\n';
  END LOOP;

  ASSERT v_plan LIKE '%idx_sessions_status_updated%',
    format('Expected idx_sessions_status_updated in plan, got:%s%s', E'\n', v_plan);
  ASSERT v_plan LIKE '%Filter:%network%',
    format('Expected post-index network filter in plan, got:%s%s', E'\n', v_plan);

  RAISE NOTICE 'Settlement lookup query-plan check verified:%s%s', E'\n', v_plan;
END $$;

ROLLBACK;
