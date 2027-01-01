import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";

async function guard(request: Request) {
  const access = await requireAdmin();
  if (!access.authorized || !access.userId) return { response: NextResponse.json({ error: "No autorizado" }, { status: 401 }), userId: null };
  const limited = await enforceRateLimit(request, "admin_sensitive");
  return { response: limited, userId: access.userId };
}

export async function GET(request: Request) {
  const { response } = await guard(request);
  if (response) return response;
  const users = await supabaseServer.auth.admin.listUsers({ page: 1, perPage: 500 });
  if (users.error) return NextResponse.json({ error: "No se pudieron cargar los empleados" }, { status: 500 });
  const ids = users.data.users.map(user => user.id);
  const { data: memberships, error } = await supabaseServer.from("admin_users").select("user_id,role,active,created_at").in("user_id", ids);
  if (error) return NextResponse.json({ error: "No se pudieron cargar los permisos" }, { status: 500 });
  const { data: assignments } = await supabaseServer.from("employee_locations").select("user_id,location_id").in("user_id", ids);
  return NextResponse.json(users.data.users.flatMap(user => { const membership = memberships?.find(row => row.user_id === user.id); return membership ? [{ id: user.id, email: user.email, invitedAt: user.invited_at, lastSignIn: user.last_sign_in_at, membership, locationIds: (assignments || []).filter(row => row.user_id === user.id).map(row => row.location_id) }] : []; }));
}

export async function POST(request: Request) {
  const { response, userId: actorId } = await guard(request);
  if (response) return response;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const email = typeof body?.email === "string" ? body.email.trim().toLowerCase() : "";
  const role = body?.role === "admin" || body?.role === "pos" ? body.role : "";
  const locationIds = Array.isArray(body?.locationIds) ? body.locationIds.filter((id): id is string => typeof id === "string") : [];
  if (!email || !role || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return NextResponse.json({ error: "Correo y rol válidos son obligatorios" }, { status: 400 });
  const invited = await supabaseServer.auth.admin.inviteUserByEmail(email);
  if (invited.error || !invited.data.user) return NextResponse.json({ error: "No se pudo enviar la invitación" }, { status: 400 });
  const id = invited.data.user.id;
  const membership = await supabaseServer.from("admin_users").upsert({ user_id: id, role, active: true }).select("user_id,role,active").single();
  if (membership.error) { await supabaseServer.auth.admin.deleteUser(id); return NextResponse.json({ error: "No se pudo asignar el permiso; la cuenta fue retirada" }, { status: 500 }); }
  if (locationIds.length) await supabaseServer.from("employee_locations").insert(locationIds.map(locationId => ({ user_id: id, location_id: locationId })));
  await supabaseServer.from("employee_audit").insert({ actor_id: actorId, subject_id: id, action: "created", detail: { role, locationCount: locationIds.length } });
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
  if (!id || (role === undefined && active === undefined && locationIds === undefined) || id === actorId && role === "pos") return NextResponse.json({ error: "Cambio de empleado no válido" }, { status: 400 });
  if (id === actorId && active === false) return NextResponse.json({ error: "No puedes desactivar tu propia cuenta" }, { status: 400 });
  if (id !== actorId && (role !== undefined || active !== undefined)) {
    const current = await supabaseServer.from("admin_users").select("user_id,role,active").eq("user_id", id).single();
    if (current.data?.role === "admin" && current.data.active && ((role === "pos") || active === false)) {
      const admins = await supabaseServer.from("admin_users").select("user_id").eq("role", "admin").eq("active", true);
      if ((admins.data || []).length <= 1) return NextResponse.json({ error: "Debe quedar al menos un administrador activo" }, { status: 409 });
    }
  }
  const update = await supabaseServer.from("admin_users").update({ ...(role ? { role } : {}), ...(active === undefined ? {} : { active }) }).eq("user_id", id).select("user_id,role,active").single();
  if (update.error && (role !== undefined || active !== undefined)) return NextResponse.json({ error: "No se pudo actualizar el permiso" }, { status: 500 });
  if (locationIds !== undefined) { const removed = await supabaseServer.from("employee_locations").delete().eq("user_id", id); if (removed.error) return NextResponse.json({ error: "No se pudieron actualizar los locales" }, { status: 500 }); if (locationIds.length) await supabaseServer.from("employee_locations").insert(locationIds.map(locationId => ({ user_id: id, location_id: locationId }))); }
  await supabaseServer.from("employee_audit").insert({ actor_id: actorId, subject_id: id, action: "updated", detail: { role, active, locationIds } });
  return NextResponse.json({ success: true });
}
