# Sistema Web de Control Financiero y Cuotas de Asociación

Aplicación web para la administración financiera de una asociación civil. 
Gestiona cuotas mensuales, cargos extraordinarios, pagos con parcialidades, 
egresos operativos y cortes de caja por rango de fechas, con control de 
acceso por roles (RBAC) y aislamiento de datos entre miembros.

Proyecto integrador de 7° semestre - Ingeniería en Sistemas Computacionales.

## Características

- Autenticación con sesiones y contraseñas cifradas con BCrypt
- Dos roles: Administrador (acceso total) y Miembro (solo lectura de sus datos)
- Gestión de miembros con registro de nuevos socios
- Cargos mensuales y extraordinarios con estatus automático (PENDIENTE, PARCIAL, LIQUIDADO)
- Pagos con parcialidades y trazabilidad inmutable
- Registro de egresos con descuento inmediato del fondo acumulado
- Corte de caja parametrizado por rango de fechas con exportación a CSV
- Portal del miembro con estado de cuenta personalizado
- Arquitectura en capas: Frontend (HTML/CSS/JS), Backend (Node.js + Express), Persistencia (PostgreSQL)

## Tecnologías

| Capa | Tecnología |
|------|------------|
| Frontend | HTML5, CSS3, JavaScript vanilla |
| Backend | Node.js, Express, express-session, bcryptjs |
| Base de datos | PostgreSQL 18 |
| Driver BD | pg |

## Requisitos

- Node.js 18 o superior
- PostgreSQL 14 o superior
- pgAdmin 4 (opcional, para gestionar la base de datos)

## Instalación

1. Clonar el repositorio:
   ```bash
   git clone https://github.com/tu-usuario/AsociacionInterface.git
   cd AsociacionInterface
