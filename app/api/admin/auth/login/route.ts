import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { consumeRateLimit, limiterUnavailableResponse, rateLimitedResponse } from "@/lib/rate-limit";

export async function POST(request: Request) {
  try {
    const limit = await consumeRateLimit(request, "admin_login");
    if (limit && !limit.allowed) return rateLimitedResponse(limit);

    const body = await request.json().catch(() => null) as Record<string, unknown> | null;
    const email = typeof body?.email === "string" ? body.email.trim().toLowerCase() : "";
    const password = typeof body?.password === "string" ? body.password : "";
    if (!email || !password || email.length > 254 || password.length > 256) {
      return NextResponse.json({ error: "Credenciales inválidas" }, { status: 401 });
    }

    const supabase = await createClient();
    const { data, error } = await supabase.auth.signInWithPassword({ email, password });
    if (error || !data.user) {
      return NextResponse.json({ error: "Credenciales inválidas" }, { status: 401 });
    }

    const { data: access, error: accessError } = await supabase
      .from("admin_users")
      .select("role, active")
      .eq("user_id", data.user.id)
      .eq("active", true)
      .maybeSingle();
    if (accessError || (access?.role !== "admin" && access?.role !== "pos")) {
      await supabase.auth.signOut();
      return NextResponse.json({ error: "No autorizado" }, { status: 403 });
    }

    return NextResponse.json({ role: access.role });
  } catch {
    return limiterUnavailableResponse();
  }
}
