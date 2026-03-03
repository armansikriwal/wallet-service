import { PoolClient } from 'pg';
import { withTransaction } from '../db';
import pool from '../db';

export interface WalletTransactionRequest {
    idempotencyKey: string;
    sourceAccountId?: string;      // Required for PURCHASE
    destinationAccountId?: string; // Required for TOP_UP or BONUS
    assetId: string;
    amount: number;
}

export class WalletService {
    static async executeTransaction(
        type: 'TOP_UP' | 'BONUS' | 'PURCHASE',
        req: WalletTransactionRequest,
        description: string
    ) {
        if (req.amount <= 0) {
            throw new Error('Amount must be positive');
        }

        return withTransaction(async (client) => {
            // 1. Idempotency Check
            const existingTx = await client.query(
                'SELECT id FROM transactions WHERE idempotency_key = $1',
                [req.idempotencyKey]
            );
            if (existingTx.rows.length > 0) {
                return { success: true, message: 'Transaction already processed', transactionId: existingTx.rows[0].id };
            }

            // Determine source and destination based on transaction type
            let fromAccount = req.sourceAccountId;
            let toAccount = req.destinationAccountId;

            const SYSTEM_TREASURY = '00000000-0000-0000-0000-000000000002';
            const SYSTEM_REVENUE = '00000000-0000-0000-0000-000000000001';

            if (type === 'TOP_UP' || type === 'BONUS') {
                fromAccount = SYSTEM_TREASURY;
                toAccount = req.destinationAccountId;
            } else if (type === 'PURCHASE') {
                fromAccount = req.sourceAccountId;
                toAccount = SYSTEM_REVENUE; // Revenue sink for purchases
            }

            if (!fromAccount || !toAccount) {
                throw new Error('Source or Destination account missing based on transaction type');
            }

            // 2. Deadlock avoidance: lock rows in consistent order
            const lockPairs = [
                { accountId: fromAccount, assetId: req.assetId },
                { accountId: toAccount, assetId: req.assetId }
            ].sort((a, b) => {
                if (a.accountId < b.accountId) return -1;
                if (a.accountId > b.accountId) return 1;
                return a.assetId.localeCompare(b.assetId);
            });

            // Acquire row locks sequentially to prevent deadlock
            for (const pair of lockPairs) {
                await client.query(
                    'SELECT balance FROM balances WHERE account_id = $1 AND asset_id = $2 FOR UPDATE',
                    [pair.accountId, pair.assetId]
                );
            }

            // 3. Create Transaction Record
            const txResult = await client.query(
                'INSERT INTO transactions (idempotency_key, type, description) VALUES ($1, $2, $3) RETURNING id',
                [req.idempotencyKey, type, description]
            );
            const txId = txResult.rows[0].id;

            // 4. Create Ledger Entries (Debit and Credit)
            await client.query(
                'INSERT INTO entries (transaction_id, account_id, asset_id, amount) VALUES ($1, $2, $3, $4)',
                [txId, fromAccount, req.assetId, -req.amount]
            );
            await client.query(
                'INSERT INTO entries (transaction_id, account_id, asset_id, amount) VALUES ($1, $2, $3, $4)',
                [txId, toAccount, req.assetId, req.amount]
            );

            // 5. Update Balances natively leveraging CHECK constraint for >= 0
            const updateBalance = async (accountId: string, amount: number) => {
                await client.query(
                    `INSERT INTO balances (account_id, asset_id, balance) 
           VALUES ($1, $2, $3)
           ON CONFLICT (account_id, asset_id)
           DO UPDATE SET balance = balances.balance + $3`,
                    [accountId, req.assetId, amount]
                );
            };

            await updateBalance(fromAccount, -req.amount);
            await updateBalance(toAccount, req.amount);

            return { success: true, transactionId: txId };
        });
    }

    static async getBalance(accountId: string) {
        const result = await pool.query(
            'SELECT asset_id, balance FROM balances WHERE account_id = $1',
            [accountId]
        );
        return result.rows;
    }
}
