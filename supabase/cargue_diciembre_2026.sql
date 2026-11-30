-- =============================================================================
-- CARGA MANUAL — Diciembre 2026, tomada de "Diciembre 2026.xlsx"
-- =============================================================================
-- NO ES UNA MIGRACIÓN: es carga de datos de un mes concreto. Vive fuera de
-- supabase/migrations/ para que `supabase db push` no la toque. Se ejecuta
-- UNA VEZ, a mano, por el SQL Editor.
--
-- ANTES DE CORRERLO
--   1. Aplicar la migración 20261130100000_quitar_analista_tecnologia.sql
--      (desactiva a Deicy; si el mes se crea antes, nace con ella adentro).
--   2. Crear el mes DESDE LA APP: Meses › Nuevo mes (NO "Duplicar"), con el
--      nombre exacto "Diciembre 1 - 31" y 173 horas por persona. Tiene que
--      ser desde la app porque al nacer el mes la base arma su equipo
--      (`seed_month_people`) y eso exige una sesión de Administrador, que el
--      SQL Editor no tiene.
--   3. Correr este script. Al final muestra una verificación; si cuadra,
--      COMMIT; si no, ROLLBACK y no queda nada a medias.
--   4. Liberar el mes desde la app (menú del mes › Liberar al equipo). Eso
--      manda el correo de aviso al equipo, por eso no se hace desde acá.
--
-- DECISIONES CONFIRMADAS CON EL USUARIO
--   · Todos los proyectos de la hoja se crean NUEVOS, aunque ya exista uno
--     con el mismo nombre: empiezan de cero. Los proyectos viejos se
--     ARCHIVAN (salvo "Soporte Tecnología", el contenedor de la mesa de
--     ayuda, que los tickets necesitan). Archivar no borra nada: horas,
--     tareas e historial de los meses anteriores quedan intactos.
--   · "Aprendizaje Digital" es UN proyecto con 3 subproyectos: GENIA
--     Impulsa / Construye / Trasciende Saber 11°.
--   · "Vaccaiones" se corrige a "Vacaciones". El resto de nombres, tal cual.
--   · Categorías: Vacaciones, Despedida de año, Reuniones de equipo,
--     Jornadas de formación, Tiempo de formación y Licencia de cumpleaños son
--     'institucional'. Todo lo demás, Desafíos incluidos, es 'proyecto'. No
--     hay emergentes.
--   · Fase: solo las filas que la traen en la hoja; las demás, sin fase.
--   · Fecha: se saca del texto, por ejemplo "(4-Dic)", al campo fecha y se
--     quita de la descripción. Con varias fechas, una sola actividad con la
--     ÚLTIMA: "Construcción MP5 - Dic 2 … MP8 - Dic 14" queda como
--     "Construcción: MP5, MP6, MP7, MP8" con fecha 14-dic. Vacaciones,
--     formación y licencia van sin fecha.
--   · Despedida de año y Reuniones de equipo no traen texto: la descripción
--     es el nombre del proyecto.
--   · Proyectos sin horas (Ecosistema Conceptos 10, Ecosistema Saber 11,
--     Escuela de padres, Iniciativa cuidadores, Desafío Ecosistema Martes de
--     Prueba) igual aparecen en la sábana, en 0.
--   · Cada actividad genera su tarjeta en el tablero de esa persona (lo hace
--     solo el trigger activity_syncs_task), institucionales incluidas.
--   · Personas: Paola = Andrea Albornoz, Mafe = María Fernanda,
--     Sebastián = Sebas. Las 7 columnas de la hoja son los 7 analistas.
--   · Gerentes: Katherine Bustos (Aprendizaje Digital); Andrea Buitrago
--     (Ecosistema Conceptos 10, Pensar 2027, Ecosistema Saber 11, Desafío
--     orientación vocacional, Uppe evaluación); Julian Bedoya (Timy, Traza
--     360, Actualización Docente, Desafío Semana de capacitación); Adriana
--     Vargas (Martes de Prueba 2027, Desafío Ecosistema Martes de Prueba).
--
-- SI UN NOMBRE NO APARECE O ES AMBIGUO en el equipo de diciembre (persona o
-- gerente), el script se detiene con un error que dice cuál. No adivina.
--
-- Cuadre contra la hoja (horas cargadas / libres de 173):
--   Edicson 173/0 · Fernando 163/10 · Andrea Albornoz 173/0 · Sebas 172/1
--   María Fernanda 166/7 · Sergio 163/10 · Natalia 157/16 — 107 actividades.
-- =============================================================================

begin;

do $$
declare
  v_month_id uuid;
  v_row record;
  v_project_id uuid;
  v_line_id uuid;
  v_phase_id uuid;
  v_person_id uuid;
  v_allocation_id uuid;
  v_ids uuid[];
  v_count integer;
  v_archived integer;
begin
  -- -----------------------------------------------------------------------
  -- 0. El mes: tiene que existir, recién creado y vacío
  -- -----------------------------------------------------------------------
  select id into v_month_id from public.months where name = 'Diciembre 1 - 31';
  if v_month_id is null then
    raise exception 'No existe el mes "Diciembre 1 - 31". Créalo desde la app (Meses › Nuevo mes) y vuelve a correr el script.';
  end if;

  if exists (select 1 from public.allocations where month_id = v_month_id) then
    raise exception 'Diciembre ya tiene horas cargadas. Este script es para un mes vacío: no se corre dos veces.';
  end if;

  if not exists (select 1 from public.people where month_id = v_month_id) then
    raise exception 'Diciembre no tiene equipo. Créalo desde la app (no por SQL) para que se arme solo, o usa "Traer el equipo" en la Sábana.';
  end if;

  -- -----------------------------------------------------------------------
  -- 1. La hoja, tal cual, en tablas temporales
  -- -----------------------------------------------------------------------
  create temporary table _proyectos (
    pos integer not null,
    name text not null,
    category public.project_category not null,
    manager_pattern text           -- patrón ILIKE contra el equipo de diciembre
  ) on commit drop;

  insert into _proyectos (pos, name, category, manager_pattern) values
    (1,  'Aprendizaje Digital',                 'proyecto',      'Katherine%Bustos%'),
    (2,  'Ecosistema Conceptos 10',             'proyecto',      'Andrea%Buitrago%'),
    (3,  'Pensar 2027 - Modulos 2 y 3',         'proyecto',      'Andrea%Buitrago%'),
    (4,  'Ecosistema Saber 11',                 'proyecto',      'Andrea%Buitrago%'),
    (5,  'Timy',                                'proyecto',      'Juli_n%Bedoya%'),
    (6,  'Traza 360',                           'proyecto',      'Juli_n%Bedoya%'),
    (7,  'Martes de Prueba 2027',               'proyecto',      'Adriana%Vargas%'),
    (8,  'Escuela de padres',                   'proyecto',      null),
    (9,  'Iniciativa cuidadores',               'proyecto',      null),
    (10, 'Actualización Docente',               'proyecto',      'Juli_n%Bedoya%'),
    (11, 'Desafío Semana de capacitación',      'proyecto',      'Juli_n%Bedoya%'),
    (12, 'Desafío orientación vocacional',      'proyecto',      'Andrea%Buitrago%'),
    (13, 'Desafío Ecosistema Martes de Prueba', 'proyecto',      'Adriana%Vargas%'),
    (14, 'Uppe evaluación',                     'proyecto',      'Andrea%Buitrago%'),
    (15, 'Vacaciones',                          'institucional', null),
    (16, 'Despedida de año',                    'institucional', null),
    (17, 'Reuniones de equipo',                 'institucional', null),
    (18, 'Jornadas de formación',               'institucional', null),
    (19, 'Tiempo de formación',                 'institucional', null),
    (20, 'Licencia de cumpleaños',              'institucional', null);

  -- Subproyectos de "Aprendizaje Digital", en el orden de la hoja. Los demás
  -- proyectos usan el subproyecto por defecto que crea el trigger.
  create temporary table _subproyectos (
    project_name text not null,
    name text not null,
    pos integer not null
  ) on commit drop;

  insert into _subproyectos values
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°',    0),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°',  1),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', 2);

  -- Fases que aparecen en la hoja, por proyecto (incluidas las de filas
  -- todavía sin horas, como Ecosistema Saber 11).
  create temporary table _fases (
    project_name text not null,
    phase_key public.activity_phase not null
  ) on commit drop;

  insert into _fases values
    ('Aprendizaje Digital', 'definir'),
    ('Aprendizaje Digital', 'desarrollar'),
    ('Pensar 2027 - Modulos 2 y 3', 'descubrir'),
    ('Ecosistema Saber 11', 'descubrir'),
    ('Ecosistema Saber 11', 'definir'),
    ('Timy', 'descubrir'),
    ('Traza 360', 'descubrir'),
    ('Traza 360', 'entregar');

  -- Las 7 columnas de la hoja → prefijo del nombre en el equipo del mes.
  create temporary table _personas (
    prefix text primary key,
    person_id uuid
  ) on commit drop;

  insert into _personas (prefix) values
    ('Edicson'), ('Fernando'), ('Andrea Albornoz'), ('Sebas'),
    ('Maria'), ('Sergio'), ('Natalia');

  create temporary table _cargue (
    project_name text not null,
    line_name text,                 -- null = subproyecto por defecto
    phase_key public.activity_phase,
    person_prefix text not null references _personas (prefix),
    description text not null,
    activity_date date,
    hours numeric(6, 2) not null
  ) on commit drop;

  insert into _cargue (project_name, line_name, phase_key, person_prefix, description, activity_date, hours) values
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', 'definir'::public.activity_phase, 'Fernando', 'Acompañamiento y revisión de la versión B2C del producto', '2026-12-04'::date, 2),
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', 'definir'::public.activity_phase, 'Andrea Albornoz', 'Acompañamiento y revisión de la versión B2C del producto', '2026-12-04'::date, 2),
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', null, 'Sebas', 'Levantamiento de requerimientos (rejillas) para incrementar el banco de preguntas por eje articulador', '2026-12-14'::date, 3),
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', null, 'Natalia', 'Levantamiento de requerimientos (rejillas) para incrementar el banco de preguntas por eje articulador', '2026-12-14'::date, 3),
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', null, 'Natalia', 'Creación de preguntas en Nebulosa', '2026-12-18'::date, 6),
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', null, 'Sergio', 'Ajustes en Nebulosa para asociar preguntas al banco por eje articulador en plataforma', '2026-12-22'::date, 4),
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', null, 'Fernando', 'Aclaración de dudas que puedan surgir del módulo de orientación', '2026-12-30'::date, 3),
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', null, 'Andrea Albornoz', 'Aclaración de dudas que puedan surgir del módulo de orientación', '2026-12-30'::date, 3),
    ('Aprendizaje Digital', 'GENIA Impulsa Saber 11°', null, 'Natalia', 'Aclaración de dudas que puedan surgir del módulo de orientación', '2026-12-30'::date, 3),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', 'desarrollar'::public.activity_phase, 'Fernando', 'Revisión de ajustes de entrega de producto luego del informe de revisión', '2026-12-09'::date, 3),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', 'desarrollar'::public.activity_phase, 'Andrea Albornoz', 'Revisión de ajustes de entrega de producto luego del informe de revisión', '2026-12-09'::date, 3),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Fernando', 'Estructuración del ambiente Sharepoint de Construye', '2026-12-07'::date, 3),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Andrea Albornoz', 'Estructuración del ambiente Sharepoint de Construye', '2026-12-07'::date, 3),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Natalia', 'Estructuración del ambiente Sharepoint de Construye', '2026-12-07'::date, 3),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Andrea Albornoz', 'Creación de manuales internos para inclusión en sharepoint', '2026-12-14'::date, 3),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Sergio', 'Creación de manuales internos para inclusión en sharepoint', '2026-12-14'::date, 6),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Natalia', 'Creación de manuales internos para inclusión en sharepoint', '2026-12-14'::date, 6),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Andrea Albornoz', 'Creación de manuales para cliente externo sobre el manejo de la plataforma Construye', '2026-12-17'::date, 3),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Sergio', 'Creación de manuales para cliente externo sobre el manejo de la plataforma Construye', '2026-12-17'::date, 6),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', null, 'Natalia', 'Creación de manuales para cliente externo sobre el manejo de la plataforma Construye', '2026-12-17'::date, 6),
    ('Aprendizaje Digital', 'GENIA Construye Saber 11°', 'desarrollar'::public.activity_phase, 'Sergio', 'Creación de los textos de recomendación de cada tarea de rejillas', '2026-12-04'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Fernando', 'Revisión de ajustes de entrega de producto luego del informe de revisión', '2026-12-10'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Revisión de ajustes de entrega de producto luego del informe de revisión', '2026-12-10'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Configuración de QR como materiales Dohko para visualizacion del usuario profesor en el producto GenIA Trasciende', '2026-12-11'::date, 4),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sebas', 'Configuración de QR como materiales Dohko para visualizacion del usuario profesor en el producto GenIA Trasciende', '2026-12-11'::date, 12),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sergio', 'Configuración de QR como materiales Dohko para visualizacion del usuario profesor en el producto GenIA Trasciende', '2026-12-11'::date, 12),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Culminación del Armaje de contenido de QR integrando las infografías de las rutas conecta y proyecta', '2026-12-29'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sebas', 'Culminación del Armaje de contenido de QR integrando las infografías de las rutas conecta y proyecta', '2026-12-29'::date, 7),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sergio', 'Culminación del Armaje de contenido de QR integrando las infografías de las rutas conecta y proyecta', '2026-12-29'::date, 7),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Fernando', 'Estructuración del ambiente SharePoint de Trasciende', '2026-12-07'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Estructuración del ambiente SharePoint de Trasciende', '2026-12-07'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Natalia', 'Estructuración del ambiente SharePoint de Trasciende', '2026-12-07'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Creación de manuales internos para inclusión en SharePoint', '2026-12-20'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sergio', 'Creación de manuales internos para inclusión en SharePoint', '2026-12-20'::date, 6),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Natalia', 'Creación de manuales internos para inclusión en SharePoint', '2026-12-20'::date, 6),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Creación de manuales para cliente externo sobre el manejo de la plataforma Trasciende', '2026-12-23'::date, 3),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sergio', 'Creación de manuales para cliente externo sobre el manejo de la plataforma Trasciende', '2026-12-23'::date, 6),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Natalia', 'Creación de manuales para cliente externo sobre el manejo de la plataforma Trasciende', '2026-12-23'::date, 6),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sebas', 'Crear los textos de recomendación de cada tarea de rejillas', '2026-12-04'::date, 5),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sergio', 'Crear los textos de recomendación de cada tarea de rejillas', '2026-12-04'::date, 5),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sebas', 'Creación de rejillas del libro con ID de Nebulosa y depuradas', '2026-12-02'::date, 4),
    ('Aprendizaje Digital', 'GENIA Trasciende Saber 11°', null, 'Sergio', 'Creación de rejillas del libro con ID de Nebulosa y depuradas', '2026-12-02'::date, 4),
    ('Pensar 2027 - Modulos 2 y 3', null, 'descubrir'::public.activity_phase, 'Sebas', 'Estructuración módulos 2 y 3 Pensar', '2026-12-03'::date, 15),
    ('Pensar 2027 - Modulos 2 y 3', null, 'descubrir'::public.activity_phase, 'Maria', 'Estructuración módulos 2 y 3 Pensar', '2026-12-03'::date, 15),
    ('Pensar 2027 - Modulos 2 y 3', null, null, 'Edicson', 'Pruebas de recursos para módulo 3', '2026-12-14'::date, 5),
    ('Pensar 2027 - Modulos 2 y 3', null, null, 'Sebas', 'Estructuración de recursos para módulo 3', '2026-12-15'::date, 5),
    ('Pensar 2027 - Modulos 2 y 3', null, null, 'Maria', 'Estructuración de recursos para módulo 3', '2026-12-15'::date, 5),
    ('Pensar 2027 - Modulos 2 y 3', null, null, 'Sergio', 'Estructuración de recursos para módulo 3', '2026-12-15'::date, 5),
    ('Pensar 2027 - Modulos 2 y 3', null, null, 'Sebas', 'Priorización de aprendizajes de módulo 1', '2026-12-28'::date, 5),
    ('Pensar 2027 - Modulos 2 y 3', null, null, 'Maria', 'Priorización de aprendizajes de módulo 1', '2026-12-28'::date, 5),
    ('Timy', null, 'descubrir'::public.activity_phase, 'Sebas', 'Transferencia Timy, pruebas, creación de documentos técnicos', '2026-12-23'::date, 20),
    ('Timy', null, 'descubrir'::public.activity_phase, 'Sergio', 'Transferencia Timy, pruebas, creación de documentos técnicos', '2026-12-23'::date, 8),
    ('Timy', null, 'descubrir'::public.activity_phase, 'Natalia', 'Transferencia Timy, pruebas, creación de documentos técnicos', '2026-12-23'::date, 20),
    ('Traza 360', null, 'entregar'::public.activity_phase, 'Fernando', 'Transferencia del proyecto Traza 360°', '2026-12-03'::date, 3),
    ('Traza 360', null, 'entregar'::public.activity_phase, 'Andrea Albornoz', 'Transferencia del proyecto Traza 360°', '2026-12-03'::date, 3),
    ('Traza 360', null, 'entregar'::public.activity_phase, 'Sebas', 'Transferencia del proyecto Traza 360°', '2026-12-03'::date, 3),
    ('Traza 360', null, 'entregar'::public.activity_phase, 'Sergio', 'Transferencia del proyecto Traza 360°', '2026-12-03'::date, 3),
    ('Traza 360', null, 'descubrir'::public.activity_phase, 'Fernando', 'Articulación Pensar, Traza', '2026-12-02'::date, 4),
    ('Traza 360', null, 'descubrir'::public.activity_phase, 'Andrea Albornoz', 'Articulación Pensar, Traza', '2026-12-02'::date, 4),
    ('Traza 360', null, null, 'Fernando', 'Cruce indicadores MAPA-Traza, HSE Uppie-Traza, cargue de data para pruebas masivas', '2026-12-28'::date, 30),
    ('Traza 360', null, null, 'Andrea Albornoz', 'Cruce indicadores MAPA-Traza, HSE Uppie-Traza, cargue de data para pruebas masivas', '2026-12-28'::date, 30),
    ('Traza 360', null, null, 'Sergio', 'Cruce indicadores MAPA-Traza, HSE Uppie-Traza, cargue de data para pruebas masivas', '2026-12-28'::date, 10),
    ('Martes de Prueba 2027', null, null, 'Edicson', 'Construcción: MP5, MP6, MP7, MP8', '2026-12-14'::date, 50),
    ('Martes de Prueba 2027', null, null, 'Maria', 'Edición MP 2027: MP3, MP4, MP5', '2026-12-21'::date, 100),
    ('Actualización Docente', null, null, 'Fernando', 'Subida a plataforma de formación, los talleres de acoso escolar y habilidades del siglo XXI, talleres de dimensiones HUPPIE-revisión y complemento de documentos técnicos.', '2026-12-29'::date, 25),
    ('Actualización Docente', null, null, 'Sergio', 'Subida a plataforma de formación, los talleres de acoso escolar y habilidades del siglo XXI, talleres de dimensiones HUPPIE-revisión y complemento de documentos técnicos.', '2026-12-29'::date, 25),
    ('Actualización Docente', null, null, 'Natalia', 'Subida a plataforma de formación, los talleres de acoso escolar y habilidades del siglo XXI, talleres de dimensiones HUPPIE-revisión y complemento de documentos técnicos.', '2026-12-29'::date, 40),
    ('Desafío Semana de capacitación', null, null, 'Edicson', 'Creación de agente para Saber 11°, revisión de rejillas, control de generación de preguntas, revisión de entregas, subida a plataforma de preguntas, creación de documentos y diseño de capacitación para semana de capacitación.', '2026-12-17'::date, 35),
    ('Desafío Semana de capacitación', null, null, 'Andrea Albornoz', 'Creación de agente para Saber 11°, revisión de rejillas, control de generación de preguntas, revisión de entregas, subida a plataforma de preguntas, creación de documentos y diseño de capacitación para semana de capacitación.', '2026-12-17'::date, 20),
    ('Desafío Semana de capacitación', null, null, 'Sergio', 'Creación de agente para Saber 11°, revisión de rejillas, control de generación de preguntas, revisión de entregas, subida a plataforma de preguntas, creación de documentos y diseño de capacitación para semana de capacitación.', '2026-12-17'::date, 20),
    ('Desafío Semana de capacitación', null, null, 'Sebas', 'Creación de rejillas, revisiones de preguntas, alineación preguntas con saber 11°', '2026-12-28'::date, 20),
    ('Desafío orientación vocacional', null, null, 'Fernando', 'Demoday', '2026-12-03'::date, 5),
    ('Desafío orientación vocacional', null, null, 'Sergio', 'Demoday', '2026-12-03'::date, 5),
    ('Desafío orientación vocacional', null, null, 'Natalia', 'Demoday', '2026-12-03'::date, 5),
    ('Uppe evaluación', null, null, 'Fernando', 'Presentación plan de trabajo Manantial de vida eterna', '2026-12-10'::date, 3),
    ('Uppe evaluación', null, null, 'Natalia', 'Presentación plan de trabajo Manantial de vida eterna', '2026-12-10'::date, 3),
    ('Uppe evaluación', null, null, 'Fernando', 'Estructuración talleres finales por dimensión para docentes', '2026-12-20'::date, 4),
    ('Uppe evaluación', null, null, 'Natalia', 'Estructuración talleres finales por dimensión para docentes', '2026-12-20'::date, 4),
    ('Vacaciones', null, null, 'Edicson', 'Vacaciones', null, 66),
    ('Vacaciones', null, null, 'Sebas', 'Vacaciones', null, 17),
    ('Despedida de año', null, null, 'Edicson', 'Despedida de año', null, 9),
    ('Despedida de año', null, null, 'Fernando', 'Despedida de año', null, 9),
    ('Despedida de año', null, null, 'Andrea Albornoz', 'Despedida de año', null, 9),
    ('Despedida de año', null, null, 'Sebas', 'Despedida de año', null, 9),
    ('Despedida de año', null, null, 'Maria', 'Despedida de año', null, 9),
    ('Despedida de año', null, null, 'Sergio', 'Despedida de año', null, 9),
    ('Despedida de año', null, null, 'Natalia', 'Despedida de año', null, 9),
    ('Reuniones de equipo', null, null, 'Edicson', 'Reuniones de equipo', null, 4),
    ('Reuniones de equipo', null, null, 'Fernando', 'Reuniones de equipo', null, 4),
    ('Reuniones de equipo', null, null, 'Andrea Albornoz', 'Reuniones de equipo', null, 4),
    ('Reuniones de equipo', null, null, 'Sebas', 'Reuniones de equipo', null, 4),
    ('Reuniones de equipo', null, null, 'Maria', 'Reuniones de equipo', null, 4),
    ('Reuniones de equipo', null, null, 'Sergio', 'Reuniones de equipo', null, 4),
    ('Reuniones de equipo', null, null, 'Natalia', 'Reuniones de equipo', null, 4),
    ('Jornadas de formación', null, null, 'Fernando', 'Jornadas de formación', null, 44),
    ('Jornadas de formación', null, null, 'Andrea Albornoz', 'Jornadas de formación', null, 44),
    ('Jornadas de formación', null, null, 'Sebas', 'Jornadas de formación', null, 28),
    ('Jornadas de formación', null, null, 'Maria', 'Jornadas de formación', null, 13),
    ('Jornadas de formación', null, null, 'Natalia', 'Jornadas de formación', null, 15),
    ('Tiempo de formación', null, null, 'Edicson', 'Tiempo de formación Platzi', null, 4),
    ('Tiempo de formación', null, null, 'Fernando', 'Tiempo de formación Platzi', null, 15),
    ('Tiempo de formación', null, null, 'Andrea Albornoz', 'Tiempo de formación Platzi', null, 15),
    ('Tiempo de formación', null, null, 'Sebas', 'Tiempo de formación Platzi', null, 15),
    ('Tiempo de formación', null, null, 'Maria', 'Tiempo de formación Platzi', null, 15),
    ('Tiempo de formación', null, null, 'Sergio', 'Tiempo de formación Platzi', null, 15),
    ('Tiempo de formación', null, null, 'Natalia', 'Tiempo de formación Platzi', null, 15),
    ('Licencia de cumpleaños', null, null, 'Andrea Albornoz', 'Licencia de cumpleaños', null, 8);

  raise notice 'Actividades en la hoja: %', (select count(*) from _cargue);

  -- -----------------------------------------------------------------------
  -- 2. Personas: cada prefijo, exactamente una persona del equipo de diciembre
  -- -----------------------------------------------------------------------
  for v_row in select prefix from _personas loop
    select array_agg(pe.id) into v_ids
    from public.people pe
    where pe.month_id = v_month_id
      and pe.status = 'activo'
      and pe.name ilike v_row.prefix || '%';

    v_count := coalesce(array_length(v_ids, 1), 0);
    if v_count <> 1 then
      raise exception 'Para "%" encontré % personas activas en el equipo de diciembre (esperaba 1). Ajusta el prefijo en _personas.',
        v_row.prefix, v_count;
    end if;

    update _personas set person_id = v_ids[1] where prefix = v_row.prefix;
  end loop;

  -- -----------------------------------------------------------------------
  -- 3. Proyectos nuevos (aunque el nombre ya exista: empiezan de cero)
  -- -----------------------------------------------------------------------
  create temporary table _nuevos (
    name text primary key,
    id uuid not null
  ) on commit drop;

  for v_row in select * from _proyectos order by pos loop
    insert into public.projects (name, color, status, category)
    values (v_row.name, '#3A5BA7', 'activo', v_row.category)
    returning id into v_project_id;

    insert into _nuevos values (v_row.name, v_project_id);

    -- Gerente
    if v_row.manager_pattern is not null then
      select array_agg(pe.id) into v_ids
      from public.people pe
      where pe.month_id = v_month_id
        and pe.status = 'activo'
        and pe.name ilike v_row.manager_pattern;

      v_count := coalesce(array_length(v_ids, 1), 0);
      if v_count <> 1 then
        raise exception 'Gerente de "%": el patrón "%" encontró % personas activas en el equipo de diciembre (esperaba 1).',
          v_row.name, v_row.manager_pattern, v_count;
      end if;

      insert into public.project_managers (project_id, person_id, is_primary)
      values (v_project_id, v_ids[1], true);
    end if;
  end loop;

  -- -----------------------------------------------------------------------
  -- 4. Subproyectos de Aprendizaje Digital: el que creó el trigger (con el
  --    nombre del proyecto) pasa a ser el primero; se suman los otros dos.
  -- -----------------------------------------------------------------------
  select id into v_project_id from _nuevos where name = 'Aprendizaje Digital';

  update public.project_lines
  set name = (select name from _subproyectos where pos = 0)
  where project_id = v_project_id;

  insert into public.project_lines (project_id, name, position)
  select v_project_id, s.name, s.pos
  from _subproyectos s
  where s.pos > 0;

  -- -----------------------------------------------------------------------
  -- 5. Fases
  -- -----------------------------------------------------------------------
  insert into public.project_phases (project_id, name, phase_key, position)
  select
    n.id,
    initcap(f.phase_key::text),
    f.phase_key,
    case f.phase_key
      when 'descubrir' then 1 when 'definir' then 2 when 'desarrollar' then 3
      when 'producto' then 4 when 'entregar' then 5
    end
  from _fases f
  join _nuevos n on n.name = f.project_name;

  -- -----------------------------------------------------------------------
  -- 6. Cada fila de la hoja: celda (persona × proyecto × subproyecto) y su
  --    actividad. Las horas de la celda las suma el trigger
  --    sync_allocation_hours_from_activities; la tarjeta la crea
  --    activity_syncs_task.
  -- -----------------------------------------------------------------------
  for v_row in select * from _cargue loop
    select id into v_project_id from _nuevos where name = v_row.project_name;
    if v_project_id is null then
      raise exception 'La fila "%" apunta a un proyecto que no está en _proyectos: "%".',
        v_row.description, v_row.project_name;
    end if;

    if v_row.line_name is null then
      select id into v_line_id from public.project_lines
      where project_id = v_project_id
      order by position
      limit 1;
    else
      select id into v_line_id from public.project_lines
      where project_id = v_project_id and name = v_row.line_name;
    end if;
    if v_line_id is null then
      raise exception 'No encontré el subproyecto "%" de "%".', v_row.line_name, v_row.project_name;
    end if;

    v_phase_id := null;
    if v_row.phase_key is not null then
      select id into v_phase_id from public.project_phases
      where project_id = v_project_id and phase_key = v_row.phase_key;
    end if;

    select person_id into v_person_id from _personas where prefix = v_row.person_prefix;

    select id into v_allocation_id from public.allocations
    where month_id = v_month_id
      and person_id = v_person_id
      and project_id = v_project_id
      and line_id = v_line_id;

    if v_allocation_id is null then
      insert into public.allocations (month_id, person_id, project_id, line_id, hours)
      values (v_month_id, v_person_id, v_project_id, v_line_id, 0)
      returning id into v_allocation_id;
    end if;

    insert into public.activities (allocation_id, month_id, description, phase_id, activity_date, hours)
    values (v_allocation_id, v_month_id, v_row.description, v_phase_id, v_row.activity_date, v_row.hours);
  end loop;

  -- -----------------------------------------------------------------------
  -- 7. Proyectos sin horas: celdas en 0 para los 7, para que la fila exista
  --    en la sábana (un proyecto está en el mes si tiene celdas en él).
  -- -----------------------------------------------------------------------
  insert into public.allocations (month_id, person_id, project_id, line_id, hours)
  select v_month_id, p.person_id, pl.project_id, pl.id, 0
  from _nuevos n
  join public.project_lines pl on pl.project_id = n.id
  cross join _personas p
  where not exists (
    select 1 from public.allocations a
    where a.month_id = v_month_id and a.line_id = pl.id
  );

  -- -----------------------------------------------------------------------
  -- 8. Archivar los proyectos viejos (menos el contenedor de tickets)
  -- -----------------------------------------------------------------------
  update public.projects p
  set status = 'archivado'
  where p.status <> 'archivado'
    and p.id not in (select id from _nuevos)
    and p.id is distinct from (select support_project_id from public.settings where id = 1);

  get diagnostics v_archived = row_count;
  raise notice 'Proyectos viejos archivados: %', v_archived;

  -- -----------------------------------------------------------------------
  -- 9. Autoverificación: si algo no cuadra, se aborta TODO (nada queda
  --    escrito). Así el COMMIT del final solo llega si la carga está bien.
  -- -----------------------------------------------------------------------
  select count(*) into v_count from public.activities where month_id = v_month_id;
  if v_count <> (select count(*) from _cargue) then
    raise exception 'Se esperaban % actividades y quedaron %. No se guardó nada.',
      (select count(*) from _cargue), v_count;
  end if;

  select count(*) into v_count from public.activities
  where month_id = v_month_id and task_id is null;
  if v_count > 0 then
    raise exception '% actividades quedaron sin tarjeta en el tablero. No se guardó nada.', v_count;
  end if;

  for v_row in
    select p.prefix,
           (select coalesce(sum(c.hours), 0) from _cargue c where c.person_prefix = p.prefix) as esperado,
           (select coalesce(sum(a.hours), 0) from public.allocations a
             where a.month_id = v_month_id and a.person_id = p.person_id) as cargado
    from _personas p
  loop
    if v_row.esperado <> v_row.cargado then
      raise exception 'Horas de "%": la hoja dice % y la sábana quedó con %. No se guardó nada.',
        v_row.prefix, v_row.esperado, v_row.cargado;
    end if;
  end loop;

  raise notice 'Verificación OK: actividades, tarjetas y horas por persona cuadran con la hoja.';
end $$;

-- -----------------------------------------------------------------------
-- Verificación antes de confirmar
-- -----------------------------------------------------------------------

-- a) Horas por persona en diciembre. Debe dar: Edicson 173, Fernando 163,
--    Andrea Albornoz 173, Sebas 172, María Fernanda 166, Sergio 163,
--    Natalia 157. Cualquier otra persona con rol Analista que aparezca acá
--    (con 0) también saldría como columna vacía en la sábana.
select pe.name, pr.role, pe.available_hours, coalesce(sum(a.hours), 0) as horas_cargadas
from public.people pe
left join public.profiles pr on pr.id = pe.profile_id
left join public.allocations a on a.person_id = pe.id
where pe.month_id = (select id from public.months where name = 'Diciembre 1 - 31')
  and pe.status = 'activo'
group by pe.name, pr.role, pe.available_hours
order by pr.role, pe.name;

-- b) Debe dar 107 actividades, 107 con tarjeta y 20 proyectos no archivados
--    (21 si existe "Soporte Tecnología").
select
  (select count(*) from public.activities
    where month_id = (select id from public.months where name = 'Diciembre 1 - 31')) as actividades,
  (select count(*) from public.activities
    where month_id = (select id from public.months where name = 'Diciembre 1 - 31')
      and task_id is not null) as con_tarjeta,
  (select count(*) from public.projects where status <> 'archivado') as proyectos_no_archivados;

-- c) Proyectos de la sábana de diciembre, con su gerente y sus horas.
select p.name, p.category, pl.name as subproyecto,
       (select string_agg(pe.name, ', ') from public.project_managers pm
          join public.people pe on pe.id = pm.person_id
         where pm.project_id = p.id) as gerente,
       sum(a.hours) as horas
from public.allocations a
join public.projects p on p.id = a.project_id
join public.project_lines pl on pl.id = a.line_id
where a.month_id = (select id from public.months where name = 'Diciembre 1 - 31')
group by p.id, p.name, p.category, pl.name, pl.position
order by p.name, pl.position;

-- Si algo no cuadra, ejecuta ROLLBACK en vez de COMMIT y no queda nada hecho.
commit;   -- o rollback;
