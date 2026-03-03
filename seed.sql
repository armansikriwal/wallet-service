CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- Table for assets (e.g., Gold Coins, Reward Points)
CREATE TABLE IF NOT EXISTS assets (
    id VARCHAR(50) PRIMARY KEY,
    name VARCHAR(100) NOT NULL
);

-- Table for accounts (User Wallets, System Wallets)
CREATE TABLE IF NOT EXISTS accounts (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name VARCHAR(100) NOT NULL,
    type VARCHAR(50) NOT NULL CHECK (type IN ('USER', 'SYSTEM')),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP
);

-- Table to keep track of current balances for quick lookups and concurrency control
CREATE TABLE IF NOT EXISTS balances (
    account_id UUID REFERENCES accounts(id),
    asset_id VARCHAR(50) REFERENCES assets(id),
    balance BIGINT NOT NULL DEFAULT 0 CHECK (balance >= 0),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_balances PRIMARY KEY (account_id, asset_id)
);

-- Table for transactions (each API operation creates one transaction)
-- type: MINT, TOP_UP, BONUS, PURCHASE
CREATE TABLE IF NOT EXISTS transactions (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    idempotency_key VARCHAR(255) UNIQUE NOT NULL,
    type VARCHAR(50) NOT NULL CHECK (type IN ('MINT', 'TOP_UP', 'BONUS', 'PURCHASE')),
    description TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP
);

-- Table for double-entry ledger entries (must sum to 0 per transaction)
CREATE TABLE IF NOT EXISTS entries (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    transaction_id UUID REFERENCES transactions(id) ON DELETE CASCADE,
    account_id UUID REFERENCES accounts(id),
    asset_id VARCHAR(50) REFERENCES assets(id),
    amount BIGINT NOT NULL, -- positive for credits(receiving), negative for debits(spending)
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP
);

-- Index for querying user history
CREATE INDEX IF NOT EXISTS idx_entries_account_id ON entries(account_id);

-- Insert initial assets
INSERT INTO assets (id, name) VALUES 
('GOLD_COINS', 'Gold Coins'),
('REWARD_POINTS', 'Reward Points')
ON CONFLICT (id) DO NOTHING;

-- Insert System Accounts
INSERT INTO accounts (id, name, type) VALUES 
('00000000-0000-0000-0000-000000000001', 'System Revenue', 'SYSTEM'),
('00000000-0000-0000-0000-000000000002', 'System Treasury', 'SYSTEM'),
('00000000-0000-0000-0000-000000000000', 'Central Bank', 'SYSTEM') -- The absolute source of minted currency
ON CONFLICT (id) DO NOTHING;

-- Insert User Accounts
INSERT INTO accounts (id, name, type) VALUES 
('11111111-1111-1111-1111-111111111111', 'Alice', 'USER'),
('22222222-2222-2222-2222-222222222222', 'Bob', 'USER')
ON CONFLICT (id) DO NOTHING;

-- To prevent check constraint errors on central bank (which will have negative balance), 
-- we drop the check for Central Bank or just ensure we don't enforce check >= 0 for central bank.
-- Let's drop the check from balances and add a trigger or just ignore inserting the central bank into the balances table.
-- Wait, 'balances' requires CHECK (balance >= 0). To allow Central Bank to go negative, we can remove the global check 
-- and make it conditional.
ALTER TABLE balances DROP CONSTRAINT IF EXISTS balances_balance_check;
ALTER TABLE balances DROP CONSTRAINT IF EXISTS balance_non_negative;
ALTER TABLE balances ADD CONSTRAINT balance_non_negative CHECK (
    account_id = '00000000-0000-0000-0000-000000000000' OR balance >= 0
);

-- Seed Initial MINT Transaction to give Treasury 1,000,000 of each
INSERT INTO transactions (id, idempotency_key, type, description) VALUES
('cccccccc-cccc-cccc-cccc-cccccccccccc', 'mint-initial-supply', 'MINT', 'Minting initial supply')
ON CONFLICT (idempotency_key) DO NOTHING;

-- Entries for Mint
INSERT INTO entries (transaction_id, account_id, asset_id, amount) VALUES
('cccccccc-cccc-cccc-cccc-cccccccccccc', '00000000-0000-0000-0000-000000000002', 'GOLD_COINS', 1000000),
('cccccccc-cccc-cccc-cccc-cccccccccccc', '00000000-0000-0000-0000-000000000000', 'GOLD_COINS', -1000000),
('cccccccc-cccc-cccc-cccc-cccccccccccc', '00000000-0000-0000-0000-000000000002', 'REWARD_POINTS', 1000000),
('cccccccc-cccc-cccc-cccc-cccccccccccc', '00000000-0000-0000-0000-000000000000', 'REWARD_POINTS', -1000000)
ON CONFLICT DO NOTHING;

-- Seed initial balances for Alice and Bob (Top Up from Treasury)
INSERT INTO transactions (id, idempotency_key, type, description) VALUES
('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'seed-topup-alice-1', 'TOP_UP', 'Initial Top-up Alice'),
('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'seed-topup-bob-1', 'TOP_UP', 'Initial Top-up Bob')
ON CONFLICT (idempotency_key) DO NOTHING;

INSERT INTO entries (transaction_id, account_id, asset_id, amount) VALUES
('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', 'GOLD_COINS', 1000),
('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '00000000-0000-0000-0000-000000000002', 'GOLD_COINS', -1000),
('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '22222222-2222-2222-2222-222222222222', 'REWARD_POINTS', 500),
('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '00000000-0000-0000-0000-000000000002', 'REWARD_POINTS', -500)
ON CONFLICT DO NOTHING;

-- Sync the `balances` table to reflect all these entries
INSERT INTO balances (account_id, asset_id, balance)
SELECT account_id, asset_id, SUM(amount)
FROM entries
GROUP BY account_id, asset_id
ON CONFLICT (account_id, asset_id) DO UPDATE
SET balance = EXCLUDED.balance;
