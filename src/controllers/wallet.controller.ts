import { Request, Response } from 'express';
import { WalletService, WalletTransactionRequest } from '../services/wallet.service';

export class WalletController {

    static async topUp(req: Request, res: Response) {
        await WalletController.handleTransaction('TOP_UP', req, res, 'Top-up wallet');
    }

    static async bonus(req: Request, res: Response) {
        await WalletController.handleTransaction('BONUS', req, res, 'Referral or system bonus');
    }

    static async purchase(req: Request, res: Response) {
        await WalletController.handleTransaction('PURCHASE', req, res, 'In-app purchase');
    }

    static async getBalance(req: Request, res: Response): Promise<void> {
        try {
            const accountId = req.params.accountId as string;
            if (!accountId) {
                res.status(400).json({ error: 'accountId is required' });
                return;
            }
            const balances = await WalletService.getBalance(accountId);
            res.status(200).json({ accountId, balances });
        } catch (error: any) {
            console.error(error);
            res.status(500).json({ error: 'Internal server error' });
        }
    }

    private static async handleTransaction(
        type: 'TOP_UP' | 'BONUS' | 'PURCHASE',
        req: Request,
        res: Response,
        description: string
    ): Promise<void> {
        try {
            const idempotencyKey = req.headers['idempotency-key'] as string;
            if (!idempotencyKey) {
                res.status(400).json({ error: 'idempotency-key header is required' });
                return;
            }

            const txReq: WalletTransactionRequest = {
                ...req.body,
                idempotencyKey,
            };

            try {
                const result = await WalletService.executeTransaction(type, txReq, description);
                res.status(type === 'PURCHASE' ? 200 : 201).json(result);
            } catch (error: any) {
                if (error.code === '23514') { // PostgreSQL code for check constraint violation
                    res.status(400).json({ error: 'Insufficient balance' });
                    return;
                }
                if (error.message.includes('missing')) {
                    res.status(400).json({ error: error.message });
                    return;
                }
                throw error;
            }
        } catch (error: any) {
            console.error(`[${type}] Error:`, error);
            res.status(500).json({ error: 'Internal server error' });
        }
    }
}
