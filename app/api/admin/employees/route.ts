import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";

async function guard(request: Request) {
  const access = await requireAdmin();
  if (!access.authorized || !access.userId) return { response: NextResponse.json({ error: "No autorizado" }, { status: 401 }), userId: null };
  return { response: await enforceRateLimit(request, "admin_sensitive"), userId: access.userId };
}

async function removeInvitedUser(userId: string) {
  for (let attempt = 0; attempt < 3; attempt += 1) {
    const result = await supabaseServer.auth.admin.deleteUser(userId);
    if (!result.error) return true;
    if (attempt < 2) await new Promise(resolve => setTimeout(resolve, 50 * (attempt + 1)));
  }
  return false;
}

export async function GET(request: Request) {
  const { response } = await guard(request);
  if (response) return response;
  const users = await supabaseServer.auth.admin.listUsers({ page: 1, perPage: 500 });
  if (users.error) return NextResponse.json({ error: "No se pudieron cargar los empleados" }, { status: 500 });
  const ids = users.data.users.map(user => user.id);
  const { data: memberships, error } = ids.length ? await supabaseServer.rpc("get_employee_memberships", { p_user_ids: ids }) : { data: [], error: null };
  if (error) return NextResponse.json({ error: "No se pudieron cargar los permisos" }, { status: 500 });
  const { data: assignments } = ids.length ? await supabaseServer.from("employee_locations").select("user_id,location_id").in("user_id", ids) : { data: [] };
  return NextResponse.json(users.data.users.flatMap(user => {
    const membership = (memberships || []).find((row: { user_id: string }) => row.user_id === user.id);
    return membership ? [{ id: user.id, email: user.email, invitedAt: user.invited_at, lastSignIn: user.last_sign_in_at, membership, locationIds: (assignments || []).filter(row => row.user_id === user.id).map(row => row.location_id) }] : [];
  }), { headers: { "Cache-Control": "private, no-store" } });
}

export async function POST(request: Request) {
  const { response, userId: actorId } = await guard(request);
  if (response) return response;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const email = typeof body?.email === "string" ? body.email.trim().toLowerCase() : "";
  const role = body?.role === "admin" || body?.role === "pos" ? body.role : "";
  const locationIds = Array.isArray(body?.locationIds) ? body.locationIds.filter((id): id is string => typeof id === "string") : [];
  if (!actorId || !email || !role || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return NextResponse.json({ error: "Correo y rol válidos son obligatorios" }, { status: 400 });
  const invited = await supabaseServer.auth.admin.inviteUserByEmail(email);
  if (invited.error || !invited.data.user) return NextResponse.json({ error: "No se pudo enviar la invitación" }, { status: 400 });
  const id = invited.data.user.id;
  const membership = await supabaseServer.rpc("create_employee_membership", { p_actor_id: actorId, p_subject_id: id, p_role: role, p_location_ids: locationIds });
  if (membership.error) {
    const removed = await removeInvitedUser(id);
    if (!removed) console.error("Invited Auth user cleanup failed", { userId: id, membershipCode: membership.error.code });
    return NextResponse.json({ error: removed ? "No se pudo asignar el permiso; la cuenta fue retirada" : "No se pudo completar la invitación; la cuenta requiere revisión" }, { status: 500 });
  }
  return NextResponse.json({ id, email, role }, { status: 201 });
}

export async function PATCH(request: Request) {
  const { response, userId: actorId } = await guard(request);
  if (response) return response;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const id = typeof body?.id === "string" ? body.id : "";
  const role = body?.role === "admin" || body?.role === "pos" ? body.role : undefined;
  const active = typeof body?.active === "boolean" ? body.active : undefined;
  const locationIds = Array.isArray(body?.locationIds) ? body.locationIds.filter((value): value is string => typeof value === "string") : undefined;
  if (!actorId || !id || (role === undefined && active === undefined && locationIds === undefined)) return NextResponse.json({ error: "Cambio de empleado no válido" }, { status: 400 });
  const update = await supabaseServer.rpc("update_employee_membership", { p_actor_id: actorId, p_subject_id: id, p_role: role ?? null, p_active: active ?? null, p_location_ids: locationIds ?? null });
  if (update.error) {
    console.error("Employee membership update failed", { code: update.error.code });
    return NextResponse.json({ error: "No se pudo actualizar el empleado" }, { status: 409 });
  }
  return NextResponse.json(update.data || { success: true });
}
