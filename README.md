# Distribución de Trabajo

Plataforma de CEINFES para planear la asignación mensual de horas de cada
colaborador entre proyectos ("la Sábana") y seguir su ejecución: grilla tipo
Excel con autoguardado, tablero de tareas con circuito de revisión, registro
diario de horas reales, mesa de ayuda, gobernanza del portafolio, reportes
exportables y auditoría completa.

## Stack

| Capa | Tecnología |
|---|---|
| Frontend | React 19 + TypeScript + Vite |
| UI | TailwindCSS v4 + shadcn/ui (Radix) |
| Grilla | react-data-grid |
| Estado servidor | TanStack Query |
| Estado UI | Zustand |
| Gráficos | Recharts |
| Exportar | write-excel-file (Excel), @react-pdf/renderer (PDF) |
| Backend | Supabase (Postgres, Auth, RLS, Realtime, Edge Functions, pg_cron) |
| Correo y calendario | Microsoft Graph |
| Hosting | Cloudflare Pages |

## Módulos

1. **Dashboard** — mes activo, capacidad, sobreasignaciones, planeado vs. ejecutado.
2. **Sábana** (`/distribucion`) — grilla proyectos (y subproyectos) × personas, autoguardado, semáforo verde/amarillo/rojo, actividades y comentarios por celda.
3. **Tareas** — tablero kanban y backlog estilo Azure DevOps Boards, con entrega a revisión (horas reales + revisor) y devolución con motivo.
4. **Cronograma** — Gantt de tareas y calendario de horas por día, por persona.
5. **Proyectos** — portafolio durable: subproyectos, fases, equipo, gerente, presupuesto y gastos.
6. **Mesa de ayuda** — tickets que llegan por correo, repartidos por Coordinador y Administrador.
7. **Gobernanza** — ejecución presupuestal por gestor y pipeline comercial (Doble Diamante).
8. **Reportes** — resumen ejecutivo, gráficos, exportar a Excel/PDF.
9. **Registro diario** — formulario por enlace de correo para las horas reales del día, con reuniones de Outlook sugeridas.
10. **Meses** — crear, duplicar, liberar al equipo, cerrar, archivar, versiones restaurables (solo Administrador).
11. **Historial** — auditoría completa de cambios (solo Administrador).
12. **Configuración** — empresa, usuarios, invitaciones, tarifas, bandeja de correos, recordatorio de tiempos.

El equipo de cada mes no se administra a mano: lo dictan las cuentas activas.

## Roles

- **Administrador**: todo, incluida gestión de usuarios, meses, tarifas y auditoría.
- **Gestor**: reparte horas y actividades, gestiona proyectos y tareas mientras el mes esté abierto.
- **Coordinador**: supervisa el trabajo del equipo y reparte los tickets de la mesa de ayuda; no toca horas ni meses.
- **Estratega**: solo Gobernanza.
- **Analista**: ve la planeación del equipo y gestiona únicamente sus propias tareas; no edita horas ni ve costos.

La seguridad real vive en las políticas RLS de `supabase/migrations/`, no en
la UI — el frontend solo oculta acciones que el backend rechazaría de todos
modos (ver `docs/ARQUITECTURA.md`).

## Empezar

```bash
npm install
cp .env.example .env   # completar con tu proyecto Supabase
npm run dev
```

Guía completa de puesta en marcha (crear el proyecto Supabase, aplicar
migraciones, bootstrap del primer administrador, desplegar en Cloudflare
Pages): [`docs/INSTALACION.md`](docs/INSTALACION.md).

Documentación completa del proyecto (módulos, reglas de negocio,
convenciones para extenderlo): [`docs/DOCUMENTACION.md`](docs/DOCUMENTACION.md).

Arquitectura, modelo de datos y permisos:
[`docs/ARQUITECTURA.md`](docs/ARQUITECTURA.md).

## Scripts

| Comando | Qué hace |
|---|---|
| `npm run dev` | Servidor de desarrollo |
| `npm run build` | Type-check + build de producción |
| `npm run preview` | Sirve el build de producción localmente |
| `npm run lint` | Lint (oxlint) |

## Línea gráfica

Sistema de diseño compartido con Experia (`Experia-Design-System.md`),
implementado como variables CSS en `src/index.css` con modo claro/oscuro.
Paleta de marca CEINFES:

- Naranja `#EC671A` — primario
- Morado Formación `#5E4F9C` — acento
- Azul Pensamiento `#3A5BA7`
- Verde Transformación `#024B4E`

Los colores de estado de la grilla (verde/amarillo/rojo) son un set
semántico aparte, elegido para no confundirse con los tonos de marca.
