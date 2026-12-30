-- =============================================================================
-- CARGA MANUAL — Enero 2027, tomada de "Sabana Enero.xlsx"
-- =============================================================================
-- NO ES UNA MIGRACIÓN: es carga de datos de un mes concreto. Vive fuera de
-- supabase/migrations/ para que `supabase db push` no la toque. Se ejecuta
-- UNA VEZ, a mano, por el SQL Editor.
--
-- ANTES DE CORRERLO (en este orden)
--   1. CERRAR DICIEMBRE desde la app. Desactivar una cuenta marca a la
--      persona como inactiva en TODOS los meses abiertos
--      (sync_person_from_profile); con diciembre abierto, las 172 h de
--      Sebastián desaparecerían de la sábana de diciembre.
--   2. Desactivar la cuenta de Sebastián (Configuración › Usuarios).
--   3. Invitar a Claudia (Configuración › Usuarios › Invitar), rol Analista.
--      Su cuenta nace al invitarla, sin esperar a que acepte.
--   4. Crear el mes DESDE LA APP: Meses › Nuevo mes (NO "Duplicar"), con el
--      nombre exacto "Enero 1 - 31" y 156 horas por persona. El equipo del
--      mes lo arma la base (`seed_month_people`) con las cuentas activas, y
--      eso exige una sesión de Administrador que el SQL Editor no tiene.
--   5. Correr este script. Se autoverifica: si algo no cuadra con la hoja,
--      aborta y no queda nada escrito.
--   6. Revisar la sábana y liberar el mes desde la app (manda el correo).
--
-- DECISIONES CONFIRMADAS CON EL USUARIO
--   · Esta vez NO se empieza de cero: enero usa los proyectos que ya existen
--     (los de diciembre), con sus gerentes. Solo se crean los nuevos:
--     Nebulosa (gerente Katherine Bustos), Mapa (gerente Julián Bedoya) y
--     Actividad de Bienvenida (institucional, sin gerente).
--   · Se RENOMBRAN tres proyectos existentes (también se verá así en
--     diciembre, porque el proyecto es el mismo):
--       Reuniones de equipo   → Reuniones de equipo Sprint
--       Jornadas de formación → Jornadas de Plan de Capacitación
--       Uppe evaluación       → Uppie evaluación
--   · Los de diciembre que no están en la hoja (Desafío orientación
--     vocacional, Desafío Ecosistema Martes de Prueba, Despedida de año)
--     simplemente no entran a enero. NO se archivan: archivar los escondería
--     también de la sábana de diciembre.
--   · "Feedback GENIA Impulsa/Construye/Trasciende" no son proyectos: son una
--     actividad "Feedback" dentro de cada GENIA.
--   · "GENIA Trasciende - Construye e Impulsa" (acompañar al equipo de
--     soporte, 4 h de Fernando y 4 h de Paola) se reparte entre los tres:
--     2 h Trasciende, 1 h Construye, 1 h Impulsa, para cada uno.
--   · Escuela de padres e Iniciativa cuidadores vienen vacíos: igual entran a
--     la sábana, en 0.
--   · "Formación autónoma" en 0 h (Edicson y Paola) no se crea.
--   · Fecha: "(13 enero)" pasa al campo fecha (13-ene-2027) y sale del texto.
--     Varias fechas en una celda → una actividad con la ÚLTIMA ("MP5 - Enero
--     11 / MP6 - Enero 18 / MP7 - Enero 25" queda "…: MP5, MP6, MP7" el
--     25-ene). Bienvenida 2027: 29-ene para todos.
--   · Fase: solo las filas que la traen en la hoja; las demás, sin fase.
--   · Personas: Paola = Andrea Albornoz, Mafe = María Fernanda. Claudia entra
--     en lugar de Sebastián.
--
-- Cuadre contra la hoja (horas cargadas / libres de 156):
--   Edicson 155/1 · Fernando 124/32 · Andrea Albornoz 156/0 · Claudia 140/16
--   María Fernanda 146/10 · Sergio 139/17 · Natalia 153/3 — 127 actividades.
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
begin
  -- -----------------------------------------------------------------------
  -- 0. El mes: tiene que existir, recién creado y vacío
  -- -----------------------------------------------------------------------
  select id into v_month_id from public.months where name = 'Enero 1 - 31';
  if v_month_id is null then
    raise exception 'No existe el mes "Enero 1 - 31". Créalo desde la app (Meses › Nuevo mes) y vuelve a correr el script.';
  end if;

  if exists (select 1 from public.allocations where month_id = v_month_id) then
    raise exception 'Enero ya tiene horas cargadas. Este script es para un mes vacío: no se corre dos veces.';
  end if;

  if not exists (select 1 from public.people where month_id = v_month_id) then
    raise exception 'Enero no tiene equipo. Créalo desde la app (no por SQL) para que se arme solo, o usa "Traer el equipo" en la Sábana.';
  end if;

  -- Sebastián ya no está: si sigue activo en enero, su cuenta no se desactivó.
  select count(*) into v_count
  from public.people
  where month_id = v_month_id and status = 'activo' and name ilike 'Sebas%';
  if v_count > 0 then
    raise exception 'Sebastián sigue activo en el equipo de enero. Desactiva su cuenta (Configuración › Usuarios) antes de correr el script.';
  end if;

  select count(*) into v_count
  from public.people
  where month_id = v_month_id and status = 'activo' and name ilike 'Claudia%';
  if v_count <> 1 then
    raise exception 'Encontré % personas activas "Claudia" en el equipo de enero (esperaba 1). Invítala desde Configuración › Usuarios antes de correr el script.', v_count;
  end if;

  -- -----------------------------------------------------------------------
  -- 1. La hoja, tal cual, en tablas temporales
  -- -----------------------------------------------------------------------
  -- Proyectos de la sábana de enero. `old_name` = nombre actual cuando se
  -- renombra; `is_new` = se crea (con su gerente). Los demás deben existir.
  create temporary table _proyectos (
    name text primary key,
    old_name text,
    is_new boolean not null default false,
    category public.project_category,
    manager_pattern text,
    id uuid
  ) on commit drop;

  insert into _proyectos (name, old_name, is_new, category, manager_pattern) values
    ('GENIA Impulsa Saber 11°',             null, false, null, null),
    ('GENIA Construye Saber 11°',           null, false, null, null),
    ('GENIA Trasciende Saber 11°',          null, false, null, null),
    ('Nebulosa',                            null, true,  'proyecto', 'Katherine%Bustos%'),
    ('Ecosistema Conceptos 10',             null, false, null, null),
    ('Pensar 2027 - Modulos 2 y 3',         null, false, null, null),
    ('Ecosistema Saber 11',                 null, false, null, null),
    ('Timy',                                null, false, null, null),
    ('Traza 360',                           null, false, null, null),
    ('Mapa',                                null, true,  'proyecto', 'Juli_n%Bedoya%'),
    ('Martes de Prueba 2027',               null, false, null, null),
    ('Escuela de padres',                   null, false, null, null),
    ('Iniciativa cuidadores',               null, false, null, null),
    ('Actualización Docente',               null, false, null, null),
    ('Desafío Semana de capacitación',      null, false, null, null),
    ('Uppie evaluación',                    'Uppe evaluación', false, null, null),
    ('Vacaciones',                          null, false, null, null),
    ('Actividad de Bienvenida',             null, true,  'institucional', null),
    ('Reuniones de equipo Sprint',          'Reuniones de equipo', false, null, null),
    ('Jornadas de Plan de Capacitación',    'Jornadas de formación', false, null, null),
    ('Tiempo de formación',                 null, false, null, null),
    ('Licencia de cumpleaños',              null, false, null, null);

  -- Las 7 columnas de la hoja → prefijo del nombre en el equipo del mes.
  create temporary table _personas (
    prefix text primary key,
    person_id uuid
  ) on commit drop;

  insert into _personas (prefix) values
    ('Edicson'), ('Fernando'), ('Andrea Albornoz'), ('Claudia'),
    ('Maria'), ('Sergio'), ('Natalia');

  create temporary table _cargue (
    project_name text not null references _proyectos (name),
    phase_key public.activity_phase,
    person_prefix text not null references _personas (prefix),
    description text not null,
    activity_date date,
    hours numeric(6, 2) not null
  ) on commit drop;

  insert into _cargue (project_name, phase_key, person_prefix, description, activity_date, hours) values
    ('GENIA Impulsa Saber 11°', 'definir'::public.activity_phase, 'Fernando', 'Acompañamiento y revisión de la versión B2C del producto', '2027-01-13'::date, 2),
    ('GENIA Impulsa Saber 11°', 'definir'::public.activity_phase, 'Andrea Albornoz', 'Acompañamiento y revisión de la versión B2C del producto', '2027-01-13'::date, 2),
    ('GENIA Impulsa Saber 11°', null, 'Fernando', 'Revisar la redacción, distractores, dificultad y forma del banco de ítems generado', '2027-01-06'::date, 4),
    ('GENIA Impulsa Saber 11°', null, 'Fernando', 'Verificar la implementación de los ítems en plataforma y que se cumpla la cobertura por eje', '2027-01-13'::date, 6),
    ('GENIA Impulsa Saber 11°', null, 'Andrea Albornoz', 'Verificar la implementación de los ítems en plataforma y que se cumpla la cobertura por eje', '2027-01-13'::date, 6),
    ('GENIA Impulsa Saber 11°', null, 'Fernando', 'Establecer el propósito y elaborar la primera versón de la encuesta para recoger voz del cliente', '2027-01-21'::date, 2),
    ('GENIA Impulsa Saber 11°', null, 'Andrea Albornoz', 'Establecer el propósito y elaborar la primera versón de la encuesta para recoger voz del cliente', '2027-01-21'::date, 2),
    ('GENIA Impulsa Saber 11°', null, 'Fernando', 'Ideación y levantamiento de propuestas para un nuevo concepto de recursos', '2027-01-27'::date, 3),
    ('GENIA Impulsa Saber 11°', null, 'Andrea Albornoz', 'Ideación y levantamiento de propuestas para un nuevo concepto de recursos', '2027-01-27'::date, 3),
    ('GENIA Impulsa Saber 11°', null, 'Sergio', 'Ideación y levantamiento de propuestas para un nuevo concepto de recursos', '2027-01-27'::date, 3),
    ('GENIA Impulsa Saber 11°', null, 'Fernando', 'Levantamiento de requerimientos para incrementar el banco de recursos por eje articulador', '2027-01-27'::date, 3),
    ('GENIA Impulsa Saber 11°', null, 'Fernando', 'Creación de preguntas en Nebulosa', '2027-01-15'::date, 6),
    ('GENIA Impulsa Saber 11°', 'desarrollar'::public.activity_phase, 'Sergio', 'Integración de API para módulo de orientación', '2027-01-14'::date, 6),
    ('GENIA Impulsa Saber 11°', null, 'Fernando', 'Feedback', null, 1),
    ('GENIA Impulsa Saber 11°', null, 'Andrea Albornoz', 'Feedback', null, 1),
    ('GENIA Impulsa Saber 11°', null, 'Sergio', 'Feedback', null, 1),
    ('GENIA Construye Saber 11°', null, 'Fernando', 'Elaboración de videotutoriales de usuario interno para Construye e integración en Sharepoint del producto', '2027-01-05'::date, 7),
    ('GENIA Construye Saber 11°', null, 'Andrea Albornoz', 'Elaboración de videotutoriales de usuario interno para Construye e integración en Sharepoint del producto', '2027-01-05'::date, 7),
    ('GENIA Construye Saber 11°', null, 'Sergio', 'Solicitud de integración de recomendaciones sobre rejilla del libro para elaboración automática de informes', '2027-01-07'::date, 4),
    ('GENIA Construye Saber 11°', null, 'Fernando', 'Pruebas funcionales del producto y de elaboración de informes en caso de requerirse', '2027-01-13'::date, 3),
    ('GENIA Construye Saber 11°', null, 'Andrea Albornoz', 'Pruebas funcionales del producto y de elaboración de informes en caso de requerirse', '2027-01-13'::date, 3),
    ('GENIA Construye Saber 11°', 'desarrollar'::public.activity_phase, 'Sergio', 'Construcción de videotutoriales curso de formación docente GenIA Construye', '2027-01-06'::date, 3),
    ('GENIA Construye Saber 11°', null, 'Andrea Albornoz', 'Solicitud de integración del curso en la plataforma Enlazaa (Juan David Cabezas)', '2027-01-12'::date, 3),
    ('GENIA Construye Saber 11°', null, 'Sergio', 'Solicitud de integración del curso en la plataforma Enlazaa (Juan David Cabezas)', '2027-01-12'::date, 3),
    ('GENIA Construye Saber 11°', null, 'Fernando', 'Feedback', null, 1),
    ('GENIA Construye Saber 11°', null, 'Andrea Albornoz', 'Feedback', null, 1),
    ('GENIA Construye Saber 11°', null, 'Sergio', 'Feedback', null, 1),
    ('GENIA Trasciende Saber 11°', null, 'Fernando', 'Revisión de ajustes de entrega de producto luego del informe de revisión', '2027-01-12'::date, 3),
    ('GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Revisión de ajustes de entrega de producto luego del informe de revisión', '2027-01-12'::date, 3),
    ('GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Armaje de contenido de QR integrando las infografías de las rutas conecta y proyecta', '2027-01-14'::date, 7),
    ('GENIA Trasciende Saber 11°', null, 'Sergio', 'Armaje de contenido de QR integrando las infografías de las rutas conecta y proyecta', '2027-01-14'::date, 7),
    ('GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Elaboración de videotutoriales de usuario interno para Construye e integración en Sharepoint del producto', '2027-01-15'::date, 7),
    ('GENIA Trasciende Saber 11°', null, 'Sergio', 'Elaboración de videotutoriales de usuario interno para Construye e integración en Sharepoint del producto', '2027-01-15'::date, 7),
    ('GENIA Trasciende Saber 11°', null, 'Sergio', 'Solicitud de integración de recomendaciones sobre rejilla del libro para elaboración automática de informes', '2027-01-12'::date, 4),
    ('GENIA Trasciende Saber 11°', null, 'Fernando', 'Pruebas funcionales del producto y de elaboración de informes', '2027-01-13'::date, 3),
    ('GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Pruebas funcionales del producto y de elaboración de informes', '2027-01-13'::date, 3),
    ('GENIA Trasciende Saber 11°', null, 'Fernando', 'Feedback', null, 1),
    ('GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Feedback', null, 1),
    ('GENIA Trasciende Saber 11°', null, 'Sergio', 'Feedback', null, 1),
    ('GENIA Trasciende Saber 11°', null, 'Fernando', 'Acompañar al equipo de soporte del producto en caso de requerirse', null, 2),
    ('GENIA Construye Saber 11°', null, 'Fernando', 'Acompañar al equipo de soporte del producto en caso de requerirse', null, 1),
    ('GENIA Impulsa Saber 11°', null, 'Fernando', 'Acompañar al equipo de soporte del producto en caso de requerirse', null, 1),
    ('GENIA Trasciende Saber 11°', null, 'Andrea Albornoz', 'Acompañar al equipo de soporte del producto en caso de requerirse', null, 2),
    ('GENIA Construye Saber 11°', null, 'Andrea Albornoz', 'Acompañar al equipo de soporte del producto en caso de requerirse', null, 1),
    ('GENIA Impulsa Saber 11°', null, 'Andrea Albornoz', 'Acompañar al equipo de soporte del producto en caso de requerirse', null, 1),
    ('Nebulosa', null, 'Edicson', 'Creación de recursos app1 - Pruebas Pensar Módulo 3 - Con entrega previa de parámetros', '2027-01-26'::date, 12),
    ('Nebulosa', null, 'Edicson', 'Construción primera parte del banco de preguntas Simulacros - Con entrega previa de rejillas', '2027-01-29'::date, 16),
    ('Ecosistema Conceptos 10', null, 'Edicson', 'Ideación del ecosistema', '2027-01-19'::date, 5),
    ('Ecosistema Conceptos 10', null, 'Sergio', 'Ideación del ecosistema', '2027-01-25'::date, 5),
    ('Ecosistema Conceptos 10', null, 'Edicson', 'Diagnóstico libro anterior', '2027-01-18'::date, 12),
    ('Ecosistema Conceptos 10', null, 'Edicson', 'Feedback ecosistema 10', '2027-01-22'::date, 1),
    ('Ecosistema Conceptos 10', null, 'Sergio', 'Feedback ecosistema 10', '2027-01-22'::date, 1),
    ('Pensar 2027 - Modulos 2 y 3', 'descubrir'::public.activity_phase, 'Claudia', 'Cruce de aprendizajes 3, 5, 7, 9 y 11 con rejillas aplicación 1', '2027-01-15'::date, 40),
    ('Pensar 2027 - Modulos 2 y 3', 'descubrir'::public.activity_phase, 'Maria', 'Cruce de aprendizajes 3, 5, 7, 9 y 11 con rejillas aplicación 1', '2027-01-15'::date, 10),
    ('Pensar 2027 - Modulos 2 y 3', 'descubrir'::public.activity_phase, 'Sergio', 'Creación de prototipo Módulo 2 y 3 en Claude', '2027-01-04'::date, 8),
    ('Pensar 2027 - Modulos 2 y 3', null, 'Claudia', 'Ideación Índice general de avance para docentes', '2027-01-20'::date, 15),
    ('Pensar 2027 - Modulos 2 y 3', null, 'Maria', 'Ideación Índice general de avance para docentes', '2027-01-20'::date, 10),
    ('Pensar 2027 - Modulos 2 y 3', null, 'Sergio', 'Ajustes módulo 2 y 3 en Claude', '2027-01-15'::date, 2),
    ('Pensar 2027 - Modulos 2 y 3', null, 'Maria', 'Creación secuencia didáctica de los recursos Módulo 3', '2027-01-08'::date, 12),
    ('Pensar 2027 - Modulos 2 y 3', null, 'Maria', 'Afinación del Prompt para la generación de recursos interactivos', '2027-01-07'::date, 5),
    ('Pensar 2027 - Modulos 2 y 3', null, 'Claudia', 'Feedback Pensar', '2027-01-27'::date, 1),
    ('Pensar 2027 - Modulos 2 y 3', null, 'Maria', 'Feedback Pensar', '2027-01-27'::date, 1),
    ('Pensar 2027 - Modulos 2 y 3', null, 'Sergio', 'Feedback Pensar', '2027-01-27'::date, 1),
    ('Ecosistema Saber 11', 'descubrir'::public.activity_phase, 'Andrea Albornoz', 'Estructuración del libro Genia Construye', '2027-01-22'::date, 15),
    ('Ecosistema Saber 11', 'descubrir'::public.activity_phase, 'Natalia', 'Estructuración del libro Genia Construye', '2027-01-22'::date, 15),
    ('Ecosistema Saber 11', 'definir'::public.activity_phase, 'Andrea Albornoz', 'Alineación Simulacros 11 2028 con Libro Genia Construye', '2027-01-08'::date, 25),
    ('Ecosistema Saber 11', 'definir'::public.activity_phase, 'Natalia', 'Alineación Simulacros 11 2028 con Libro Genia Construye', '2027-01-08'::date, 25),
    ('Ecosistema Saber 11', null, 'Andrea Albornoz', 'Elaboración de requerimientos para inicio de construcción del libro', '2027-01-21'::date, 5),
    ('Ecosistema Saber 11', null, 'Sergio', 'Elaboración de requerimientos para inicio de construcción del libro', '2027-01-21'::date, 5),
    ('Ecosistema Saber 11', null, 'Natalia', 'Elaboración de requerimientos para inicio de construcción del libro', '2027-01-21'::date, 5),
    ('Ecosistema Saber 11', null, 'Andrea Albornoz', 'Feedback', '2027-01-27'::date, 1),
    ('Ecosistema Saber 11', null, 'Sergio', 'Feedback', '2027-01-27'::date, 1),
    ('Ecosistema Saber 11', null, 'Natalia', 'Feedback', '2027-01-27'::date, 1),
    ('Timy', 'descubrir'::public.activity_phase, 'Sergio', 'Seguimiento a entregas Timy, pruebas masivas con la versión mínima para Ceinfes, ajustes a los documentos técnicos', '2027-01-14'::date, 15),
    ('Timy', 'descubrir'::public.activity_phase, 'Natalia', 'Seguimiento a entregas Timy, pruebas masivas con la versión mínima para Ceinfes, ajustes a los documentos técnicos', '2027-01-14'::date, 20),
    ('Timy', 'descubrir'::public.activity_phase, 'Sergio', 'Feedback', '2027-01-27'::date, 1),
    ('Timy', 'descubrir'::public.activity_phase, 'Natalia', 'Feedback', '2027-01-27'::date, 1),
    ('Traza 360', 'entregar'::public.activity_phase, 'Fernando', 'Ajustes a documentos técnicos Traza 360°, migración a plataforma paga, cargue de data faltante, revisión de ingreso de indicadores en los componentes de HSE-Uppie y MAPA', '2027-01-13'::date, 25),
    ('Traza 360', 'entregar'::public.activity_phase, 'Andrea Albornoz', 'Ajustes a documentos técnicos Traza 360°, migración a plataforma paga, cargue de data faltante, revisión de ingreso de indicadores en los componentes de HSE-Uppie y MAPA', '2027-01-13'::date, 25),
    ('Traza 360', 'entregar'::public.activity_phase, 'Sergio', 'Ajustes a documentos técnicos Traza 360°, migración a plataforma paga, cargue de data faltante, revisión de ingreso de indicadores en los componentes de HSE-Uppie y MAPA', '2027-01-13'::date, 15),
    ('Traza 360', 'descubrir'::public.activity_phase, 'Fernando', 'Feedback', '2027-01-21'::date, 1),
    ('Traza 360', 'descubrir'::public.activity_phase, 'Andrea Albornoz', 'Feedback', '2027-01-21'::date, 1),
    ('Traza 360', 'descubrir'::public.activity_phase, 'Sergio', 'Feedback', '2027-01-21'::date, 1),
    ('Mapa', null, 'Claudia', 'Alistamiento entrega de Mapa a marketing', '2027-01-15'::date, 50),
    ('Martes de Prueba 2027', null, 'Edicson', 'MP6, MP7, MP8', '2027-01-21'::date, 24),
    ('Martes de Prueba 2027', null, 'Maria', 'Edición MP 2027: MP5, MP6, MP7', '2027-01-25'::date, 50),
    ('Martes de Prueba 2027', null, 'Maria', 'Alistamiento prediseñadas Ciclo II', null, 20),
    ('Actualización Docente', null, 'Edicson', 'Ajustes a documentos de ficha técnica, pruebas de plataforma versión paga, ajustes finales a plataforma de actualización docente', '2027-01-14'::date, 10),
    ('Actualización Docente', null, 'Fernando', 'Ajustes a documentos de ficha técnica, pruebas de plataforma versión paga, ajustes finales a plataforma de actualización docente', '2027-01-14'::date, 20),
    ('Actualización Docente', null, 'Sergio', 'Ajustes a documentos de ficha técnica, pruebas de plataforma versión paga, ajustes finales a plataforma de actualización docente', '2027-01-14'::date, 15),
    ('Actualización Docente', null, 'Edicson', 'Feedback', '2027-01-26'::date, 1),
    ('Actualización Docente', null, 'Fernando', 'Feedback', '2027-01-26'::date, 1),
    ('Actualización Docente', null, 'Sergio', 'Feedback', '2027-01-26'::date, 1),
    ('Desafío Semana de capacitación', null, 'Edicson', 'Creación de agente para Saber 11°, revisión de rejillas, control de generación de preguntas, revisión de entregas, subida a plataforma de preguntas, creación de documentos y diseño de capacitación para semana de capacitación.', '2027-01-14'::date, 10),
    ('Desafío Semana de capacitación', null, 'Andrea Albornoz', 'Creación de agente para Saber 11°, revisión de rejillas, control de generación de preguntas, revisión de entregas, subida a plataforma de preguntas, creación de documentos y diseño de capacitación para semana de capacitación.', '2027-01-14'::date, 25),
    ('Desafío Semana de capacitación', null, 'Edicson', 'Feedback', '2027-01-20'::date, 1),
    ('Desafío Semana de capacitación', null, 'Andrea Albornoz', 'Feedback', '2027-01-20'::date, 1),
    ('Uppie evaluación', null, 'Fernando', 'Ajustes mejoras Uppie HSE', '2027-01-15'::date, 8),
    ('Uppie evaluación', null, 'Natalia', 'Ajustes mejoras Uppie HSE', '2027-01-15'::date, 8),
    ('Vacaciones', null, 'Edicson', 'Vacaciones', null, 58),
    ('Vacaciones', null, 'Claudia', 'Vacaciones', null, 8),
    ('Vacaciones', null, 'Natalia', 'Vacaciones', null, 50),
    ('Actividad de Bienvenida', null, 'Edicson', 'Bienvenida 2027', '2027-01-29'::date, 3),
    ('Actividad de Bienvenida', null, 'Fernando', 'Bienvenida 2027', '2027-01-29'::date, 3),
    ('Actividad de Bienvenida', null, 'Andrea Albornoz', 'Bienvenida 2027', '2027-01-29'::date, 3),
    ('Actividad de Bienvenida', null, 'Claudia', 'Bienvenida 2027', '2027-01-29'::date, 3),
    ('Actividad de Bienvenida', null, 'Maria', 'Bienvenida 2027', '2027-01-29'::date, 3),
    ('Actividad de Bienvenida', null, 'Sergio', 'Bienvenida 2027', '2027-01-29'::date, 3),
    ('Actividad de Bienvenida', null, 'Natalia', 'Bienvenida 2027', '2027-01-29'::date, 3),
    ('Reuniones de equipo Sprint', null, 'Edicson', 'Sprint', null, 2),
    ('Reuniones de equipo Sprint', null, 'Fernando', 'Sprint', null, 2),
    ('Reuniones de equipo Sprint', null, 'Andrea Albornoz', 'Sprint', null, 2),
    ('Reuniones de equipo Sprint', null, 'Claudia', 'Sprint', null, 2),
    ('Reuniones de equipo Sprint', null, 'Maria', 'Sprint', null, 2),
    ('Reuniones de equipo Sprint', null, 'Sergio', 'Sprint', null, 2),
    ('Reuniones de equipo Sprint', null, 'Natalia', 'Sprint', null, 2),
    ('Jornadas de Plan de Capacitación', null, 'Claudia', 'Pruebas Pensar', null, 6),
    ('Jornadas de Plan de Capacitación', null, 'Maria', 'Pruebas Pensar', null, 6),
    ('Jornadas de Plan de Capacitación', null, 'Maria', 'Martes de Prueba', null, 4),
    ('Tiempo de formación', null, 'Fernando', 'Formación autónoma', null, 15),
    ('Tiempo de formación', null, 'Claudia', 'Formación autónoma', null, 15),
    ('Tiempo de formación', null, 'Maria', 'Formación autónoma', null, 15),
    ('Tiempo de formación', null, 'Sergio', 'Formación autónoma', null, 15),
    ('Tiempo de formación', null, 'Natalia', 'Formación autónoma', null, 15),
    ('Licencia de cumpleaños', null, 'Maria', 'Licencia de cumpleaños', null, 8),
    ('Licencia de cumpleaños', null, 'Sergio', 'Licencia de cumpleaños', null, 8),
    ('Licencia de cumpleaños', null, 'Natalia', 'Licencia de cumpleaños', null, 8);

  raise notice 'Actividades en la hoja: %', (select count(*) from _cargue);

  -- -----------------------------------------------------------------------
  -- 2. Personas: cada prefijo, exactamente una persona del equipo de enero
  -- -----------------------------------------------------------------------
  for v_row in select prefix from _personas loop
    select array_agg(pe.id) into v_ids
    from public.people pe
    where pe.month_id = v_month_id
      and pe.status = 'activo'
      and pe.name ilike v_row.prefix || '%';

    v_count := coalesce(array_length(v_ids, 1), 0);
    if v_count <> 1 then
      raise exception 'Para "%" encontré % personas activas en el equipo de enero (esperaba 1). Ajusta el prefijo en _personas.',
        v_row.prefix, v_count;
    end if;

    update _personas set person_id = v_ids[1] where prefix = v_row.prefix;
  end loop;

  -- -----------------------------------------------------------------------
  -- 3. Proyectos: los existentes se buscan (y se renombran si toca); los
  --    nuevos se crean con su gerente. Solo cuentan los no archivados.
  -- -----------------------------------------------------------------------
  for v_row in select * from _proyectos loop
    if v_row.is_new then
      if exists (select 1 from public.projects where name = v_row.name and status <> 'archivado') then
        raise exception 'Ya existe un proyecto "%" sin archivar; este script lo iba a crear. Revisa antes de seguir.', v_row.name;
      end if;

      insert into public.projects (name, color, status, category)
      values (v_row.name, '#3A5BA7', 'activo', v_row.category)
      returning id into v_project_id;

      if v_row.manager_pattern is not null then
        select array_agg(pe.id) into v_ids
        from public.people pe
        where pe.month_id = v_month_id
          and pe.status = 'activo'
          and pe.name ilike v_row.manager_pattern;

        v_count := coalesce(array_length(v_ids, 1), 0);
        if v_count <> 1 then
          raise exception 'Gerente de "%": el patrón "%" encontró % personas activas en el equipo de enero (esperaba 1).',
            v_row.name, v_row.manager_pattern, v_count;
        end if;

        insert into public.project_managers (project_id, person_id, is_primary)
        values (v_project_id, v_ids[1], true);
      end if;
    else
      -- Se acepta el nombre viejo o el nuevo: si ya lo renombraron desde la
      -- app, se usa tal cual y no se renombra.
      select array_agg(id) into v_ids
      from public.projects
      where name in (v_row.name, coalesce(v_row.old_name, v_row.name))
        and status <> 'archivado';

      v_count := coalesce(array_length(v_ids, 1), 0);
      if v_count <> 1 then
        raise exception 'Esperaba 1 proyecto "%" sin archivar y encontré %. Proyectos sin archivar con nombre parecido: %',
          coalesce(v_row.old_name, v_row.name), v_count,
          coalesce((
            select string_agg('"' || p.name || '"', ', ')
            from public.projects p
            where p.status <> 'archivado'
              and p.name ilike '%' || left(coalesce(v_row.old_name, v_row.name), 3) || '%'
          ), 'ninguno');
      end if;
      v_project_id := v_ids[1];

      if v_row.old_name is not null
         and (select name from public.projects where id = v_project_id) = v_row.old_name then
        if exists (select 1 from public.projects where name = v_row.name and status <> 'archivado') then
          raise exception 'No puedo renombrar "%" a "%": ya hay un proyecto sin archivar con ese nombre.',
            v_row.old_name, v_row.name;
        end if;

        update public.projects set name = v_row.name where id = v_project_id;
        -- Su subproyecto por defecto lleva el nombre del proyecto.
        update public.project_lines set name = v_row.name
        where project_id = v_project_id and name = v_row.old_name;
      end if;
    end if;

    update _proyectos set id = v_project_id where name = v_row.name;
  end loop;

  -- -----------------------------------------------------------------------
  -- 4. Fases que pide la hoja y el proyecto todavía no tiene
  --    (p. ej. Desarrollar en GENIA Impulsa).
  -- -----------------------------------------------------------------------
  insert into public.project_phases (project_id, name, phase_key, position)
  select distinct
    p.id,
    initcap(c.phase_key::text),
    c.phase_key,
    case c.phase_key
      when 'descubrir' then 1 when 'definir' then 2 when 'desarrollar' then 3
      when 'producto' then 4 when 'entregar' then 5
    end
  from _cargue c
  join _proyectos p on p.name = c.project_name
  where c.phase_key is not null
    and not exists (
      select 1 from public.project_phases ph
      where ph.project_id = p.id and ph.phase_key = c.phase_key
    );

  -- -----------------------------------------------------------------------
  -- 5. Cada fila de la hoja: celda (persona × proyecto) y su actividad. Todos
  --    los proyectos de enero tienen un solo subproyecto: se usa el primero.
  --    Las horas de la celda las suma sync_allocation_hours_from_activities;
  --    la tarjeta la crea activity_syncs_task.
  -- -----------------------------------------------------------------------
  for v_row in select * from _cargue loop
    select id into v_project_id from _proyectos where name = v_row.project_name;

    select id into v_line_id from public.project_lines
    where project_id = v_project_id
    order by position
    limit 1;
    if v_line_id is null then
      raise exception 'El proyecto "%" no tiene subproyecto.', v_row.project_name;
    end if;

    v_phase_id := null;
    if v_row.phase_key is not null then
      select id into v_phase_id from public.project_phases
      where project_id = v_project_id and phase_key = v_row.phase_key
      order by position
      limit 1;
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
  -- 6. Proyectos sin horas (Escuela de padres, Iniciativa cuidadores): celdas
  --    en 0 para los 7, para que la fila exista en la sábana de enero.
  -- -----------------------------------------------------------------------
  insert into public.allocations (month_id, person_id, project_id, line_id, hours)
  select v_month_id, pe.person_id, pl.project_id, pl.id, 0
  from _proyectos p
  join public.project_lines pl on pl.project_id = p.id
  cross join _personas pe
  where not exists (
    select 1 from public.allocations a
    where a.month_id = v_month_id and a.line_id = pl.id
  );

  -- -----------------------------------------------------------------------
  -- 7. Autoverificación: si algo no cuadra, se aborta TODO.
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

  select count(distinct project_id) into v_count
  from public.allocations where month_id = v_month_id;
  if v_count <> (select count(*) from _proyectos) then
    raise exception 'La sábana de enero quedó con % proyectos y la hoja tiene %. No se guardó nada.',
      v_count, (select count(*) from _proyectos);
  end if;

  raise notice 'Verificación OK: actividades, tarjetas, horas por persona y proyectos cuadran con la hoja.';
end $$;

-- -----------------------------------------------------------------------
-- Verificación antes de confirmar
-- -----------------------------------------------------------------------

-- a) Horas por persona en enero. Debe dar: Edicson 155, Fernando 124,
--    Andrea Albornoz 156, Claudia 140, María Fernanda 146, Sergio 139,
--    Natalia 153. Cualquier otra persona con rol Analista que aparezca acá
--    (con 0) también saldría como columna vacía en la sábana.
select pe.name, pr.role, pe.available_hours, coalesce(sum(a.hours), 0) as horas_cargadas
from public.people pe
left join public.profiles pr on pr.id = pe.profile_id
left join public.allocations a on a.person_id = pe.id
where pe.month_id = (select id from public.months where name = 'Enero 1 - 31')
  and pe.status = 'activo'
group by pe.name, pr.role, pe.available_hours
order by pr.role, pe.name;

-- b) Proyectos de la sábana de enero (22), con su gerente y sus horas.
select p.name, p.category,
       (select string_agg(pe.name, ', ') from public.project_managers pm
          join public.people pe on pe.id = pm.person_id
         where pm.project_id = p.id) as gerente,
       sum(a.hours) as horas
from public.allocations a
join public.projects p on p.id = a.project_id
where a.month_id = (select id from public.months where name = 'Enero 1 - 31')
group by p.id, p.name, p.category
order by p.name;

-- Si algo no cuadra, ejecuta ROLLBACK en vez de COMMIT y no queda nada hecho.
commit;   -- o rollback;
