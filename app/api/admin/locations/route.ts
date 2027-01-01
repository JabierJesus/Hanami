import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { requireAdmin, requirePos } from "@/lib/admin-auth";

export async function GET() {
  const { authorized } = await requirePos();

  if (!authorized) {
    return NextResponse.json(
      { error: "No autorizado" },
      { status: 401 }
    );
  }

  const { data, error } = await supabaseServer
    .from("locations")
    .select("*")
    .eq("active", true)
    .order("name", { ascending: true });

  if (error) {
    console.error("ERROR CARGANDO LOCALES ADMIN:", error);

    return NextResponse.json(
      { error: "No se pudieron cargar los locales" },
      { status: 500 }
    );
  }

  return NextResponse.json(data || []);
}

export async function PATCH(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const id = typeof body?.id === "string" ? body.id : "";
  const name = typeof body?.name === "string" ? body.name.trim() : "";
  if (!id || !name) return NextResponse.json({ error: "El nombre del local es obligatorio" }, { status: 400 });
  const update = { name, address: typeof body?.address === "string" ? body.address.trim() || null : null, hours: typeof body?.hours === "string" ? body.hours.trim() || null : null, phone: typeof body?.phone === "string" ? body.phone.trim() || null : null, active: typeof body?.active === "boolean" ? body.active : true, pickup_available: typeof body?.pickupAvailable === "boolean" ? body.pickupAvailable : true };
  const { data, error } = await supabaseServer.from("locations").update(update).eq("id", id).select("*").single();
  if (error) return NextResponse.json({ error: "No se pudo actualizar el local" }, { status: 500 });
  return NextResponse.json(data);
}
