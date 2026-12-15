-- SISTEMA DE CONTROL FINANCIERO - ASOCIACIÓN CIVIL
-- PostgreSQL con Triggers y Stored Procedures
-- 1. TABLA usuarios

CREATE TABLE usuarios (
    id_usuario SERIAL PRIMARY KEY,
    numero_socio VARCHAR(20) UNIQUE,
    nombre_completo VARCHAR(120) NOT NULL,
    correo VARCHAR(100) UNIQUE NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    rol VARCHAR(10) NOT NULL CHECK (rol IN ('ADMIN','MIEMBRO')),
    cuota_mensual_base DECIMAL(10,2) DEFAULT 0.00,
    activo BOOLEAN DEFAULT TRUE,
    fecha_registro TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- 2. TABLA cargos

CREATE TABLE cargos (
    id_cargo SERIAL PRIMARY KEY,
    id_usuario INT NOT NULL REFERENCES usuarios(id_usuario),
    tipo_cargo VARCHAR(20) NOT NULL CHECK (tipo_cargo IN ('CUOTA_MENSUAL','EXTRAORDINARIO')),
    concepto VARCHAR(150) NOT NULL,
    periodo_mes SMALLINT CHECK (periodo_mes BETWEEN 1 AND 12),
    periodo_anio SMALLINT,
    monto_total DECIMAL(10,2) NOT NULL,
    monto_pagado DECIMAL(10,2) DEFAULT 0.00,
    saldo_pendiente DECIMAL(10,2) NOT NULL,
    estatus VARCHAR(15) NOT NULL CHECK (estatus IN ('PENDIENTE','PARCIAL','LIQUIDADO')),
    fecha_emision DATE NOT NULL DEFAULT CURRENT_DATE,
    fecha_vencimiento DATE
);

-- 3. TABLA pagos

CREATE TABLE pagos (
    id_pago SERIAL PRIMARY KEY,
    id_usuario INT NOT NULL REFERENCES usuarios(id_usuario),
    registrado_por INT NOT NULL REFERENCES usuarios(id_usuario),
    fecha_pago TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    monto_total_recibido DECIMAL(10,2) NOT NULL,
    metodo_pago VARCHAR(20) NOT NULL CHECK (metodo_pago IN ('EFECTIVO','TRANSFERENCIA','TARJETA')),
    referencia VARCHAR(80)
);

-- 4. TABLA detalle_pagos
CREATE TABLE detalle_pagos (
    id_detalle SERIAL PRIMARY KEY,
    id_pago INT NOT NULL REFERENCES pagos(id_pago),
    id_cargo INT NOT NULL REFERENCES cargos(id_cargo),
    monto_abonado DECIMAL(10,2) NOT NULL
);

-- 5. TABLA egresos
CREATE TABLE egresos (
    id_egreso SERIAL PRIMARY KEY,
    registrado_por INT NOT NULL REFERENCES usuarios(id_usuario),
    concepto VARCHAR(150) NOT NULL,
    categoria VARCHAR(60) NOT NULL,
    monto DECIMAL(10,2) NOT NULL,
    fecha_egreso TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    comprobante_ref VARCHAR(100)
);

-- TRIGGER 1: Auto-actualizar estatus del cargo
-- Cuando se inserta un detalle de pago, recalcula automáticamente
-- el monto_pagado, saldo_pendiente y estatus del cargo
CREATE OR REPLACE FUNCTION fn_actualizar_cargo_tras_abono()
RETURNS TRIGGER AS $$
DECLARE
    v_monto_total DECIMAL(10,2);
    v_nuevo_pagado DECIMAL(10,2);
    v_nuevo_saldo DECIMAL(10,2);
    v_nuevo_estatus VARCHAR(15);
BEGIN
    -- Obtener el monto_total del cargo
    SELECT monto_total INTO v_monto_total
    FROM cargos WHERE id_cargo = NEW.id_cargo;

    -- Recalcular montos sumando todos los abonos del cargo
    SELECT COALESCE(SUM(monto_abonado), 0) INTO v_nuevo_pagado
    FROM detalle_pagos WHERE id_cargo = NEW.id_cargo;

    v_nuevo_saldo := v_monto_total - v_nuevo_pagado;

    -- Determinar estatus automáticamente
    IF v_nuevo_pagado >= v_monto_total THEN
        v_nuevo_estatus := 'LIQUIDADO';
    ELSIF v_nuevo_pagado > 0 THEN
        v_nuevo_estatus := 'PARCIAL';
    ELSE
        v_nuevo_estatus := 'PENDIENTE';
    END IF;

    -- Actualizar el cargo
    UPDATE cargos SET
        monto_pagado = v_nuevo_pagado,
        saldo_pendiente = v_nuevo_saldo,
        estatus = v_nuevo_estatus
    WHERE id_cargo = NEW.id_cargo;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_actualizar_cargo
    AFTER INSERT ON detalle_pagos
    FOR EACH ROW
    EXECUTE FUNCTION fn_actualizar_cargo_tras_abono();

--  TRIGGER 2: Validar que el abono no exceda el saldo
-- Previene que se abone más de lo que se debe
CREATE OR REPLACE FUNCTION fn_validar_monto_abono()
RETURNS TRIGGER AS $$
DECLARE
    v_saldo_pendiente DECIMAL(10,2);
    v_total_abonado DECIMAL(10,2);
BEGIN
    -- Obtener saldo pendiente actual del cargo
    SELECT saldo_pendiente INTO v_saldo_pendiente
    FROM cargos WHERE id_cargo = NEW.id_cargo;

    -- Sumar abonos ya registrados (excluyendo el actual si es UPDATE)
    SELECT COALESCE(SUM(monto_abonado), 0) INTO v_total_abonado
    FROM detalle_pagos WHERE id_cargo = NEW.id_cargo;

    -- Validar que no exceda
    IF (v_total_abonado + NEW.monto_abonado) > (SELECT monto_total FROM cargos WHERE id_cargo = NEW.id_cargo) THEN
        RAISE EXCEPTION 'El abono excede el saldo pendiente del cargo. Saldo disponible: %', v_saldo_pendiente;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_validar_abono
    BEFORE INSERT ON detalle_pagos
    FOR EACH ROW
    EXECUTE FUNCTION fn_validar_monto_abono();


-- STORED PROCEDURE 1: Generar corte de caja
-- Calcula saldo inicial, ingresos, egresos y saldo final

CREATE OR REPLACE PROCEDURE sp_corte_caja(
    p_fecha_inicio DATE,
    p_fecha_fin DATE,
    OUT p_saldo_inicial DECIMAL(10,2),
    OUT p_ingresos_periodo DECIMAL(10,2),
    OUT p_egresos_periodo DECIMAL(10,2),
    OUT p_saldo_final DECIMAL(10,2)
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_saldo_previo_ingresos DECIMAL(10,2);
    v_saldo_previo_egresos DECIMAL(10,2);
BEGIN
    -- Saldo inicial: ingresos - egresos ANTES del periodo
    SELECT COALESCE(SUM(monto_total_recibido), 0) INTO v_saldo_previo_ingresos
    FROM pagos WHERE DATE(fecha_pago) < p_fecha_inicio;

    SELECT COALESCE(SUM(monto), 0) INTO v_saldo_previo_egresos
    FROM egresos WHERE DATE(fecha_egreso) < p_fecha_inicio;

    p_saldo_inicial := v_saldo_previo_ingresos - v_saldo_previo_egresos;

    -- Ingresos del periodo
    SELECT COALESCE(SUM(monto_total_recibido), 0) INTO p_ingresos_periodo
    FROM pagos WHERE DATE(fecha_pago) BETWEEN p_fecha_inicio AND p_fecha_fin;

    -- Egresos del periodo
    SELECT COALESCE(SUM(monto), 0) INTO p_egresos_periodo
    FROM egresos WHERE DATE(fecha_egreso) BETWEEN p_fecha_inicio AND p_fecha_fin;

    -- Saldo final
    p_saldo_final := p_saldo_inicial + p_ingresos_periodo - p_egresos_periodo;
END;
$$;

-- STORED PROCEDURE 2: Calcular saldo acumulado global
CREATE OR REPLACE FUNCTION fn_saldo_acumulado()
RETURNS DECIMAL(10,2)
LANGUAGE plpgsql
AS $$
DECLARE
    v_total_ingresos DECIMAL(10,2);
    v_total_egresos DECIMAL(10,2);
BEGIN
    SELECT COALESCE(SUM(monto_total_recibido), 0) INTO v_total_ingresos FROM pagos;
    SELECT COALESCE(SUM(monto), 0) INTO v_total_egresos FROM egresos;
    RETURN v_total_ingresos - v_total_egresos;
END;
$$;

-- STORED PROCEDURE 3: Generar cargos mensuales masivos
-- Crea la cuota mensual para todos los miembros activos
CREATE OR REPLACE PROCEDURE sp_generar_cuotas_mensuales(
    p_mes SMALLINT,
    p_anio SMALLINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_usuario RECORD;
    v_concepto VARCHAR(150);
    v_cantidad INT := 0;
BEGIN
    v_concepto := 'Cuota Ordinaria ' || 
        CASE p_mes
            WHEN 1 THEN 'Enero' WHEN 2 THEN 'Febrero' WHEN 3 THEN 'Marzo'
            WHEN 4 THEN 'Abril' WHEN 5 THEN 'Mayo' WHEN 6 THEN 'Junio'
            WHEN 7 THEN 'Julio' WHEN 8 THEN 'Agosto' WHEN 9 THEN 'Septiembre'
            WHEN 10 THEN 'Octubre' WHEN 11 THEN 'Noviembre' WHEN 12 THEN 'Diciembre'
        END || ' ' || p_anio;

    FOR v_usuario IN 
        SELECT id_usuario, cuota_mensual_base 
        FROM usuarios 
        WHERE rol = 'MIEMBRO' AND activo = TRUE
    LOOP
        -- Evitar duplicados
        IF NOT EXISTS (
            SELECT 1 FROM cargos 
            WHERE id_usuario = v_usuario.id_usuario 
            AND periodo_mes = p_mes 
            AND periodo_anio = p_anio
            AND tipo_cargo = 'CUOTA_MENSUAL'
        ) THEN
            INSERT INTO cargos (
                id_usuario, tipo_cargo, concepto, periodo_mes, periodo_anio,
                monto_total, saldo_pendiente, estatus, fecha_emision
            ) VALUES (
                v_usuario.id_usuario, 'CUOTA_MENSUAL', v_concepto,
                p_mes, p_anio, v_usuario.cuota_mensual_base,
                v_usuario.cuota_mensual_base, 'PENDIENTE', CURRENT_DATE
            );
            v_cantidad := v_cantidad + 1;
        END IF;
    END LOOP;

    RAISE NOTICE 'Se generaron % cuotas mensuales para %/%', v_cantidad, p_mes, p_anio;
END;
$$;

-- DATOS SEMILLA (SEEDERS)
INSERT INTO usuarios (numero_socio, nombre_completo, correo, password_hash, rol, cuota_mensual_base)
VALUES 
(NULL, 'Administrador General', 'admin@asociacion.com', '$2a$10$DmhD8Y8w0PIVfufpE498TuRm5SubNoHb8rn6WUusSrP/xCWJfHaA2', 'ADMIN', 0.00),
('SOC-001', 'Juan Pérez López', 'juan@mail.com', '$2a$10$c1iGFO4w9JLA4K7/7YMG6e6FBpuJil4hW/m4e.bCePj0JrAvyIasi', 'MIEMBRO', 500.00),
('SOC-002', 'María García Ruiz', 'maria@mail.com', '$2a$10$c1iGFO4w9JLA4K7/7YMG6e6FBpuJil4hW/m4e.bCePj0JrAvyIasi', 'MIEMBRO', 500.00);

INSERT INTO cargos (id_usuario, tipo_cargo, concepto, periodo_mes, periodo_anio, monto_total, monto_pagado, saldo_pendiente, estatus, fecha_emision)
VALUES
(2, 'CUOTA_MENSUAL', 'Cuota Ordinaria Diciembre 2026', 12, 2026, 500.00, 0.00, 500.00, 'PENDIENTE', '2026-12-01'),
(2, 'EXTRAORDINARIO', 'Cooperación Evento Anual', NULL, NULL, 1000.00, 500.00, 500.00, 'PARCIAL', '2026-11-15'),
(3, 'CUOTA_MENSUAL', 'Cuota Ordinaria Diciembre 2026', 12, 2026, 500.00, 500.00, 0.00, 'LIQUIDADO', '2026-12-01');

INSERT INTO pagos (id_usuario, registrado_por, fecha_pago, monto_total_recibido, metodo_pago, referencia)
VALUES
(2, 1, '2026-11-20 10:30:00', 500.00, 'TRANSFERENCIA', 'TRF-0001'),
(3, 1, '2026-12-02 09:15:00', 500.00, 'EFECTIVO', NULL);

INSERT INTO detalle_pagos (id_pago, id_cargo, monto_abonado)
VALUES
(1, 2, 500.00),
(2, 3, 500.00);

INSERT INTO egresos (registrado_por, concepto, categoria, monto, fecha_egreso, comprobante_ref)
VALUES
(1, 'Pago de luz sede', 'Servicios', 1200.00, '2026-11-25 14:00:00', 'FAC-12345'),
(1, 'Papelería oficina', 'Papelería', 350.00, '2026-12-03 11:00:00', 'NOTA-987');

-- VERIFICACIÓN

SELECT 'Tablas creadas' AS estado;
SELECT 'Triggers instalados' AS estado;
SELECT 'Stored Procedures instalados' AS estado;
SELECT correo, password_hash FROM usuarios;
SELECT fn_saldo_acumulado() AS saldo_global;