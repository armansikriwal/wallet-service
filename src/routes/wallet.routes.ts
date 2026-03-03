import { Router } from 'express';
import { WalletController } from '../controllers/wallet.controller';

const router = Router();

router.post('/transactions/top-up', WalletController.topUp);
router.post('/transactions/bonus', WalletController.bonus);
router.post('/transactions/purchase', WalletController.purchase);
router.get('/balances/:accountId', WalletController.getBalance);

export default router;
