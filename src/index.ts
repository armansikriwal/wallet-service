import express from 'express';
import walletRoutes from './routes/wallet.routes';
import pool from './db';

const app = express();
app.use(express.json());

app.use('/api/wallets', walletRoutes);

// Healthcheck
app.get('/health', async (req, res) => {
    try {
        await pool.query('SELECT 1');
        res.status(200).json({ status: 'ok', database: 'connected' });
    } catch (error) {
        res.status(500).json({ status: 'error', database: 'disconnected' });
    }
});

const PORT = process.env.PORT || 3000;

app.listen(PORT, () => {
    console.log(`Wallet service running on port ${PORT}`);
});
