const { Pool } = require('pg');

const pool = new Pool({
    user: 'postgres',
    host: 'localhost',
    database: 'asociacion_db',
    password: '1234',
    port: 5432,
});

async function conectarDB() {
    try {
        const client = await pool.connect();
        console.log('Conectado a PostgreSQL correctamente');
        client.release();
    } catch (err) {
        console.error('Error de conexion:', err);
    }
}

async function query(text, params) {
    const result = await pool.query(text, params);
    return result;
}

module.exports = { pool, conectarDB, query };