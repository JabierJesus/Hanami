import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { requirePos } from "@/lib/admin-auth";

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
    .select("id, name")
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
