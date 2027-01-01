import { NextResponse } from "next/server";
import { requireAdmin, requirePos } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";

export async function GET() {
  const access = await requirePos();
  if (!access.authorized || !access.userId) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  let query = supabaseServer.from("locations").select("id,name,address,hours,phone,active,pickup_available").eq("active", true).order("name", { ascending: true });
  if (access.role === "pos") {
    const { data: assignments, error: assignmentError } = await supabaseServer.from("employee_locations").select("location_id").eq("user_id", access.userId);
    if (assignmentError) return NextResponse.json({ error: "No se pudieron cargar los locales" }, { status: 500 });
    const locationIds = (assignments || []).map(row => row.location_id);
    if (!locationIds.length) return NextResponse.json([], { headers: { "Cache-Control": "private, no-store" } });
    query = query.in("id", locationIds);
  }
  const { data, error } = await query;
  if (error) return NextResponse.json({ error: "No se pudieron cargar los locales" }, { status: 500 });
  return NextResponse.json(data || [], { headers: { "Cache-Control": "private, no-store" } });
}

export async function PATCH(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const id = typeof body?.id === "string" ? body.id : "";
  const name = typeof body?.name === "string" ? body.name.trim() : "";
  if (!id || !name) return NextResponse.json({ error: "El nombre del local es obligatorio" }, { status: 400 });
  const update = { name, address: typeof body?.address === "string" ? body.address.trim() || null : null, hours: typeof body?.hours === "string" ? body.hours.trim() || null : null, phone: typeof body?.phone === "string" ? body.phone.trim() || null : null, active: typeof body?.active === "boolean" ? body.active : true, pickup_available: typeof body?.pickupAvailable === "boolean" ? body.pickupAvailable : true };
  const { data, error } = await supabaseServer.from("locations").update(update).eq("id", id).select("id,name,address,hours,phone,active,pickup_available").single();
  if (error) return NextResponse.json({ error: "No se pudo actualizar el local" }, { status: 500 });
  return NextResponse.json(data, { headers: { "Cache-Control": "private, no-store" } });
}
