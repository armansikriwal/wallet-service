# Internal Wallet Service

Build a wallet service for high-traffic applications using a Double-Entry Ledger System to guarantee data integrity.

## Prerequisites
- Docker & Docker Compose or Node.js & PostgreSQL locally

## Running with Docker (Recommended)

To spin up the database, run migrations/seeds, and start the application in one command:

```bash
docker-compose up --build
```

The service will be available on `http://localhost:3000`.

## Testing the setup

The `seed.sql` script creates a Treasury system account and two users (`Alice` and `Bob`) with starting balances.
Alice `11111111-1111-1111-1111-111111111111` starts with 1000 `GOLD_COINS`.
Bob `22222222-2222-2222-2222-222222222222` starts with 500 `REWARD_POINTS`.

**1. Check Balance of Alice:**
```bash
curl http://localhost:3000/api/wallets/balances/11111111-1111-1111-1111-111111111111
```

**2. Alice makes a Purchase:**
```bash
curl -X POST http://localhost:3000/api/wallets/transactions/purchase \
  -H "Content-Type: application/json" \
  -H "idempotency-key: purchase-uuid-1" \
  -d '{
    "sourceAccountId": "11111111-1111-1111-1111-111111111111",
    "assetId": "GOLD_COINS",
    "amount": 100
  }'
```

**3. Test Idempotency:**
Run the exact same purchase command above again, it will return success but point to the existing processed transaction, protecting Alice from double charging.

## Architecture and Design Decisions

### Tech Stack
- **TypeScript + Node.js (Express)**: Provides strong type safety, quick iterations, and async non-blocking I/O handling for high traffic.
- **PostgreSQL**: Used for strong ACID compliant relational properties. We utilize the raw `pg` library driver to maintain explicit programmatic control of database connections, row-locks (`SELECT ... FOR UPDATE`), and transactions over an ORM abstraction.

### Double-Entry Ledger System
Instead of updating an isolated integer column on a users table, all accounting requires creating an entry in the `entries` table and a corresponding balancing entry where debits and credits must sum to strictly zero across accounts in a given logically grouped `transaction_id`. 
This guarantees money is mathematically not lost and every operation is inherently auditable. We additionally use a materialized-like `balances` table to optimize quick account balance retrieval.

### Concurrency & Deadlock Avoidance Algorithm
- **Row-level locks**: We utilize `SELECT ... FOR UPDATE` prior to creating ledger entries to lock the participant balances safely.
- **Deadlock Avoidance Check**: When simultaneously locking two or more account records, DB deadlocks inherently occur if Transaction A locks account #1 then account #2, while Transaction B simultaneously locks account #2 then account #1. To fundamentally solve this under high load, the wallet service algorithmically sorts account lock requests deterministically (lexicographical sorting of `account_id` + `asset_id`), guaranteeing all parallel transactions acquire locks in the exact same DB order mathematically avoiding deadlocks.

### Negative Balance Prevention
We utilize PostgreSQL constraints natively `CHECK (balance >= 0)`. Concurrently hitting 0 and over-spending will yield a DB exception gracefully caught to reject the request securely.

### Idempotency
To prevent double spending an order due to network retries, all API changes logically demand an `idempotency-key` in headers. We enforce uniqueness directly and natively in the DB `UNIQUE(idempotency_key)`.
