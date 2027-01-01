import type { SupabaseClient } from "@supabase/supabase-js";

export type AdminRole = "admin" | "pos";

export type AuthorizationResult = {
  supabase: SupabaseClient;
  authenticated: boolean;
  authorized: boolean;
  role: AdminRole | null;
  userId: string | null;
};

export async function authorizeWithClient(
  supabase: SupabaseClient,
  allowedRoles: readonly AdminRole[]
): Promise<AuthorizationResult> {
  const { data, error } = await supabase.auth.getClaims();
  const userId = data?.claims?.sub;

  if (error || typeof userId !== "string") {
    return {
      supabase,
      authenticated: false,
      authorized: false,
      role: null,
      userId: null,
    };
  }

  const { data: access, error: accessError } = await supabase
    .from("admin_users")
    .select("role, active")
    .eq("user_id", userId)
    .eq("active", true)
    .maybeSingle();

  const role =
    access?.role === "admin" || access?.role === "pos"
      ? access.role
      : null;

  return {
    supabase,
    authenticated: true,
    authorized:
      !accessError &&
      role !== null &&
      allowedRoles.includes(role),
    role,
    userId,
  };
}
