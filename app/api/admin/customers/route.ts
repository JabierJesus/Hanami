import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { requireAdmin, requirePos } from "@/lib/admin-auth";
import { enforceRateLimit } from "@/lib/rate-limit";

export async function GET(request: Request) {
  const { authorized } = await requirePos();

  if (!authorized) {
    return NextResponse.json(
      {
        error: "No autorizado",
      },
      { status: 401 }
    );
  }

  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;

  try {
    const { searchParams } = new URL(request.url);
    const search =
      searchParams.get("search")?.trim() || "";
    const customerId = searchParams.get("customerId")?.trim() || "";

    if (customerId) {
      const { data, error } = await supabaseServer
        .from("orders")
        .select("id,order_number,total,status,payment_status,created_at,order_items(product_name,quantity,unit_price)")
        .eq("customer_id", customerId)
        .order("created_at", { ascending: false })
        .limit(50);
      if (error) return NextResponse.json({ error: "No se pudo cargar el historial" }, { status: 500 });
      return NextResponse.json({ orders: data || [] }, { headers: { "Cache-Control": "private, no-store" } });
    }

    if (!search) {
      return NextResponse.json({
        customers: [],
      });
    }

    const pattern = `%${search.slice(0, 100).replaceAll("%", "\\%").replaceAll("_", "\\_")}%`;
    const [nameMatches, phoneMatches] = await Promise.all([
      supabaseServer.from("customers").select("id, name, phone, email, birthday, marketing_consent").ilike("name", pattern).limit(20),
      supabaseServer.from("customers").select("id, name, phone, email, birthday, marketing_consent").ilike("phone", pattern).limit(20),
    ]);
    const error = nameMatches.error || phoneMatches.error;
    const data = [...(nameMatches.data || []), ...(phoneMatches.data || [])].filter((row, index, rows) => rows.findIndex(candidate => candidate.id === row.id) === index).sort((a, b) => a.name.localeCompare(b.name)).slice(0, 20);

    if (error) {
      console.error(
        "Customer search error:",
        error
      );

      return NextResponse.json(
        {
          error: "No se pudieron buscar los clientes",
        },
        { status: 500 }
      );
    }

    return NextResponse.json({
      customers: data || [],
    }, { headers: { "Cache-Control": "private, no-store" } });
  } catch (error) {
    console.error("Customer GET error:", error);

    return NextResponse.json(
      {
        error: "Error interno del servidor",
      },
      { status: 500 }
    );
  }
}

export async function POST(request: Request) {
  const { authorized } = await requireAdmin();

  if (!authorized) {
    return NextResponse.json(
      {
        error: "No autorizado",
      },
      { status: 401 }
    );
  }
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;

  try {
    const body = await request.json();

    const {
      name,
      phone,
      email,
    } = body;

    if (!name?.trim()) {
      return NextResponse.json(
        {
          error:
            "El nombre del cliente es obligatorio",
        },
        { status: 400 }
      );
    }

    const cleanName = name.trim();
    const cleanPhone = phone?.trim() || null;
    const cleanEmail = email?.trim() || "";

    if (!cleanEmail) {
      return NextResponse.json(
        { error: "El email del cliente es obligatorio" },
        { status: 400 },
      );
    }

    const {
      data: existingCustomer,
      error: searchError,
    } = await supabaseServer
      .from("customers")
      .select("id, name, phone, email")
      .ilike("email", cleanEmail)
      .maybeSingle();

    if (searchError) {
      console.error(
        "Customer duplicate check error:",
        searchError
      );

      return NextResponse.json(
        {
          error: "No se pudo verificar el cliente",
        },
        { status: 500 }
      );
    }

    if (existingCustomer) {
      return NextResponse.json(
        {
          error:
            "Ya existe un cliente con ese email",
          customer: existingCustomer,
        },
        { status: 409 }
      );
    }

    const {
      data: customer,
      error,
    } = await supabaseServer
      .from("customers")
      .insert({
        name: cleanName,
        phone: cleanPhone,
        email: cleanEmail,
      })
      .select("id, name, phone, email")
      .single();

    if (error) {
      console.error(
        "Customer creation error:",
        error
      );

      return NextResponse.json(
        {
          error: "No se pudo crear el cliente",
        },
        { status: 500 }
      );
    }

    return NextResponse.json({
      success: true,
      customer,
    });
  } catch (error) {
    console.error("Customer POST error:", error);

    return NextResponse.json(
      {
        error: "Error interno del servidor",
      },
      { status: 500 }
    );
  }
}

export async function PATCH(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const id = typeof body?.id === "string" ? body.id : "";
  const name = typeof body?.name === "string" ? body.name.trim() : "";
  const phone = body?.phone === null || typeof body?.phone === "string" ? (body.phone as string | null)?.trim() || null : undefined;
  const email = body?.email === null || typeof body?.email === "string" ? (body.email as string | null)?.trim() || null : undefined;
  const birthday = body?.birthday === null || typeof body?.birthday === "string" ? body.birthday || null : undefined;
  const marketingConsent = typeof body?.marketingConsent === "boolean" ? body.marketingConsent : undefined;
  if (!id || !name || phone === undefined || email === undefined || birthday === undefined || marketingConsent === undefined) return NextResponse.json({ error: "Datos de cliente incompletos" }, { status: 400 });
  const { data, error } = await supabaseServer.from("customers").update({ name, phone, email, birthday, marketing_consent: marketingConsent, marketing_consent_at: marketingConsent ? new Date().toISOString() : null }).eq("id", id).select("id,name,phone,email,birthday,marketing_consent").single();
  if (error) { console.error("Customer update error:", error); return NextResponse.json({ error: "No se pudo actualizar el cliente" }, { status: 500 }); }
  return NextResponse.json({ customer: data });
}
