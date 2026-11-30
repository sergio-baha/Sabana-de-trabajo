import { supabase } from "@/lib/supabaseClient"
import type { Database } from "@/types/database.types"

export type Ticket = Database["public"]["Tables"]["tasks"]["Row"]

// Un ticket es una tarea con número — ver *_tickets_esquema.sql. No se filtra
// por el proyecto contenedor a propósito: si mañana los tickets se reparten
// entre varios proyectos, `ticket_number is not null` sigue siendo cierto y
// esta consulta no cambia.
//
// Sin filtro de mes: el trabajo de soporte no se corta por mes. RLS ya acota
// el resultado — la bandeja completa para Coordinador y Administrador, nada
// para el resto.
export async function listTickets(): Promise<Ticket[]> {
  const { data, error } = await supabase
    .from("tasks")
    .select("*")
    .not("ticket_number", "is", null)
    .order("ticket_number", { ascending: false })
  if (error) throw error
  return data
}

// Candidatos a atender un ticket: cualquiera del roster de ese mes con cuenta
// activa. Se cruza contra `profiles` porque la cuenta es la que dice si la
// persona sigue en el equipo; `people` es solo la fila del mes.
export async function listTicketCandidates(
  monthId: string
): Promise<{ id: string; name: string }[]> {
  const { data, error } = await supabase
    .from("people")
    .select("id, name, profiles!inner(is_active)")
    .eq("month_id", monthId)
    .eq("status", "activo")
    .eq("profiles.is_active", true)
    .order("name")
  if (error) throw error
  return (data ?? []).map((p) => ({ id: p.id, name: p.name }))
}

// Asignar a un tercero (Coordinador y Administrador). Reemplaza al
// responsable actual en vez de sumar: un ticket tiene un dueño, a diferencia
// de una tarea de proyecto, que admite varios.
export async function assignTicket(taskId: string, monthId: string, personId: string) {
  const { error: clearError } = await supabase
    .from("task_assignees")
    .delete()
    .eq("task_id", taskId)
  if (clearError) throw clearError

  const { error } = await supabase
    .from("task_assignees")
    .insert({ task_id: taskId, month_id: monthId, person_id: personId })
  if (error) throw error
}

// Devolver a la bandeja. Se usa cuando un ticket se asignó a quien no le
// correspondía; vuelve a quedar sin dueño, a la espera de repartirse.
export async function releaseTicket(taskId: string) {
  const { error } = await supabase.from("task_assignees").delete().eq("task_id", taskId)
  if (error) throw error
}
