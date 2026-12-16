import { useEffect, useMemo, useRef, useState } from "react"
import { Plus } from "lucide-react"
import { Button } from "@/components/ui/button"
import { cn } from "@/lib/utils"
import TaskCard from "@/features/tasks/components/TaskCard"
import { BOARD_COLUMNS, STATUS_ACCENT, STATUS_LABELS } from "@/features/tasks/lib/taskLabels"
import { orderForDrop, type Task } from "@/features/tasks/api/tasksApi"
import { useMoveTask } from "@/features/tasks/hooks/useTasksQueries"
import type { Project } from "@/features/projects/api/projectsApi"
import { useManagedProjectIds } from "@/features/projects/hooks/useManagedProjects"
import { useSessionStore } from "@/stores/sessionStore"
import { canDeleteTask } from "@/lib/roles"
import type { TaskStatus } from "@/types/database.types"

interface TaskBoardProps {
  tasks: Task[]
  projects: Project[]
  // Nombres de los asignados de cada tarea, ya resueltos por el caller
  // (task_assignees + people) — una tarea puede tener varias personas.
  assigneesByTask: Map<string, string[]>
  /** Nombres de mes por id. Presente solo en la vista sin filtro de mes. */
  monthNameById?: Map<string, string>
  /**
   * Tareas entregadas que ESTE usuario tiene que revisar (es gerente del
   * proyecto). Se pintan en "Por hacer" en vez de "En revisión": para quien
   * revisa, revisar es su pendiente. Quien la entregó la sigue viendo en
   * "En revisión", que es lo que le pasa a él: está esperando.
   */
  awaitingMyReview?: Set<string>
  /**
   * Entregar a revisión no es un movimiento más: hay que reportar las horas
   * reales. Si esto devuelve `true`, el tablero no mueve la tarjeta — abre el
   * diálogo de entrega y el estado lo cambia el RPC.
   */
  onRequestReview?: (task: Task) => boolean
  /**
   * Devolver una entrega tampoco es un movimiento más: hay que decir qué
   * corregir. Si devuelve `true`, el tablero deja que el diálogo lo resuelva.
   */
  onRequestReturn?: (task: Task, status: TaskStatus) => boolean
  canWrite: boolean
  onOpenTask: (task: Task) => void
  onNewTask: (status: TaskStatus) => void
  /** Abre la confirmación de borrado. La tarjeta solo lo ofrece a quien puede. */
  onDeleteTask?: (task: Task) => void
}

interface DropTarget {
  status: TaskStatus
  beforeId: string | null
}

// Arrastre con la API nativa de HTML5 (dragstart/dragover/drop) en vez de
// una librería de DnD: el tablero solo necesita mover tarjetas entre cinco
// columnas, y así el módulo no agrega dependencias al bundle. El indicador
// de inserción es una línea entre tarjetas, como en Azure DevOps Boards.
export default function TaskBoard({
  tasks,
  projects,
  assigneesByTask,
  monthNameById,
  awaitingMyReview,
  onRequestReview,
  onRequestReturn,
  canWrite,
  onOpenTask,
  onNewTask,
  onDeleteTask,
}: TaskBoardProps) {
  const moveTask = useMoveTask()
  const profile = useSessionStore((s) => s.profile)
  const managedProjectIds = useManagedProjectIds()
  const [draggingId, setDraggingId] = useState<string | null>(null)
  const [dropTarget, setDropTarget] = useState<DropTarget | null>(null)
  const scroll = useStickyHorizontalScroll()

  const projectById = useMemo(() => {
    const map = new Map<string, Project>()
    for (const project of projects) map.set(project.id, project)
    return map
  }, [projects])

  // En qué columna se pinta cada tarjeta PARA QUIEN MIRA: una entrega que me
  // toca revisar va a mi "Por hacer". Es lo único que cambia por usuario —
  // el estado en la base sigue siendo uno solo ('en_revision').
  const byColumn = useMemo(() => {
    const map = new Map<TaskStatus, Task[]>()
    for (const status of BOARD_COLUMNS) map.set(status, [])
    for (const task of tasks) {
      const column = awaitingMyReview?.has(task.id) ? "pendiente" : task.status
      map.get(column)?.push(task)
    }
    for (const list of map.values()) list.sort((a, b) => a.board_order - b.board_order)
    return map
  }, [tasks, awaitingMyReview])

  const endDrag = () => {
    setDraggingId(null)
    setDropTarget(null)
  }

  const handleDrop = (column: TaskStatus) => {
    if (!draggingId) return
    const dragged = tasks.find((t) => t.id === draggingId)
    const beforeId = dropTarget?.status === column ? dropTarget.beforeId : null

    // Una tarjeta que estoy revisando vive en "Por hacer" pero su estado es
    // 'en_revision'. Dejarla ahí (o en "En revisión") no la mueve: solo
    // sacarla de esa bandeja significa algo — a "Completada" es aprobar, a
    // cualquier otra columna es devolverla a quien la entregó.
    const isReviewCard = awaitingMyReview?.has(draggingId) ?? false
    const status: TaskStatus =
      isReviewCard && (column === "pendiente" || column === "en_revision")
        ? "en_revision"
        : column

    // Soltar la tarjeta exactamente donde ya estaba no genera un UPDATE.
    if (dragged && dragged.status === status && beforeId === dragged.id) {
      endDrag()
      return
    }

    // Entregar pasa por el diálogo de horas reales, no por el UPDATE directo.
    if (dragged && status === "en_revision" && dragged.status !== "en_revision") {
      if (onRequestReview?.(dragged)) {
        endDrag()
        return
      }
    }

    // Sacar una entrega de revisión sin cerrarla es devolverla: pasa por el
    // diálogo del motivo.
    if (
      dragged &&
      dragged.status === "en_revision" &&
      status !== "en_revision" &&
      status !== "completada"
    ) {
      if (onRequestReturn?.(dragged, status)) {
        endDrag()
        return
      }
    }

    const boardOrder = orderForDrop(tasks, column, draggingId, beforeId)
    moveTask.mutate({ id: draggingId, status, boardOrder })
    endDrag()
  }

  return (
    <div>
      <div
        ref={scroll.boardRef}
        onScroll={scroll.onBoardScroll}
        className="flex gap-3 overflow-x-auto pb-2 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
      >
        {BOARD_COLUMNS.map((status) => {
          const columnTasks = byColumn.get(status) ?? []
          const isTargetColumn = dropTarget?.status === status

          return (
            <section
              key={status}
              onDragOver={(event) => {
                if (!draggingId) return
                event.preventDefault()
                // Sobre el espacio libre de la columna: insertar al final.
                setDropTarget({ status, beforeId: null })
              }}
              onDrop={(event) => {
                event.preventDefault()
                handleDrop(status)
              }}
              className={cn(
                "flex w-72 shrink-0 flex-col gap-2 rounded-xl border border-border bg-muted/30 p-2 transition",
                isTargetColumn && "border-primary/50 bg-primary/5"
              )}
            >
              {/* Franja de color arriba de la columna: identifica el estado
                  desde lejos, sin depender de leer el título. */}
              <div
                aria-hidden
                className={cn("h-1 w-full shrink-0 rounded-full", STATUS_ACCENT[status])}
              />
              <div className="flex items-center gap-2 px-1">
                <h2 className="text-sm font-semibold">{STATUS_LABELS[status]}</h2>
                <span className="rounded-full bg-muted px-1.5 text-xs font-medium text-muted-foreground">
                  {columnTasks.length}
                </span>
                {canWrite && (
                  <Button
                    variant="ghost"
                    size="icon"
                    className="ml-auto size-6"
                    onClick={() => onNewTask(status)}
                    aria-label={`Nueva tarea en ${STATUS_LABELS[status]}`}
                  >
                    <Plus className="size-4" />
                  </Button>
                )}
              </div>

              <div className="flex min-h-24 flex-col gap-2">
                {columnTasks.map((task) => {
                  const project = projectById.get(task.project_id)

                  return (
                    <div key={task.id} className="flex flex-col gap-2">
                      {isTargetColumn && dropTarget?.beforeId === task.id && (
                        <div className="h-0.5 rounded-full bg-primary" />
                      )}
                      <TaskCard
                        task={task}
                        projectName={project?.name ?? "—"}
                        projectColor={project?.color ?? "var(--muted-foreground)"}
                        assigneeNames={assigneesByTask.get(task.id) ?? []}
                        monthLabel={monthNameById?.get(task.month_id)}
                        awaitingMyReview={awaitingMyReview?.has(task.id)}
                        onDelete={
                          onDeleteTask &&
                          canDeleteTask(
                            profile?.role,
                            task.created_by,
                            profile?.id,
                            managedProjectIds.has(task.project_id)
                          )
                            ? () => onDeleteTask(task)
                            : undefined
                        }
                        draggable={canWrite}
                        isDragging={draggingId === task.id}
                        onOpen={() => onOpenTask(task)}
                        onDragStart={(event) => {
                          setDraggingId(task.id)
                          event.dataTransfer.effectAllowed = "move"
                          // Firefox no inicia el arrastre sin datos en el
                          // dataTransfer, aunque el id se lleve en el estado.
                          event.dataTransfer.setData("text/plain", task.id)
                        }}
                        onDragEnd={endDrag}
                        onDragOver={(event) => {
                          if (!draggingId) return
                          event.preventDefault()
                          // Evita que el handler de la columna sobrescriba la
                          // posición precisa con "al final".
                          event.stopPropagation()
                          const rect = event.currentTarget.getBoundingClientRect()
                          const inTopHalf = event.clientY < rect.top + rect.height / 2
                          const index = columnTasks.findIndex((t) => t.id === task.id)
                          const next = columnTasks[index + 1]
                          setDropTarget({
                            status,
                            beforeId: inTopHalf ? task.id : (next?.id ?? null),
                          })
                        }}
                      />
                    </div>
                  )
                })}

                {isTargetColumn && dropTarget?.beforeId === null && (
                  <div className="h-0.5 rounded-full bg-primary" />
                )}

                {columnTasks.length === 0 && !isTargetColumn && (
                  <p className="px-1 py-6 text-center text-xs text-muted-foreground">
                    Sin tarjetas.
                  </p>
                )}
              </div>
            </section>
          )
        })}
      </div>

      {/* Barra horizontal propia, pegada al borde inferior de la pantalla
          mientras el tablero esté a la vista (ver useStickyHorizontalScroll). */}
      {scroll.overflows && (
        <div
          ref={scroll.barRef}
          onScroll={scroll.onBarScroll}
          className="sticky bottom-0 z-10 overflow-x-auto bg-background/90 py-1 backdrop-blur"
        >
          <div style={{ width: scroll.contentWidth, height: 1 }} />
        </div>
      )}
    </div>
  )
}

// Barra horizontal siempre a la vista, SIN recortar las columnas.
//
// La barra nativa del tablero vive al final del contenedor: con columnas
// largas había que bajar hasta el fondo de la página para encontrarla. Un
// primer arreglo fijó el alto del tablero al de la pantalla, pero eso
// obligaba a cada columna a desplazarse por dentro y el tablero se veía
// encajonado. Ahora las columnas crecen completas con la página y la barra
// nativa se oculta; en su lugar hay una barra "espejo" con `sticky bottom-0`
// que tiene el mismo ancho de contenido y se sincroniza en ambos sentidos.
// Sticky la mantiene pegada al borde inferior de la ventana mientras el
// tablero esté en pantalla, y al llegar al final queda justo debajo de él.
function useStickyHorizontalScroll() {
  const boardRef = useRef<HTMLDivElement>(null)
  const barRef = useRef<HTMLDivElement>(null)
  const [contentWidth, setContentWidth] = useState(0)
  const [overflows, setOverflows] = useState(false)

  useEffect(() => {
    const board = boardRef.current
    if (!board) return
    const measure = () => {
      setContentWidth(board.scrollWidth)
      setOverflows(board.scrollWidth > board.clientWidth + 1)
    }
    measure()
    const observer = new ResizeObserver(measure)
    observer.observe(board)
    for (const child of Array.from(board.children)) observer.observe(child)
    window.addEventListener("resize", measure)
    return () => {
      observer.disconnect()
      window.removeEventListener("resize", measure)
    }
  }, [])

  // Al aparecer la barra, arranca en la misma posición que el tablero.
  useEffect(() => {
    if (overflows && barRef.current && boardRef.current) {
      barRef.current.scrollLeft = boardRef.current.scrollLeft
    }
  }, [overflows])

  // Cada lado copia al otro solo si difiere: evita el ping-pong de eventos.
  const onBoardScroll = () => {
    const board = boardRef.current
    const bar = barRef.current
    if (board && bar && bar.scrollLeft !== board.scrollLeft) bar.scrollLeft = board.scrollLeft
  }
  const onBarScroll = () => {
    const board = boardRef.current
    const bar = barRef.current
    if (board && bar && board.scrollLeft !== bar.scrollLeft) board.scrollLeft = bar.scrollLeft
  }

  return { boardRef, barRef, contentWidth, overflows, onBoardScroll, onBarScroll }
}
