# Documentación — Distribución de Trabajo

Documento único de referencia del proyecto: qué hace, cómo está construido,
cómo se opera y qué reglas de negocio están codificadas dónde.

Complementos (no repiten lo que hay aquí, lo amplían):

- [`ARQUITECTURA.md`](ARQUITECTURA.md) — modelo de datos (ERD), RLS y RPCs.
- [`INSTALACION.md`](INSTALACION.md) — puesta en marcha paso a paso.
- [`MICROSOFT_365.md`](MICROSOFT_365.md) — app registration para correo y calendario.
- [`PLAN_BOT_TIEMPOS.md`](PLAN_BOT_TIEMPOS.md) — diseño del registro diario de tiempos.
- [`../README.md`](../README.md) — resumen corto para quien llega al repo.

---

## 1. Qué es

Plataforma de CEINFES para planificar cuántas horas dedica cada colaborador a
cada proyecto, mes a mes, y seguir la ejecución de ese plan. Sustituye la
sábana de Excel que se llevaba a mano: una grilla proyectos × personas con
autoguardado ("la Sábana"), y alrededor de ella el tablero de tareas con
circuito de revisión, el cronograma, el registro diario de horas reales, la
mesa de ayuda, la gobernanza del portafolio, los reportes y la auditoría.

La unidad de planeación es el **mes**: el equipo de cada mes, sus horas y sus
tareas pertenecen a un mes concreto. Los **proyectos**, en cambio, son
durables y atraviesan los meses.

## 2. Stack

| Capa | Tecnología |
|---|---|
| Frontend | React 19 + TypeScript + Vite |
| UI | TailwindCSS v4 + shadcn/ui (Radix) |
| Grilla | react-data-grid |
| Estado servidor | TanStack Query |
| Estado UI | Zustand |
| Formularios | react-hook-form + zod |
| Editor de texto | Tiptap |
| Gráficos | Recharts |
| Exportar | write-excel-file (Excel), @react-pdf/renderer (PDF) |
| Backend | Supabase (Postgres, Auth, RLS, Realtime, Storage, Edge Functions, pg_cron) |
| Correo y calendario | Microsoft Graph (app registration en Entra ID) |
| Hosting | Cloudflare Pages |

Scripts: `npm run dev`, `npm run build` (type-check + build),
`npm run preview`, `npm run lint` (oxlint). No hay suite de pruebas
automatizadas: `npm run build` es la verificación.

## 3. Estructura del repositorio

```
src/
  routes/            ProtectedRoute, RoleRoute, router.tsx (rutas lazy)
  app/providers.tsx  QueryClientProvider, TooltipProvider, Toaster
  components/ui/     primitivas shadcn
  components/shared/ AppShell, MonthSwitcher, ConfirmDialog, NoActiveMonth…
  stores/            sessionStore, activeMonthStore, onboardingStore
  lib/               supabaseClient, roles, navigation, theme, utils
  types/             database.types.ts (tipos del esquema + alias de enums)
  features/<módulo>/
    api/         llamadas a Supabase
    hooks/       TanStack Query (queries y mutaciones)
    components/
    lib/         helpers puros del módulo
    pages/
supabase/
  migrations/        esquema, RLS, triggers, vistas y RPCs (en orden)
  functions/         Edge Functions (Deno)
  *.sql              scripts operativos de una sola vez (cargas, diagnósticos)
docs/
```

Cada módulo de negocio es una carpeta en `src/features/`. La convención
`api / hooks / components / pages` se respeta en todos: la capa `api` no
conoce React, los `hooks` envuelven TanStack Query, y las páginas no llaman
a Supabase directamente.

`src/lib/navigation.ts` es la fuente única del menú: la barra lateral, los
títulos del encabezado y el recorrido de bienvenida leen de ahí.

## 4. Conceptos centrales

### 4.1 El mes activo

El mes activo es contexto global de trabajo (como el workspace activo en
Notion o Airtable), no un parámetro de la URL. Vive en `activeMonthStore`
(zustand + `persist` en localStorage) y se cambia desde el `MonthSwitcher`
del encabezado. Dashboard, Sábana, Tareas, Cronograma y Reportes operan
sobre él.

Para los procesos automáticos (recordatorio diario, tickets) el servidor
tiene su propia regla de "mes vigente" (`current_work_month`), porque no
puede preguntarle a un navegador cuál tiene seleccionado.

### 4.2 Cuentas y personas son cosas distintas

`profiles` son las cuentas que inician sesión. `people` es el equipo de un
mes: filas que se repiten mes a mes. **`people.profile_id`** es el puente
entre ambos, y es lo que hace posible la regla "cada quien ve lo suyo".

Un índice único `(month_id, profile_id)` impide vincular la misma cuenta a
dos personas del mismo mes: si ocurriera, "mis tareas" devolvería dos filas
y las horas se contarían dos veces.

**No existe un módulo para administrar el equipo.** Mantener un roster a mano
era llevar dos listas de las mismas personas. Hoy el equipo lo dictan las
cuentas:

| Qué | Dónde se hace |
|---|---|
| Alta | Activar la cuenta en *Configuración › Usuarios*. El trigger `profile_syncs_person` le crea la fila en todos los meses **abiertos**, ya vinculada y con las horas por defecto del mes. |
| Baja | Desactivar la cuenta: la persona queda `inactivo` en los meses abiertos, sin borrar su historial. |
| Nombre y cargo | En la cuenta (`profiles.job_title`); baja a `people` de los meses abiertos. Los meses cerrados conservan el cargo que la persona tenía entonces. |
| Horas disponibles | En la fila "Disponible" de la Sábana, editable en línea. Son del mes (vacaciones, medio tiempo). Cambiar las horas por defecto de un mes las propaga a quien no tenga un valor propio. |
| Tarifas | *Configuración › Tarifas* (solo Administrador), por persona y mes. |

Un mes nuevo arranca con el equipo puesto: `seed_month_people` copia las
personas activas del mes más reciente **y** suma cualquier cuenta activa que
no tenga fila. Es idempotente, y el botón "Traer el equipo" de la Sábana
llama a la misma función para un mes que haya quedado vacío.

### 4.3 Qué es por mes y qué no

| Por mes (`month_id`) | Durable |
|---|---|
| `people` (equipo del mes), `allocations` (celdas de horas), `activities`, `tasks`, `task_assignees`, `person_rates`, `month_snapshots` | `projects`, `project_lines` (subproyectos), `project_phases`, `project_managers`, `project_members` |

Un proyecto es **una sola fila** que atraviesa los meses. Que un proyecto
"esté en la sábana" de un mes no se guarda en ningún lado: es derivado — está
si tiene celdas (`allocations`) en ese mes. Agregarlo al mes es crearle
celdas; **quitarlo del mes** (menú de la fila en la Sábana) es borrarlas, lo
que se lleva por cascada sus actividades y comentarios de ese mes, pero no
toca el proyecto ni sus otros meses. Eliminar un proyecto sí lo saca de
todos los meses.

**Subproyectos.** Todo proyecto tiene al menos un subproyecto
(`project_lines`); el trigger `project_creates_default_line` crea el primero
con el mismo nombre del proyecto, y otro trigger impide borrar el último.
Cada fila de la Sábana es **proyecto + subproyecto**: un proyecto con tres
subproyectos ocupa tres filas, con sus propias horas por persona, pero sigue
siendo un solo proyecto (un gerente, un presupuesto, un tablero).

**Proyectos archivados** no aparecen en la Sábana de ningún mes ni en los
menús para agregarlos; sus horas, tareas e historial se conservan.

### 4.4 Ciclo de vida de un mes

Estado: `abierto` → `cerrado` → `archivado`.

- **abierto**: Gestores y Administradores editan con normalidad.
- **cerrado**: solo el Administrador escribe (`can_write_month()`). Las
  tareas se siguen trabajando: cerrar congela las horas, no el trabajo.
- **archivado**: solo lectura salvo Administrador.

Además del estado, dos marcas independientes:

- **Planeación lista** — cada Gestor marca su casilla
  (`month_gestor_checks`, vía `set_gestor_check`) cuando terminó de repartir;
  el Administrador ve en *Meses* quién confirmó y quién falta.
- **Liberación** (`months.released_at`). Un mes nace *en preparación*: lo ven
  Administrador y Gestores, pero **ningún Analista** — ni el mes en el
  selector, ni sus tareas, ni sus horas (`is_month_released` en las
  políticas). Cuando la sábana está lista, el Administrador la **libera al
  equipo** desde el menú del mes, lo que además encola un correo de aviso a
  Gestores y Analistas. Se puede volver a preparación.

Todo el ciclo de vida (crear, duplicar, editar, cerrar, archivar, liberar,
eliminar) es exclusivo del Administrador.

### 4.5 Horas: planeadas y reales

| Nivel | Tabla | Qué es |
|---|---|---|
| Celda de la Sábana | `allocations.hours` | Horas **planeadas** oficiales de una persona en un proyecto/subproyecto ese mes |
| Desglose de una celda | `activities.hours` | El encargo concreto; un trigger suma las actividades en la celda |
| Entrega de una tarea | `task_time_reports` → `tasks.completed_hours` | Horas **reales** que reporta quien entrega |
| Registro diario | `daily_time_logs` | Horas **reales** del día por proyecto, incluidas reuniones y trabajo sin tarea |

Si una celda tiene actividades, su total deja de editarse a mano: pasa a ser
la suma de sus actividades (`sync_allocation_hours_from_activities`). Si se
queda sin actividades, vuelve a 0 y a ser editable.

Lo real nunca reescribe lo planeado: mover una tarjeta o registrar el día no
cambia la Sábana. Se cruzan al leer (vista `planeado_vs_ejecutado`, panel
"Planeado vs. ejecutado" del Dashboard).

## 5. Módulos

### 5.1 Dashboard (`/dashboard`)

KPIs del mes activo, medidor de utilización, lista de atención
(sobreasignaciones y personas sin carga), proyectos con más horas, panel
"Planeado vs. ejecutado" y últimos cambios registrados en auditoría.

### 5.2 Sábana (`/distribucion`)

La grilla proyectos × personas, corazón de la app. (La ruta conserva el
nombre viejo para no romper enlaces guardados.)

- Autoguardado optimista por celda: se pinta el valor de inmediato y se
  revierte solo si Supabase rechaza el cambio.
- Las filas se derivan del cache de TanStack Query, no de un estado local
  paralelo: Total, Diferencia y color de estado se recalculan en el render
  siguiente.
- Semáforo verde / amarillo / rojo según horas asignadas vs. disponibles.
- Copiar/pegar bloques multi-celda desde Excel (TSV) con un handler propio.
- Realtime: las ediciones de otros usuarios aparecen sin recargar.
- Cada celda abre su detalle: **actividades** (título, descripción, fase,
  fecha y horas) y **comentarios**.
- Menú de fila: limpiar horas (deja la fila en 0), quitar el proyecto del mes,
  agregar subproyecto. Menú "Agregar proyecto" con el portafolio activo y un
  grupo aparte para los emergentes.

**Quién ocupa columna.** Solo el Analista: Gestor, Coordinador, Estratega y
Administrador dirigen el trabajo, no lo ejecutan, así que su tiempo no se
reparte ni suma capacidad en el Dashboard. El criterio vive en
`usePlanningExclusions`, que usan la grilla y el Dashboard para no
contradecirse. Una fila sin cuenta vinculada no se excluye.

### 5.3 Tareas (`/tareas`)

Tablero y backlog de work items del mes activo, con el vocabulario de Azure
DevOps Boards. Detalle en la [sección 6](#6-módulo-tareas).

### 5.4 Cronograma (`/cronograma`)

El trabajo de una persona sobre el eje del tiempo. Detalle en la
[sección 7](#7-módulo-cronograma).

### 5.5 Proyectos (`/proyectos`)

Todos los proyectos, de todos los meses. Arriba los que uno gestiona; abajo
los que solo consulta. El detalle de un proyecto reúne fases (con fechas y
presupuesto), subproyectos, equipo, gerente, tareas, y — para Gestor y
Administrador — presupuesto, gastos y costo (`v_project_cost`).

**Tres categorías.** `proyecto` es el portafolio; `institucional` agrupa
bloques que no son un proyecto (vacaciones, formación, reuniones) y Reportes
puede excluirlos; `emergente` es trabajo que apareció sin estar planeado: se
navega separado (tarjeta propia en Proyectos, grupo propio en la Sábana) y sus
tareas no pasan por revisión.

### 5.6 Mesa de ayuda (`/tickets`) — Coordinador y Administrador

Un correo a la cuenta de soporte se convierte en ticket:

1. Alguien con correo `@ceinfes.com` escribe a soporte; la cuenta reenvía al
   webhook `email-to-task`, que crea la tarjeta **sin dueño** y responde con
   el número de ticket.
2. Coordinadores y Administradores reciben el aviso y lo **asignan** a
   cualquier persona activa del equipo de ese mes.
3. Al pasarlo a *Completada*, el solicitante recibe el correo de cierre; si
   responde, el ticket se reabre con su comentario.

Un ticket es una `task` con número (`ticket_number`), en un proyecto
contenedor fijo ("Soporte Tecnología", apuntado en
`settings.support_project_id`) y en el mes que devuelve
`resolve_ticket_target`. La bandeja no filtra por mes.

### 5.7 Gobernanza (`/gobernanza`) — Estratega y Administrador

Vista ejecutiva del portafolio, con tablas propias (`estratega_*`) que se
cruzan con el resto por `profile_id`:

- **Gestores**: ejecución presupuestal por gestor mes a mes (presupuestado vs.
  ejecutado) y entregables pendientes. Semáforo: verde ≥90 %, amarillo
  70–89 %, rojo <70 %, azul si se pasó del presupuesto.
- **Pipeline**: cada iniciativa comercial por las fases del Doble Diamante;
  el avance lo mueve solo el checklist de entregables.
- **Cronograma**: las iniciativas contra su fecha comprometida de salida.

### 5.8 Reportes (`/reportes`)

Resumen ejecutivo con gráficos (horas por proyecto, por gerente, ranking de
carga) y exportación a Excel y PDF. Se apoya en las vistas
`v_person_month_totals`, `v_project_month_totals` y `v_manager_month_totals`.

### 5.9 Registro diario (`/registro/:token`)

Formulario de 30 segundos para registrar las horas reales del día, abierto
desde el enlace del recordatorio por correo. **No pide iniciar sesión**: el
token del enlace hace de credencial, con alcance de una persona y un día
(Edge Function `time-log`). Llega con las reuniones de Outlook del día ya
sugeridas (`graph-calendar-sync`; de las reuniones privadas solo se guarda la
duración). La hora, los días, la zona horaria y los roles excluidos del
recordatorio se configuran en *Configuración › Registro de tiempos*.

### 5.10 Meses (`/meses`) — solo Administrador

Crear, duplicar, cerrar, archivar, liberar y eliminar meses (ver
[4.4](#44-ciclo-de-vida-de-un-mes)). **Duplicar** copia el equipo (con sus
tarifas) y el reparto de horas del mes de origen; no copia tareas, que se
quedan en su mes. **Nuevo mes** (sin origen) arranca con el equipo armado y
sin horas. Cada mes admite **snapshots**: checkpoints restaurables de su
equipo, tarifas y reparto de horas.

### 5.11 Historial (`/historial`) — solo Administrador

Auditoría completa: una fila por campo modificado, con quién, cuándo y los
valores anterior y nuevo.

### 5.12 Configuración (`/configuracion`) — solo Administrador

Datos de la empresa, horas por defecto, usuarios (rol, cargo, activo),
invitaciones, tarifas, bandeja de salida de correos y registro de tiempos.

---

## 6. Módulo Tareas

Seguimiento de trabajo del mes con la estructura de Azure DevOps Boards.
Vive en `src/features/tasks/` y se apoya en `tasks` y `task_assignees`.

### 6.1 Modelo del work item

| Campo | Descripción |
|---|---|
| `work_item_type` | `epica`, `historia`, `tarea`, `bug` |
| `status` | `pendiente`, `en_progreso`, `en_revision`, `bloqueada`, `completada` |
| `priority` | `1` crítica … `4` baja (misma escala de Azure DevOps) |
| `project_id` / `phase_id` | Proyecto (obligatorio) y fase opcional |
| `task_assignees` | Responsables (una tarea admite varios) |
| `parent_task_id` | Jerarquía épica → historia → tarea (opcional) |
| `tags` | Etiquetas libres, `text[]` |
| `estimated_hours` / `completed_hours` | Planeado y real acumulado |
| `start_date` / `due_date` | Rango de fechas — es lo que dibuja el Gantt |
| `board_order` | Posición dentro de su columna |
| `started_at` / `completed_at` | Marcas de flujo, las sella el servidor |
| `current_reviewer_person_id`, `submitted_*`, `reviewed_*`, `returned_count` | Circuito de revisión |
| `ticket_number`, `requester_email` | Solo en tickets de la mesa de ayuda |

### 6.2 Las dos vistas

**Tablero** — cinco columnas en el orden del flujo: Por hacer → En progreso →
En revisión → Bloqueada → Completada. Las tarjetas se arrastran entre
columnas y dentro de una misma columna.

**La columna depende de quién mira.** Una tarea entregada (`en_revision`) se
pinta en la columna **Por hacer de quien la revisa**, con el distintivo
"Por revisar". Quien la entregó la sigue viendo en "En revisión". Al
arrastrarla, quien revisa traduce: a "Completada" es aprobar; a otra columna
es devolverla (suma `returned_count`).

**Backlog** — la misma información como lista ordenada por prioridad. El
estado se cambia desde el select de cada fila.

Ambas comparten filtros: texto, proyecto, persona y tipo.

### 6.2.1 De actividad de la sábana a tarea

Las actividades que Gestor/Administrador desglosan en una celda de la Sábana
**son** el encargo de trabajo: al crearlas, el trigger `activity_syncs_task`
genera la tarea equivalente, asignada a la persona de esa celda, con la
descripción como título, las horas como `estimated_hours` y la fecha como
`start_date`/`due_date`.

La actividad manda y la tarea es su cara operativa: editar la actividad
sincroniza título, horas, fecha y fase; borrarla borra la tarea **solo si
nadie la trabajó** (sigue en `pendiente` y sin comentarios). El estado NO se
sincroniza al revés: mover la tarjeta no cambia las horas repartidas.

### 6.2.2 Entregar exige horas reales y revisor

Mover una tarjeta a *En revisión* abre el diálogo de entrega; el cambio de
estado lo hace el RPC `submit_task_for_review` junto con el reporte de horas
reales y el revisor elegido — un solo acto. El trigger del circuito rechaza un
`en_revision` que llegue por otra vía cuando el reporte es obligatorio. Cada
entrega deja su fila en `task_time_reports` (`round` 1 = entrega inicial, 2+ =
cada reproceso), y `tasks.completed_hours` guarda el acumulado.

- **Quién reporta horas** (`task_requires_time_report`): el Analista sobre
  tareas que **no creó él**.
- **Quién pasa por revisión** (`task_requires_review`): el Analista, salvo que
  la tarea o el proyecto sean suyos, o el proyecto sea `emergente`.
- El revisor puede ser cualquier persona del equipo; si no es del proyecto,
  el diálogo ofrece inscribirlo. Gestor y Administrador cierran directo.

### 6.2.3 Devolver exige motivo

Sacar una entrega de revisión sin cerrarla es **devolverla**, y pasa por el
RPC `return_task_for_rework`: el motivo entra como comentario y el estado
cambia en el mismo acto. Excepción: que **quien entregó** retire su propia
entrega no pide motivo.

### 6.2.4 Quién ve qué tarea

`tasks_select_scoped` recorta por rol:

| Rol | Ve |
|---|---|
| Administrador | todo |
| Coordinador | lo mismo que un Gestor, más todos los tickets |
| Gestor | las tareas de los proyectos que **gerencia**, más las que creó, las que tiene asignadas y las que le toca o le tocó revisar |
| Analista | solo lo asignado a él, lo que creó y lo que le toca revisar, y solo si el mes está liberado |

Ser **miembro** de un proyecto no abre el trabajo ajeno: la pertenencia
sirve para asignar, no para mirar.

Para **borrar** manda la autoría (`tasks_delete_write`): el Analista borra lo
que creó, el Gestor lo suyo y lo de los proyectos que gerencia, el
Administrador cualquiera. Tener la tarea asignada no habilita el borrado.

El tablero del Gestor abre en **"Mis tareas"**; "Todo lo de mis proyectos"
está a un clic.

### 6.3 Decisiones de implementación

- **Arrastre nativo HTML5** en vez de una librería de drag & drop.
- **`board_order` es `numeric`**: soltar entre dos tarjetas calcula el punto
  medio, así que reordenar es un solo UPDATE. Las nuevas entran al final con
  un hueco de 1000.
- **Movimiento optimista**: la tarjeta vuelve sola a su sitio si RLS rechaza
  el cambio.
- **`started_at` / `completed_at` los fija el servidor**
  (`tasks_track_status_timestamps`).
- **Realtime** sobre `tasks`.
- **Crear un proyecto sin salir del diálogo**: el desplegable de proyecto
  termina con "+ Crear proyecto nuevo". Los analistas pueden crear proyectos
  pero no editarlos ni eliminarlos.
- **Borrar un padre no borra los hijos** (`on delete set null`).

### 6.4 Límites conocidos

- El arrastre HTML5 **no funciona con teclado**; la tarjeta se abre con Enter
  o Espacio y el estado se cambia desde el detalle o el backlog.
- La UI impide que una tarjeta sea su propio padre, pero no detecta ciclos
  más largos. La jerarquía solo agrupa visualmente.
- Duplicar un mes **no** copia tareas, y los snapshots no las incluyen.
- **Borrar un mes borra sus tareas** (`tasks.month_id` ON DELETE CASCADE). Es
  la operación más destructiva de la plataforma; el trigger
  `month_delete_guard` la frena si el mes tiene tarjetas y dice cuántas.

---

## 7. Módulo Cronograma

El trabajo de **una persona** sobre el eje del tiempo. Vive en
`src/features/schedule/` y no tiene tablas propias.

### 7.1 Las dos pestañas

**Gantt de tareas** — una barra por work item entre `start_date` y
`due_date`, con el color de su proyecto. Marca hoy, atenúa lo completado y
avisa los cruces de fechas de entrega. Las tareas **sin fechas** se listan
aparte.

**Calendario de horas** — rejilla proyecto × día con las horas de las
actividades, más totales por día, por proyecto y del período. Al hacer clic
en una celda se abre el registro de ese día.

### 7.2 De quién es el cronograma

Por defecto, el propio (resuelto con `people.profile_id`); cualquiera puede
elegir a otra persona del equipo en el selector, y RLS decide qué ve de ella.
Registrar tiempo desde el calendario es de Gestor y Administrador
(`canLogOwnTime`); el Analista registra sus horas reales por el registro
diario y la entrega de cada tarea.

### 7.3 El eje temporal se deriva de los datos

`months` guarda un **nombre de texto**, no un rango de fechas. El eje se
calcula con las fechas de tareas y actividades y, si no hay ninguna, cae al
mes natural en curso.

### 7.4 Registrar tiempo en el calendario cambia la Sábana

El calendario escribe en `activities`, y el trigger
`sync_allocation_hours_from_activities` mantiene
`allocations.hours = suma de sus actividades`. Queda en auditoría.

---

## 8. Roles y seguridad

### 8.1 Los cinco roles

| Rol | Qué hace | Módulos |
|---|---|---|
| **Administrador** | Todo: usuarios, auditoría, ciclo de vida de los meses, tarifas, escritura sobre meses cerrados | Todos |
| **Gestor** | Reparte horas y actividades, gestiona proyectos y tareas **mientras el mes esté abierto**; marca su planeación lista | Dashboard, Tareas, Cronograma, Proyectos, Sábana, Reportes |
| **Coordinador** | Supervisa el trabajo del equipo como un Gestor y reparte los tickets; **no** toca horas, meses ni tarifas | Los del Gestor (lectura en planeación) + Mesa de ayuda |
| **Estratega** | Gobierna el portafolio | Solo Gobernanza |
| **Analista** | Ejecuta: ve la planeación del equipo, gestiona solo sus propias tareas, entrega con horas reales; no ve costos | Dashboard, Tareas, Cronograma, Proyectos, Sábana (lectura), Reportes |

> El rol **Analista de Tecnología** existió hasta noviembre de 2026 y se
> retiró (`*_quitar_analista_tecnologia.sql`). El valor sigue en el enum
> `app_role` porque Postgres no permite quitarlo, pero un CHECK impide
> asignarlo y `is_analista_tecnologia()` devuelve siempre false.

Las listas de roles por módulo viven en `src/lib/roles.ts`
(`TEAM_WIDE_ROLES`, `TICKET_ROLES`, `GOBERNANZA_ROLES`) y se declaran en
positivo: agregar un rol obliga a decidir qué ve.

### 8.2 Dónde vive la seguridad

**En las políticas RLS de `supabase/migrations/`, no en el frontend.**
`RoleRoute` y los predicados de `lib/roles.ts` (cada uno documenta su espejo
SQL) solo ocultan acciones que el backend rechazaría de todos modos.

Funciones `security definer` que usan las políticas:

| Función | Qué verifica |
|---|---|
| `is_admin()` | rol `administrador` |
| `is_gestor_or_admin()` | rol `administrador` o `gestor` |
| `is_coordinador()` / `can_assign_tickets()` | Coordinador / Coordinador o Administrador |
| `sees_gobernanza()` | Estratega o Administrador |
| `is_analista_role()` | rol `analista` — quien solo escribe lo suyo |
| `is_month_locked(month_id)` | el mes no está `abierto` |
| `is_month_released(month_id)` | el mes ya se liberó al equipo |
| `can_write_month(month_id)` | admin siempre; gestor solo si el mes sigue abierto |
| `can_write_own_work(month_id, person_id)` | analista + mes abierto + la fila es suya |
| `is_own_person(person_id)` | esa fila del equipo tiene `profile_id = auth.uid()` |
| `is_project_manager(project_id)` | el usuario gerencia ese proyecto |
| `is_task_assignee(task_id)` | el usuario es responsable de esa tarea |

El detalle por tabla está en [`ARQUITECTURA.md`](ARQUITECTURA.md#roles-y-rls).

### 8.3 Alta de usuarios

El trigger `handle_new_user` crea todo perfil nuevo como `analista`, sin
mirar el rol del payload de registro: nadie puede auto-asignarse
`administrador`. El primer administrador se promueve a mano por SQL (ver
[`INSTALACION.md`](INSTALACION.md)); después, las cuentas se crean desde
*Configuración › Invitaciones*, que usa la Edge Function `invite-user`. El
trigger `guard_profile_privileged_columns` impide que alguien que no sea
administrador cambie `role` o `is_active`.

## 9. Auditoría

`audit_row_change()` es un trigger genérico (`security definer`) sobre las
tablas de negocio (`months`, `people`, `projects`, `project_managers`,
`tasks`, `task_assignees`, `allocations`, `activities`…):

- En `UPDATE`, escribe **una fila por campo que cambió**.
- En `INSERT` / `DELETE`, escribe una fila con el estado completo.

`audit_logs.record_id` **no** es una foreign key a propósito: el historial
debe sobrevivir al borrado de la fila original.

## 10. RPCs principales

- **`create_month_from_previous(source_month_id, new_name)`** — duplica un
  mes: equipo (con `profile_id` y tarifas) y reparto de horas por proyecto y
  subproyecto, de forma atómica. No copia tareas, comentarios ni auditoría.
- **`seed_month_people(month_id)`** — arma el equipo de un mes vacío.
- **`create_month_snapshot` / `restore_month_snapshot`** — checkpoint `jsonb`
  del equipo, las tarifas y el reparto de horas. Restaurar corrige en sitio
  y repone lo que falte, pero **no borra**: las celdas que sobran quedan en 0.
- **`submit_task_for_review` / `return_task_for_rework`** — circuito de
  revisión (sección 6.2.2 y 6.2.3).
- **`set_gestor_check`** — la casilla "planeación lista" de cada Gestor.
- **`log_daily_time`** — reemplaza en bloque el registro diario de una
  persona en un día, con sus validaciones (tope de 24 h, proyecto del mes,
  subproyecto del proyecto).

## 11. Correo y automatizaciones

- **Bandeja de salida.** Ningún trigger manda correo: encolan una fila en
  `public.outbox` y la Edge Function `outbox-worker` la envía por Microsoft
  Graph desde el buzón corporativo, con hasta 5 reintentos. pg_cron la
  dispara cada minuto. Así un proveedor lento nunca frena una transacción.
  Se revisa desde *Configuración › Bandeja de salida*.
- **Correos que salen hoy**: ticket recibido y cerrado, mes liberado,
  revisor asignado, recordatorio diario de tiempos.
- **Recordatorio diario.** pg_cron llama cada 15 minutos a
  `daily-time-request`, que pregunta a la base si toca (`time_request_due()`)
  y encola un correo por persona con su enlace de registro. Antes sincroniza
  los calendarios (`graph-calendar-sync`).
- **Edge Functions**: `invite-user`, `email-to-task`, `outbox-worker`,
  `daily-time-request`, `graph-calendar-sync`, `time-log`.

Puesta en marcha de Microsoft 365: [`MICROSOFT_365.md`](MICROSOFT_365.md).

## 12. Convenciones para extender el proyecto

1. **Un módulo nuevo = una carpeta en `src/features/`** con
   `api / hooks / components / pages`. La página no llama a Supabase
   directamente.
2. **Ruta nueva**: entrada `lazy` en `src/routes/router.tsx` (helper
   `lazyPage`, que recarga una vez si el chunk quedó obsoleto tras un
   despliegue) y entrada en `src/lib/navigation.ts` con su `description` y
   `tips` para el recorrido de bienvenida.
3. **Cambio de esquema = migración nueva** en `supabase/migrations/`, nunca
   editar una ya aplicada. Después, reflejar el cambio en
   `src/types/database.types.ts`. Ojo: `create or replace function` con una
   firma distinta **crea una sobrecarga** en vez de reemplazar; hay que
   `drop` la vieja.
4. **Toda tabla nueva**: `enable row level security`, `revoke all … from
   anon`, políticas explícitas, y trigger de auditoría si su historial
   importa.
5. **Permisos**: la política RLS es la regla; `lib/roles.ts` es el espejo
   para no mostrar botones que fallarían.
6. **Correos**: encolar en `outbox`, nunca llamar a un servicio externo desde
   un trigger.
7. **Cuando un trigger crea o borra filas relacionadas** (subproyecto por
   defecto, tarea de una actividad), invalidar también esas queries en el
   frontend: la mutación no se entera.
8. **Colores**: variables CSS de `src/index.css`, que implementa el sistema
   de diseño de Experia (`Experia-Design-System.md`). Nunca un hex dentro de
   un componente. La paleta de marca y los colores de estado (`success` /
   `warning` / `danger`) no se mezclan. Gráficas con `--viz-1..8`.
9. **Cargas y correcciones de datos** de un mes concreto van como script en
   la raíz de `supabase/` (no en `migrations/`), se corren una vez por el SQL
   Editor y validan antes de escribir (ver `cargue_diciembre_2026.sql`).

## 13. Despliegue

Frontend en Cloudflare Pages (`npm run build` → `dist`), backend en Supabase
hosteado. El SPA routing lo resuelve `wrangler.jsonc`
(`assets.not_found_handling: "single-page-application"`); **no** usar
`public/_redirects`. Procedimiento completo en
[`INSTALACION.md`](INSTALACION.md).

- Migraciones: `supabase db push` (o pegarlas en orden en el SQL Editor). Se
  escriben y revisan a mano sin `supabase start` (no hay Docker), así que
  conviene probarlas primero contra un proyecto de prueba.
- Edge Functions: `supabase functions deploy <nombre>` después de cambiarlas.
- El badge de versión (`BuildInfoBadge`) muestra el commit y la hora del
  build, para confirmar qué versión está sirviendo Cloudflare.
