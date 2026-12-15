const express = require('express');
const router = express.Router();
const { query, pool } = require('../config/db');
const bcrypt = require('bcryptjs');

// POST /api/login
router.post('/login', async (req, res) => {
    const { correo, password } = req.body;
    try {
        const result = await query(
            'SELECT id_usuario, nombre_completo, correo, password_hash, rol, numero_socio FROM usuarios WHERE correo = $1 AND activo = true',
            [correo]
        );
        if (result.rows.length === 0) {
            return res.status(401).json({ error: 'Usuario no encontrado' });
        }
        const usuario = result.rows[0];
        const passwordValida = await bcrypt.compare(password, usuario.password_hash);
        if (!passwordValida) {
            return res.status(401).json({ error: 'Contraseña incorrecta' });
        }
        req.session.usuario = {
            id: usuario.id_usuario,
            nombre: usuario.nombre_completo,
            rol: usuario.rol,
            numero_socio: usuario.numero_socio
        };
        res.json({
            success: true,
            rol: usuario.rol,
            redirect: usuario.rol === 'ADMIN' ? '/dashboard_admin.html' : '/portal_miembro.html'
        });
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error en el servidor' });
    }
});

// GET /api/logout
router.get('/logout', (req, res) => {
    req.session.destroy();
    res.redirect('/login.html?logout=1');
});

// GET /api/miembros
router.get('/miembros', async (req, res) => {
    try {
        const result = await query('SELECT * FROM usuarios ORDER BY id_usuario');
        res.json(result.rows);
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener miembros' });
    }
});

// POST /api/miembros
router.post('/miembros', async (req, res) => {
    const { numero_socio, nombre_completo, correo, password, cuota_mensual_base } = req.body;
    try {
        const password_hash = await bcrypt.hash(password, 10);
        await query(
            `INSERT INTO usuarios (numero_socio, nombre_completo, correo, password_hash, rol, cuota_mensual_base, activo)
             VALUES ($1, $2, $3, $4, 'MIEMBRO', $5, true)`,
            [numero_socio, nombre_completo, correo, password_hash, cuota_mensual_base]
        );
        res.json({ success: true });
    } catch (err) {
        console.error(err);
        if (err.code === '23505') {
            res.status(400).json({ error: 'El numero de socio o correo ya existe' });
        } else {
            res.status(500).json({ error: 'Error al registrar miembro' });
        }
    }
});

// GET /api/cargos
router.get('/cargos', async (req, res) => {
    try {
        const result = await query(
            `SELECT c.*, u.nombre_completo FROM cargos c JOIN usuarios u ON c.id_usuario = u.id_usuario ORDER BY c.id_cargo DESC`
        );
        res.json(result.rows);
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener cargos' });
    }
});

// GET /api/cargos-pendientes/:idUsuario
router.get('/cargos-pendientes/:idUsuario', async (req, res) => {
    try {
        const result = await query(
            'SELECT * FROM cargos WHERE id_usuario = $1 AND estatus IN ($2, $3) ORDER BY fecha_emision DESC',
            [req.params.idUsuario, 'PENDIENTE', 'PARCIAL']
        );
        res.json(result.rows);
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener cargos pendientes' });
    }
});

// POST /api/cargos
router.post('/cargos', async (req, res) => {
    const { id_usuario, tipo_cargo, concepto, periodo_mes, periodo_anio, monto_total } = req.body;
    try {
        await query(
            `INSERT INTO cargos (id_usuario, tipo_cargo, concepto, periodo_mes, periodo_anio, monto_total, saldo_pendiente, estatus, fecha_emision)
             VALUES ($1, $2, $3, $4, $5, $6, $6, 'PENDIENTE', CURRENT_DATE)`,
            [id_usuario, tipo_cargo, concepto, periodo_mes, periodo_anio, monto_total]
        );
        res.json({ success: true });
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al generar cargo' });
    }
});

// POST /api/generar-cuotas  (usa SP sp_generar_cuotas_mensuales)
router.post('/generar-cuotas', async (req, res) => {
    const { mes, anio } = req.body;
    if (!req.session.usuario) {
        return res.status(401).json({ error: 'No hay sesion activa' });
    }
    try {
        await query('CALL sp_generar_cuotas_mensuales($1, $2)', [mes, anio]);
        res.json({ success: true, mensaje: `Cuotas generadas para ${mes}/${anio}` });
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al generar cuotas' });
    }
});

// GET /api/pagos
router.get('/pagos', async (req, res) => {
    try {
        const result = await query(
            `SELECT p.*, u.nombre_completo FROM pagos p JOIN usuarios u ON p.id_usuario = u.id_usuario ORDER BY p.fecha_pago DESC`
        );
        res.json(result.rows);
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener pagos' });
    }
});

// POST /api/pagos  (el UPDATE del cargo lo hace el trigger trg_actualizar_cargo)
router.post('/pagos', async (req, res) => {
    const { id_usuario, monto_total_recibido, metodo_pago, referencia, detalles } = req.body;
    const registrado_por = req.session.usuario?.id;
    if (!registrado_por) {
        return res.status(401).json({ error: 'No hay sesion activa' });
    }
    const client = await pool.connect();
    try {
        await client.query('BEGIN');
        const pagoResult = await client.query(
            `INSERT INTO pagos (id_usuario, registrado_por, monto_total_recibido, metodo_pago, referencia)
             VALUES ($1, $2, $3, $4, $5) RETURNING id_pago`,
            [id_usuario, registrado_por, monto_total_recibido, metodo_pago, referencia]
        );
        const id_pago = pagoResult.rows[0].id_pago;

        for (const detalle of detalles) {
            await client.query(
                `INSERT INTO detalle_pagos (id_pago, id_cargo, monto_abonado)
                 VALUES ($1, $2, $3)`,
                [id_pago, detalle.id_cargo, detalle.monto_abonado]
            );
        }

        await client.query('COMMIT');
        res.json({ success: true, id_pago });
    } catch (err) {
        await client.query('ROLLBACK');
        console.error(err);
        res.status(400).json({ error: err.message || 'Error al registrar pago' });
    } finally {
        client.release();
    }
});

// GET /api/egresos
router.get('/egresos', async (req, res) => {
    try {
        const result = await query('SELECT * FROM egresos ORDER BY fecha_egreso DESC');
        res.json(result.rows);
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener egresos' });
    }
});

// POST /api/egresos
router.post('/egresos', async (req, res) => {
    const { concepto, categoria, monto, comprobante_ref } = req.body;
    const registrado_por = req.session.usuario?.id;
    if (!registrado_por) {
        return res.status(401).json({ error: 'No hay sesion activa' });
    }
    try {
        await query(
            `INSERT INTO egresos (registrado_por, concepto, categoria, monto, comprobante_ref)
             VALUES ($1, $2, $3, $4, $5)`,
            [registrado_por, concepto, categoria, monto, comprobante_ref]
        );
        res.json({ success: true });
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al registrar egreso' });
    }
});

// DELETE /api/egresos/:id  (el log lo hace el trigger trg_log_eliminar_egreso)
router.delete('/egresos/:id', async (req, res) => {
    try {
        await query('DELETE FROM egresos WHERE id_egreso = $1', [req.params.id]);
        res.json({ success: true });
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al eliminar egreso' });
    }
});

// GET /api/corte-caja  (usa SP sp_corte_caja)
router.get('/corte-caja', async (req, res) => {
    const { fecha_inicio, fecha_fin } = req.query;
    try {
        const totalesResult = await query(
            `SELECT * FROM sp_corte_caja($1::date, $2::date)`,
            [fecha_inicio, fecha_fin]
        );
        const totales = totalesResult.rows[0] || {};

        const ingresosResult = await query(
            `SELECT p.fecha_pago, u.nombre_completo, c.concepto, dp.monto_abonado, p.metodo_pago
             FROM detalle_pagos dp
             JOIN pagos p ON dp.id_pago = p.id_pago
             JOIN cargos c ON dp.id_cargo = c.id_cargo
             JOIN usuarios u ON p.id_usuario = u.id_usuario
             WHERE DATE(p.fecha_pago) BETWEEN $1 AND $2
             ORDER BY p.fecha_pago DESC`,
            [fecha_inicio, fecha_fin]
        );

        const egresosResult = await query(
            `SELECT fecha_egreso, concepto, categoria, monto
             FROM egresos
             WHERE DATE(fecha_egreso) BETWEEN $1 AND $2
             ORDER BY fecha_egreso DESC`,
            [fecha_inicio, fecha_fin]
        );

        res.json({
            saldo_inicial: parseFloat(totales.p_saldo_inicial) || 0,
            ingresos_periodo: parseFloat(totales.p_ingresos_periodo) || 0,
            egresos_periodo: parseFloat(totales.p_egresos_periodo) || 0,
            saldo_final: parseFloat(totales.p_saldo_final) || 0,
            detalle_ingresos: ingresosResult.rows,
            detalle_egresos: egresosResult.rows
        });
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al generar corte de caja' });
    }
});

// GET /api/saldo-global  (usa FUNCTION fn_saldo_acumulado)
router.get('/saldo-global', async (req, res) => {
    try {
        const result = await query('SELECT fn_saldo_acumulado() AS saldo');
        res.json({ saldo: parseFloat(result.rows[0].saldo) });
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener saldo global' });
    }
});

// GET /api/saldo-miembro/:id  (usa FUNCTION fn_saldo_miembro)
router.get('/saldo-miembro/:id', async (req, res) => {
    try {
        const result = await query('SELECT * FROM fn_saldo_miembro($1)', [req.params.id]);
        res.json(result.rows[0] || null);
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener saldo del miembro' });
    }
});

// GET /api/mi-usuario
router.get('/mi-usuario', (req, res) => {
    if (!req.session.usuario) {
        return res.status(401).json({ error: 'No hay sesion activa' });
    }
    res.json(req.session.usuario);
});

// GET /api/mis-cargos
router.get('/mis-cargos', async (req, res) => {
    if (!req.session.usuario) {
        return res.status(401).json({ error: 'No hay sesion activa' });
    }
    try {
        const result = await query(
            'SELECT * FROM cargos WHERE id_usuario = $1 ORDER BY fecha_emision DESC',
            [req.session.usuario.id]
        );
        res.json(result.rows);
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener cargos' });
    }
});

// GET /api/mis-pagos
router.get('/mis-pagos', async (req, res) => {
    if (!req.session.usuario) {
        return res.status(401).json({ error: 'No hay sesion activa' });
    }
    try {
        const result = await query(
            'SELECT * FROM pagos WHERE id_usuario = $1 ORDER BY fecha_pago DESC',
            [req.session.usuario.id]
        );
        res.json(result.rows);
    } catch (err) {
        console.error(err);
        res.status(500).json({ error: 'Error al obtener pagos' });
    }
});

module.exports = router;